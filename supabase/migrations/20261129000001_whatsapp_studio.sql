alter table public.wa_templates add column variable_options jsonb not null default '[]';
alter table public.message_queue add column next_try timestamptz, add column provider_reply text;
alter table public.message_queue add column due_at timestamptz;
alter table public.automation_rules add column priority smallint not null default 0, add column test_only boolean not null default false, add column expiry_hours int not null default 24 check(expiry_hours between 1 and 168);
alter table public.automation_rules add column media_url text check(media_url ~ '^https://');
alter table public.wa_templates add column header_type text not null default 'none' check(header_type in ('none','image','video','document')), add column buttons_preview text not null default '';
-- Current hour in India time. One place for the quiet-hours clock, so SQL tests can pin it in a throwaway database.
create function public.wa_ist_hour() returns int language sql stable set search_path='' as $$ select extract(hour from now() at time zone 'Asia/Kolkata')::int $$;
revoke execute on function public.wa_ist_hour() from public, anon;

create table public.wa_segments (
 id uuid primary key default gen_random_uuid(), name text not null check(length(trim(name)) between 1 and 80),
 filters jsonb not null default '{}', recipient text not null check(recipient in ('parent','student')), school uuid references public.schools on delete restrict,
 grade smallint check(grade between 8 and 10), stage text not null check(stage in ('any','enrolled','not_enrolled')),
 m0 text check(m0 in ('none','part','watched','done'))
);
alter table public.wa_segments enable row level security;
create index wa_segments_school_idx on public.wa_segments(school);
create policy "Studio manages audiences" on public.wa_segments for all to authenticated using(public.is_admin()) with check(public.is_admin());
grant select,insert,update,delete on public.wa_segments to authenticated;
insert into public.wa_segments(name,recipient,stage,m0) values
 ('Students without access','student','not_enrolled',null),('Parents of enrolled students','parent','enrolled',null),
 ('Module 0 finished, no access','student','not_enrolled','done');

create table public.wa_settings (
 id boolean primary key default true check(id), test_mode boolean not null default true,
 test_phone text check(test_phone ~ '^\+91[6-9][0-9]{9}$'), daily_cap smallint not null default 2 check(daily_cap between 1 and 10)
);
insert into public.wa_settings default values;
alter table public.wa_settings enable row level security;
create policy "Studio reads settings" on public.wa_settings for select to authenticated using(public.is_admin());
create policy "Studio updates settings" on public.wa_settings for update to authenticated using(public.is_admin()) with check(public.is_admin());
grant select,update on public.wa_settings to authenticated;

alter table public.automation_rules add column segment_id uuid references public.wa_segments on delete restrict;
create index automation_rules_segment_idx on public.automation_rules(segment_id);
alter table public.message_queue add column test_send boolean not null default false, add column dispatch_at timestamptz;
create index wa_daily_dispatch_idx on public.message_queue(phone,dispatch_at) where dispatch_at is not null;
create index wa_dispatch_rate_idx on public.message_queue(dispatch_at) where dispatch_at is not null;
create function public.wa_audience_sample(p_segment uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare seg public.wa_segments; r public.automation_rules; result jsonb;
begin
 if not public.is_admin() then raise exception 'Admins only'; end if;
 select * into strict seg from public.wa_segments where id=p_segment;
 r.segment_id:=seg.id; r.trigger:='date'; r.run_at:=now(); r.recipient:=seg.recipient; r.aud_school:=seg.school; r.aud_grade:=seg.grade; r.aud_stage:=seg.stage; r.aud_m0:=seg.m0;
 with people as (select distinct on (x.phone) x.phone,split_part(x.name,' ',1) as name from public.custom_targets(r) x where public.automation_phone(x.phone) is not null and not public.automation_dnc(public.automation_phone(x.phone)) order by x.phone,x.name)
 select jsonb_build_object('count',count(*),'sample',(select jsonb_agg(name) from (select name from people order by name limit 5) sample)) into result from people;
 return result;
end; $$;
create function public.wa_schedule(p_segment uuid,p_template text,p_at timestamptz,p_values jsonb default '{}',p_media text default null) returns text language plpgsql security definer set search_path='' as $$
declare s public.wa_segments; t public.wa_templates; k text;
begin
 if not public.is_admin() then raise exception 'Admins only'; end if;
 select * into strict s from public.wa_segments where id=p_segment;
 select * into strict t from public.wa_templates where key=p_template and active;
 if jsonb_typeof(p_values) is distinct from 'object' then raise exception 'Broadcast fields must be named values';end if;
 if exists(select from unnest(t.params) v where v like 'input:%' and length(trim(coalesce(p_values->>substr(v,7),''))) not between 1 and 60)
 then raise exception 'Fill each broadcast field with 1 to 60 characters';end if;
 if exists(select from unnest(t.params) v where v in ('input:Offer price','input:Full value') and coalesce(p_values->>substr(v,7),'') !~ '^[0-9]+$')
 then raise exception 'Enter prices as whole numbers without a currency symbol';end if;
 k:=public.admin_save_custom_rule(jsonb_build_object('title',left(t.title||' · '||s.name,80),'trigger','date','run_at',coalesce(p_at,now()),'aud_stage',s.stage,'aud_school',s.school,'aud_grade',s.grade,'aud_m0',s.m0,'recipient',s.recipient,'template_key',t.key,'include_past',true));
 if t.header_type<>'none' and coalesce(nullif(p_media,''),t.media_url) is null then raise exception 'Attach the approved header before scheduling';end if;
 update public.automation_rules set segment_id=s.id,send_values=p_values,media_url=nullif(p_media,''),enabled=true,enabled_at=now() where key=k;
 return k;
end; $$;
revoke all on function public.wa_schedule,public.wa_audience_sample from public,anon;
grant execute on function public.wa_schedule,public.wa_audience_sample to authenticated;

create function public.wa_dispatch(p_id uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare q public.message_queue; cfg public.wa_settings; t public.wa_templates; r public.automation_rules; reason text; dest text;
begin
 select * into q from public.message_queue where id=p_id and status='sending' for update;
 if not found then return null; end if;
 -- Serialize dispatch reservations across all workers, including test sends.
 perform pg_advisory_xact_lock(hashtextextended('wa_dispatch_rate',0));
 if (select count(*) from public.message_queue where dispatch_at > clock_timestamp()-interval '1 minute') >= 40 then
   update public.message_queue set status='queued',next_try=clock_timestamp()+interval '1 minute',attempts=greatest(0,attempts-1) where id=p_id;
   return null;
 end if;
 select * into strict cfg from public.wa_settings;
 select * into r from public.automation_rules where key=q.rule_key;
 select * into t from public.wa_templates where key=coalesce(q.template_key,r.template_key);
 perform pg_advisory_xact_lock(hashtextextended(q.phone,0));
 if coalesce(q.due_at,q.created_at) < now()-make_interval(hours=>coalesce(r.expiry_hours,24)) then reason:='Expired';
 elsif q.rule_key is not null and not r.enabled then reason:='Cancelled';
 elsif public.automation_dnc(q.phone) or exists(select from public.profiles p where p.id=q.student_id and (p.is_test or p.duplicate_of is not null or public.automation_dnc(public.automation_phone(p.guardian_phone)))) then reason:='Do not contact';
 elsif q.rule_key is not null and exists(select from public.message_queue other join public.automation_rules high on high.key=other.rule_key
 where other.phone=q.phone and other.id<>q.id and high.enabled and high.priority>r.priority and other.status in ('queued','sending','sent')
 and abs(extract(epoch from other.created_at-q.created_at))<3600 and other.test_send=q.test_send) then reason:='Higher priority message';
 elsif r.custom and not exists(select from public.custom_targets(r) x where x.student_id is not distinct from q.student_id and x.lead_id is not distinct from q.lead_id and public.automation_phone(x.phone)=q.phone) then reason:='Audience changed';
 elsif t.key is not null and (not t.active or cardinality(t.params)<>jsonb_array_length(q.params) or exists(select from jsonb_array_elements_text(q.params) v where trim(v)='' or v ~ '^(event:|input:|\{.+\}$)') or (t.header_type<>'none' and q.media_url is null)) then reason:='Check template mapping';
 elsif 'field:classmates'=any(t.params) and coalesce((select count(*) from public.profiles me join public.profiles peer on peer.school_id=me.school_id and peer.id<>me.id and not peer.is_test and peer.duplicate_of is null where me.id=q.student_id and public.journey_module_pct(peer.id,case when split_part(q.dedupe,':',3) ~ '^[0-9a-f-]{36}$' then split_part(q.dedupe,':',3)::uuid end)>=90),0)<3 then reason:='Fewer than three classmates finished';
 elsif public.wa_ist_hour() not between greatest(8,coalesce(r.from_hour,9)) and least(21,coalesce(r.to_hour,21))-1 then
 update public.message_queue set status='queued',attempts=greatest(0,attempts-1) where id=p_id; return null;
 elsif (cfg.test_mode or coalesce(r.test_only,false) or q.test_send) and cfg.test_phone is null then reason:='Set test number';
 elsif not cfg.test_mode and not coalesce(r.test_only,false) and not q.test_send and coalesce(t.category,'marketing')='marketing' and
 (select count(*) from public.message_queue m left join public.automation_rules ar on ar.key=m.rule_key left join public.wa_templates mt on mt.key=coalesce(m.template_key,ar.template_key)
 where m.phone=q.phone and not m.test_send and m.id<>q.id and coalesce(mt.category,'marketing')='marketing' and m.dispatch_at >= (date_trunc('day', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata'))>=cfg.daily_cap then reason:='Daily marketing limit';
 end if;
 if reason is not null then update public.message_queue set status='skipped',error=reason where id=p_id; return null; end if;
 update public.message_queue set test_send=cfg.test_mode or coalesce(r.test_only,false) or test_send,dispatch_at=now() where id=p_id;
 dest:=case when cfg.test_mode or coalesce(r.test_only,false) or q.test_send then cfg.test_phone else q.phone end;
 return jsonb_build_object('phone',dest,'test',cfg.test_mode or coalesce(r.test_only,false) or q.test_send);
end; $$;
revoke all on function public.wa_dispatch from public,anon,authenticated;
grant execute on function public.wa_dispatch to service_role;

alter table public.automation_rules add column send_values jsonb not null default '{}';

create or replace function public._automation_enqueue(
  p_rule text, p_dedupe text, p_phone text, p_name text, p_params jsonb,
  p_lead uuid default null, p_student uuid default null
) returns text
language plpgsql security definer set search_path = '' as $$
declare v_phone text := public.automation_phone(p_phone); r public.automation_rules; t public.wa_templates; w record; v_params jsonb := p_params;
begin
  select * into r from public.automation_rules where key = p_rule and enabled;
  if r.key is null then return 'off'; end if;
  if v_phone is null then return 'no_phone'; end if;
  select * into w from public.wa_person(p_lead, p_student);
  select * into t from public.wa_templates where key = r.template_key;
  -- A message's own placeholders win over the rule's params, but only if it has some: a journey message added in
  -- Studio with no placeholders keeps the rule's own values (names, dates and links from automation_tick).
  if t.key is not null and w.phone is not null and cardinality(t.params) > 0 then
    v_params:=public.wa_render_params(t,r.send_values,p_params,p_lead,p_student,
      case when split_part(p_dedupe,':',3) ~ '^[a-f0-9-]{36}$' then split_part(p_dedupe,':',3)::uuid end);
  end if;
  insert into public.message_queue (rule_key, template_key, dedupe, phone, name, params, lead_id, student_id, status, error, media_url, tags, attributes)
  values (p_rule, t.key, left(p_dedupe, 120), v_phone, left(coalesce(trim(p_name), ''), 80), coalesce(v_params, '[]'), p_lead, p_student,
          case when public.automation_dnc(v_phone) then 'skipped' else 'queued' end,
          case when public.automation_dnc(v_phone) then 'Do not contact' end,
          coalesce(r.media_url,t.media_url), array_remove(array[nullif(w.school, ''), w.stage, 'lms'], null),
          coalesce(jsonb_strip_nulls(jsonb_build_object('student', nullif(w.student_name, ''), 'school', nullif(w.school, ''), 'grade', w.grade, 'stage', w.stage)), '{}'))
  on conflict do nothing;
  return case when found then 'queued' else 'duplicate' end;
end;
$$;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('bt_workshop_thanks','bt workshop thanks','bt_workshop_thanks','kn','marketing','ಇಂದು ನಿಮ್ಮ ಮಗು ಭವಿಷ್ಯವನ್ನು ನೋಡಿತು!
{{2}} ಶಾಲೆಯಲ್ಲಿ ನಡೆದ Beyond Tatva AI ಕಾರ್ಯಾಗಾರದಲ್ಲಿ {{1}} ಭಾಗವಹಿಸಿದರು.
ಮುಂದಿನ ದಿನಗಳಲ್ಲಿ ಓದು, ಕೆಲಸ ಎಲ್ಲವೂ AI ಜೊತೆಗೇ. ಈಗ ಕಲಿಯುವವರು ಮುಂದೆ, ಕಾಯುವವರು ಹಿಂದೆ.
📚 ಸ್ಮಾರ್ಟ್ ಓದು, ಹೆಚ್ಚು ಅಂಕ
🎨 ಪೋಸ್ಟರ್, ವೀಡಿಯೊ, ವೆಬ್‌ಸೈಟ್ ತಾವೇ ಮಾಡುವುದು
💼 ಭವಿಷ್ಯದ ಉದ್ಯೋಗದ AI ಕೌಶಲ್ಯ
🏠 ಮನೆಯಿಂದಲೇ, ಯಾವ ದಿನ ಬೇಕಾದರೂ. ಮಾಹಿತಿ: beyondtatva.in
– Beyond Tatva ತಂಡ','URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Quick Reply: “ಆಸಕ್ತಿ ಇದೆ” | Quick Reply: “ಆಸಕ್ತಿ ಇಲ್ಲ” | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448','image',array['{student_first}','{school}']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('bt_courseprice','bt courseprice','bt_courseprice','kn','marketing','ಶುಭೋದಯ! {{1}} ಗೆ 5 ವಾರಗಳಲ್ಲಿ ಸಿಗುವ 6 ಸೂಪರ್‌ಪವರ್‌ಗಳು:
✅ AI ಪರಿಚಯ (ಉಚಿತ)
📚 ಓದಿಗೆ AI
🎨 ಸೃಜನಶೀಲತೆ
💡 ಲೈಫ್ ಹ್ಯಾಕ್ಸ್
🛠️ ವೆಬ್‌ಸೈಟ್/ಆಪ್ ನಿರ್ಮಾಣ
💰 ಗಳಿಕೆ
📰 AI ಪ್ರತಿದಿನ ಬದಲಾಗುತ್ತಿದೆ, ಕೋರ್ಸ್ ನಂತರವೂ ಮಾಸಿಕ AI ನ್ಯೂಸ್‌ಲೆಟರ್.
ಮೌಲ್ಯ ₹{{3}} → ಕಾರ್ಯಾಗಾರದ ಬೆಲೆ ಕೇವಲ ₹{{2}} (48 ಗಂಟೆ ಮಾತ್ರ)','URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448 | Quick Reply: “ಆಸಕ್ತಿ ಇಲ್ಲ”','video',array['{student_first}','input:Offer price','input:Full value']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('bt_offer_ends','bt offer ends','bt_offer_ends','kn','marketing','⏰ ಟಿಕ್ ಟಿಕ್... ಕೆಲವೇ ಗಂಟೆಗಳು ಬಾಕಿ!
{{1}} ಗೆ ಕಾರ್ಯಾಗಾರದ ವಿಶೇಷ ಬೆಲೆ ಇಂದು ರಾತ್ರಿ ಮುಗಿಯುತ್ತದೆ.
ಮೌಲ್ಯ ₹{{3}} | ಇಂದು ₹{{2}} | ನಾಳೆಯಿಂದ ಪೂರ್ಣ ಬೆಲೆ
ನಾಳೆ ಬೆಳಿಗ್ಗೆ "ಅಯ್ಯೋ, ಮರೆತುಬಿಟ್ಟೆ" ಅನ್ನಬೇಡಿ.','URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448 | Quick Reply: “ಆಸಕ್ತಿ ಇಲ್ಲ”','none',array['{student_first}','input:Offer price','input:Full value']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('bt_newsletter_s','bt newsletter s','bt_newsletter_s','en','utility','📰 Fresh from the AI world, {{1}}: {{2}}','URL: “Read now” → https://learn.beyondtatva.in/activities | Phone Number: “Call us” → +917337645448','none',array['{student_first}','input:Newsletter title']::text[],false) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('bt_newsletter_p','bt newsletter p','bt_newsletter_p','kn','utility','📰 {{1}} ಗಾಗಿ ಈ ತಿಂಗಳ Beyond Tatva AI ನ್ಯೂಸ್‌ಲೆಟರ್: {{2}}','URL: “Read now” → https://learn.beyondtatva.in/activities | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448','none',array['{student_first}','input:Newsletter title']::text[],false) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_welcome_s','j welcome s','j_welcome_s','en','marketing','Hi {{1}}, welcome to Beyond Tatva! 🎉 Your free Module 0 is unlocked. Watch it, take the quiz, and keep the attached guide handy.

This is just the start of AI Superpowers: 5 more modules on studying smarter, creating posters and videos, life hacks, building websites and apps, and earning with AI.','URL: “Watch Module 0” → https://learn.beyondtatva.in/course | URL: “Join now” → https://learn.beyondtatva.in/unlock | Phone Number: “Call us” → +917337645448','document',array['{student_first}']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_welcome_p','j welcome p','j_welcome_p','kn','marketing','ನಮಸ್ಕಾರ! 🙏 {{1}} ಇಂದು Beyond Tatva ಗೆ ಲಾಗಿನ್ ಆಗಿ ಉಚಿತ Module 0 ಆರಂಭಿಸಿದ್ದಾರೆ. ಅವರ ಪ್ರಗತಿಯನ್ನು ನಾವು ನಿಮಗೆ ತಿಳಿಸುತ್ತೇವೆ.

ಪೂರ್ಣ AI Superpowers ಕೋರ್ಸ್‌ನಲ್ಲಿ ಇನ್ನೂ 5 ಮಾಡ್ಯೂಲ್: ಸ್ಮಾರ್ಟ್ ಓದು, ಸೃಜನಶೀಲತೆ, ಲೈಫ್ ಹ್ಯಾಕ್ಸ್, ವೆಬ್‌ಸೈಟ್/ಆಪ್ ನಿರ್ಮಾಣ ಮತ್ತು ಗಳಿಕೆ. – Beyond Tatva ತಂಡ','URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448','none',array['{student_first}']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_follow1_s','j follow1 s','j_follow1_s','en','marketing','Knock knock. 🚪 Who''s there? Your future self, asking why you haven''t levelled up yet, {{1}}.
{{2}}','URL: “Join now” → https://learn.beyondtatva.in/unlock | Phone Number: “Call us” → +917337645448','none',array['{student_first}','event:2']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_follow1_p','j follow1 p','j_follow1_p','kn','marketing','ನಿಮ್ಮ ಮಗು AI ಪ್ರಪಂಚದ ಬಾಗಿಲಲ್ಲಿ ನಿಂತಿದೆ! 🚪 {{1}} ಸ್ಥಿತಿ: {{2}}. ಒಂದು ಹೆಜ್ಜೆ ಮುಂದೆ ಇಡಲು ಪ್ರೋತ್ಸಾಹಿಸಿ.','URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448','none',array['{student_first}','event:2']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_follow2_s','j follow2 s','j_follow2_s','en','marketing','Real talk, {{1}}. 🎯 Right now someone your age is using AI to finish a week of notes in 10 minutes. The gap starts small and grows fast.
{{2}}','URL: “Join now” → https://learn.beyondtatva.in/unlock | Phone Number: “Call us” → +917337645448','none',array['{student_first}','event:2']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_follow2_p','j follow2 p','j_follow2_p','kn','marketing','ಒಂದು ಸತ್ಯ: ಇಂದು AI ಕಲಿಯದ ಮಕ್ಕಳು ನಾಳೆ ಸ್ಪರ್ಧೆಯಲ್ಲಿ ಹಿಂದೆ ಉಳಿಯುತ್ತಾರೆ. 📉 ಹಳೆಯ ರೀತಿಯ ಓದು ಸಮಯ ವ್ಯರ್ಥ. {{1}} ಸ್ಮಾರ್ಟ್ ಆಗಿ ಕಲಿಯಲಿ.','URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448','none',array['{student_first}']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_follow3_s','j follow3 s','j_follow3_s','en','marketing','Last ping from us, {{1}}. 👋 Your seat in AI Superpowers is still saved. Grab it before the batch fills up.','URL: “Join now” → https://learn.beyondtatva.in/unlock | Phone Number: “Call us” → +917337645448','none',array['{student_first}']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_follow3_p','j follow3 p','j_follow3_p','kn','marketing','{{1}} ಗೆ ಸೀಟು ಇನ್ನೂ ಕಾಯ್ದಿರಿಸಲಾಗಿದೆ. 🎟️ ಏನಾದರೂ ಪ್ರಶ್ನೆ ಇದ್ದರೆ ಒಂದು ಕರೆ ಸಾಕು.','URL: “ಈಗಲೇ ಸೇರಿ” → https://learn.beyondtatva.in/unlock | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448','none',array['{student_first}']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_enrolled_s','j enrolled s','j_enrolled_s','en','marketing','🎉 You''re IN, {{1}}! Welcome to the top 1% of students your age learning AI.
📘 Your guide is attached: modules, AI points, leaderboard, how it all works.
📅 Module 1 drops {{2}}. Watch any day after.','URL: “Open course” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448','document',array['{student_first}','event:2']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_enrolled_p','j enrolled p','j_enrolled_p','kn','utility','ನಮಸ್ಕಾರ! ✅ {{1}} ಅವರ ನೋಂದಣಿ ಯಶಸ್ವಿ. ಪಾವತಿ ₹{{2}}, ರಸೀದಿ {{3}}. ಪ್ರತಿ ವಾರ ಪ್ರಗತಿ ವರದಿ ಕಳುಹಿಸುತ್ತೇವೆ. ನಂಬಿಕೆಗೆ ಧನ್ಯವಾದಗಳು!','None | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448','none',array['{student_first}','event:2','event:3']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_quest_s','j quest s','j_quest_s','en','utility','Quick quest, {{1}}: {{2}} ⚡ Module 1 is coming {{3}}, be ready.','URL: “Open course” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448','none',array['{student_first}','event:2','event:3']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_module_open_s','j module open s','j_module_open_s','en','utility','🎬 New episode alert, {{1}}! Module {{2}} "{{3}}" just dropped. Watch any day this week, then finish the quiz and assignment to earn AI points and climb the leaderboard.','URL: “Watch now” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448','image',array['{student_first}','event:2','event:3']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_module_open_p','j module open p','j_module_open_p','kn','utility','📢 ಹೊಸ Module {{2}} ಬಿಡುಗಡೆ! ಈ ವಾರ {{1}} ಕಲಿಯುವುದು: {{3}}.','None | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448','none',array['{student_first}','event:2','event:4']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_module_done_s','j module done s','j_module_done_s','en','utility','Boss level cleared! 🏆 Module {{2}} done, {{1}}. The next module "{{3}}" is live. Keep the streak','URL: “Watch now” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448','none',array['{student_first}','event:2','event:4']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_module_done_p','j module done p','j_module_done_p','kn','utility','ಅಭಿನಂದನೆಗಳು! 🎉 {{1}} Module {{2}} ಪೂರ್ಣಗೊಳಿಸಿದ್ದಾರೆ (ವೀಡಿಯೊ, ಕ್ವಿಜ್, ಅಸೈನ್‌ಮೆಂಟ್). ಹೊಸ Module {{3}} ಇಂದು ಬಿಡುಗಡೆ.','None | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448','none',array['{student_first}','event:2','event:3']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_nudge_tue_s','j nudge tue s','j_nudge_tue_s','en','utility','Psst {{1}}... 👀 Module {{2}} is still waiting for you. 40 minutes, go!','URL: “Continue” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448','none',array['{student_first}','event:2']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_nudge_thu_s','j nudge thu s','j_nudge_thu_s','en','utility','📊 {{3}} classmates have already finished Module {{2}}. You''re one video away from catching up, {{1}}.','URL: “Continue” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448','none',array['{student_first}','event:2','field:classmates']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_nudge_sat_s','j nudge sat s','j_nudge_sat_s','en','utility','⏰ Final whistle this week, {{1}}! Finish Module {{2}} today, a new module drops tomorrow.','URL: “Continue” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448','none',array['{student_first}','event:2']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_pending_tue_s','j pending tue s','j_pending_tue_s','en','utility','Video ✅ Nice, {{1}}! Now the fun part of Module {{2}}: finish {{3}} to earn more AI points.','URL: “Continue” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448','none',array['{student_first}','event:2','event:4']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_pending_thu_s','j pending thu s','j_pending_thu_s','en','utility','So close, {{1}}! 🔥 Just {{3}} left on Module {{2}}. Finish it and climb the leaderboard.','URL: “Continue” → https://learn.beyondtatva.in/course | Phone Number: “Call us” → +917337645448','none',array['{student_first}','event:2','event:3']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_parent_digest_p','j parent digest p','j_parent_digest_p','kn','utility','📊 ಇಂದು {{1}} ಅವರ ಪ್ರಗತಿ (Module {{2}}): {{3}}','None | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448','none',array['{student_first}','event:2','event:digest']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_course_done_s','j course done s','j_course_done_s','en','utility','🏅 ACHIEVEMENT UNLOCKED: AI Superheroes Graduate
{{1}}, you passed {{2}} quizzes and finished with {{3}} AI points.
You now use AI for studies, creativity, life and building. Your certificate is ready. Be proud.','URL: “Get certificate” → https://learn.beyondtatva.in/certificates | Phone Number: “Call us” → +917337645448','image',array['{student_first}','event:2','event:4']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_course_done_p','j course done p','j_course_done_p','kn','utility','🏅 ಹೆಮ್ಮೆಯ ಕ್ಷಣ!
{{1}} AI Superpowers ಕೋರ್ಸ್ ಯಶಸ್ವಿಯಾಗಿ ಪೂರ್ಣಗೊಳಿಸಿದ್ದಾರೆ: 5 ಮಾಡ್ಯೂಲ್, {{2}} ಕ್ವಿಜ್, {{3}} ಅಸೈನ್‌ಮೆಂಟ್.
ಓದು, ಸೃಜನಶೀಲತೆ ಮತ್ತು ಭವಿಷ್ಯಕ್ಕೆ ಬೇಕಾದ AI ಕೌಶಲ್ಯ ಈಗ ಅವರ ಕೈಯಲ್ಲಿದೆ.','URL: “Certificate” → https://learn.beyondtatva.in/certificates | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448','none',array['{student_first}','event:2','event:3']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_review_s','j review s','j_review_s','en','utility','One last quest, {{1}}: rate the course in 2 minutes ⭐','URL: “Give feedback” → Paste your Google Form link | Phone Number: “Call us” → +917337645448','none',array['{student_first}']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_review_p','j review p','j_review_p','kn','utility','{{1}} ಅವರ ಕೋರ್ಸ್ ಬಗ್ಗೆ ನಿಮ್ಮ ಅಭಿಪ್ರಾಯ ನಮಗೆ ಮುಖ್ಯ 🙏','URL: “Give feedback” → Paste your Google Form link | Phone Number: “ಕರೆ ಮಾಡಿ” → +917337645448','none',array['{student_first}']::text[],true) on conflict(key) do nothing;
insert into public.wa_templates(key,title,campaign,language,category,body,buttons_preview,header_type,params,active) values ('j_referral_s','j referral s','j_referral_s','en','marketing','Final boss, {{1}}: bring your squad. 🤝 Share your invite code {{2}} with friends and climb to #1 on the leaderboard together.','None | Phone Number: “Call us” → +917337645448','none',array['{student_first}','event:2']::text[],true) on conflict(key) do nothing;
update public.automation_rules r set template_key=r.key where not r.enabled and r.template_key is null and exists(select from public.wa_templates t where t.key=r.key);
update public.wa_templates set params[2]='field:m0' where key in ('j_follow1_s','j_follow1_p','j_follow2_s','j_quest_s') and params[2]='event:2';
update public.wa_templates t set variable_options=(select coalesce(jsonb_agg(case
 when p='{student_first}' then jsonb_build_object('fallback_en','friend','fallback_kn','ನಿಮ್ಮ ಮಗು','max_len',20)
 when p='{school}' then jsonb_build_object('fallback_en','your school','fallback_kn','ನಿಮ್ಮ ಶಾಲೆ','max_len',60)
 else jsonb_build_object('max_len',60) end order by i),'[]') from unnest(t.params) with ordinality u(p,i))
where t.variable_options='[]' and (t.key like 'j\_%' or t.key like 'bt\_%');
create function public.wa_validate_template() returns trigger language plpgsql set search_path='' as $$
declare slots int[]; expected int[];
begin
 if jsonb_typeof(new.variable_options) is distinct from 'array' then raise exception 'Variable options must be a list'; end if;
 if exists(select from jsonb_array_elements(new.variable_options) o where jsonb_typeof(o)<>'object'
   or (o ? 'max_len' and (coalesce(o->>'max_len','') !~ '^([1-9]|[1-5][0-9]|60)$'))
   or length(coalesce(o->>'fallback_en',''))>60 or length(coalesce(o->>'fallback_kn',''))>60)
 then raise exception 'Use a character limit from 1 to 60 and fallbacks up to 60 characters';end if;
 if new.body='' then return new; end if;
 select array_agg(distinct m[1]::int order by m[1]::int) into slots from regexp_matches(new.body,'\{\{([0-9]+)\}\}','g') m;
 select array_agg(i order by i) into expected from generate_series(1,cardinality(new.params)) i;
 if slots is distinct from expected then raise exception 'Map one field for each numbered blank in the approved text'; end if;
 return new;
end; $$;
create trigger validate_wa_template before insert or update of body,params,variable_options on public.wa_templates for each row execute function public.wa_validate_template();

create or replace function public.automation_claim(p_limit int default 50)
returns table (id uuid, rule_key text, campaign text, phone text, name text, params jsonb, media_url text, tags text[], attributes jsonb)
language plpgsql security definer set search_path = '' as $$
begin
  update public.message_queue q set status = 'skipped', error = 'Expired'
  where q.status in ('queued', 'sending') and coalesce(q.due_at,q.created_at) < now() - make_interval(hours=>coalesce((select expiry_hours from public.automation_rules where key=q.rule_key),24));
  update public.message_queue q set status = 'skipped', error = 'Do not contact'
  where q.status in ('queued','sending') and public.automation_dnc(q.phone);
  return query
  with picked as (
    select q.id from public.message_queue q
    left join public.automation_rules r on r.key = q.rule_key
    where (q.rule_key is null or r.enabled)
      and coalesce(q.next_try,now())<=now() and public.wa_ist_hour() >= greatest(8,coalesce(r.from_hour,9)) and public.wa_ist_hour() < least(21,coalesce(r.to_hour,21)) and (q.status = 'queued' or (q.status = 'sending' and q.claimed_at < now() - interval '10 minutes'))
    order by r.priority desc nulls last,q.created_at
    limit least(greatest(coalesce(p_limit, 50), 1), 200)
    for update of q skip locked
  )
  update public.message_queue q set status = 'sending', claimed_at = now(), attempts = q.attempts + 1
  from picked
  where q.id = picked.id
  returning q.id, q.rule_key,
    coalesce((select t.campaign from public.wa_templates t where t.key = q.template_key),
             (select t.campaign from public.automation_rules r join public.wa_templates t on t.key = r.template_key where r.key = q.rule_key),
             (select r.campaign from public.automation_rules r where r.key = q.rule_key)),
    q.phone, q.name, q.params, q.media_url, q.tags, q.attributes;
end;
$$;
create function public.wa_retry_plan() returns trigger language plpgsql set search_path='' as $$
begin
 if old.status='sending' and new.status in ('queued','failed') and new.error is not null then
  if new.error ~* '(invalid (phone|number)|invalid destination|param(eter)? count|campaign.*not live)' or new.attempts>=4 then new.status:='failed';
  else new.status:='queued'; new.next_try:=case when new.error like 'AiSensy 429%' then now()+interval '1 minute' when new.attempts=1 then now()+interval '5 minutes' when new.attempts=2 then now()+interval '30 minutes' else (date_trunc('day',now() at time zone 'Asia/Kolkata')+interval '1 day 9 hours') at time zone 'Asia/Kolkata' end; end if;
 elsif new.status='queued' and new.attempts=0 and old.status<>'sending' then new.next_try:=null;
 end if;
 return new;
end; $$;
create trigger wa_retry before update of status on public.message_queue for each row execute function public.wa_retry_plan();
create function public.admin_wa_rule_options(p_key text,p_test boolean,p_priority smallint,p_expiry int,p_media text default null) returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.is_admin() then raise exception 'Admins only'; end if;
 update public.automation_rules set test_only=p_test,priority=p_priority,expiry_hours=p_expiry,media_url=nullif(p_media,'') where key=p_key;
end; $$;
revoke all on function public.admin_wa_rule_options from public,anon;
grant execute on function public.admin_wa_rule_options to authenticated;

-- A template test uses its own row and can never fall back to a family's number.
create function public.wa_queue_test(p_template text,p_params jsonb,p_media text default null) returns uuid
language plpgsql security definer set search_path='' as $$
declare t public.wa_templates; cfg public.wa_settings; queued uuid;
begin
 if not public.is_admin() then raise exception 'Admins only'; end if;
 select * into strict cfg from public.wa_settings where id;
 if cfg.test_phone is null then raise exception 'Save your test number in Sending settings first'; end if;
 select * into strict t from public.wa_templates where key=p_template;
 if t.header_type<>'none' and coalesce(nullif(p_media,''),t.media_url) is null then raise exception 'Attach the approved header first'; end if;
 if p_media is not null and p_media !~ '^https://' then raise exception 'Media link must start with https://';end if;
 if jsonb_typeof(p_params) is distinct from 'array' or jsonb_array_length(p_params)<>cardinality(t.params)
 or exists(select from jsonb_array_elements_text(p_params) v where length(trim(v)) not between 1 and 60) then raise exception 'Fill every blank before sending a test'; end if;
 insert into public.message_queue(template_key,dedupe,phone,name,params,media_url,test_send,sent_by)
 values(t.key,gen_random_uuid()::text,cfg.test_phone,'Studio test',p_params,coalesce(nullif(p_media,''),t.media_url),true,(select auth.uid())) returning id into queued;
 return queued;
end; $$;
revoke all on function public.wa_queue_test from public,anon;
grant execute on function public.wa_queue_test to authenticated;

-- Expose new event and calendar choices through the same target evaluator used by preview and dispatch.
alter table public.automation_rules drop constraint automation_rules_trigger_check;
alter table public.automation_rules add constraint automation_rules_trigger_check check(trigger in
 ('signup','access','module_open','lead_added','date','quiz_passed','assignment_submitted','payment','course_done','newsletter','daily','weekly','monthly','m0_started','m0_done'));
alter function public.custom_targets(public.automation_rules) rename to wa_original_targets;
create function public.custom_targets(r public.automation_rules)
returns table(student_id uuid,lead_id uuid,phone text,name text,due timestamptz,dedupe text)
language plpgsql stable security definer set search_path='' as $$
declare probe public.automation_rules:=r; day_ist date:=(now() at time zone 'Asia/Kolkata')::date;
begin
 if r.trigger in ('signup','access','module_open','lead_added','date') then
 return query select * from public.wa_original_targets(r);return;
 end if;
 probe.trigger:='date';probe.run_at:=now();
 return query with people as (select * from public.wa_original_targets(probe)),
 events as (
 select q.student_id as sid,q.created_at as at,'q'||q.id as ref from public.quiz_attempts q where r.trigger='quiz_passed' and q.passed
 union all select a.student_id,a.submitted_at,'a'||a.id from public.assignment_submissions a where r.trigger='assignment_submitted'
 union all select c.student_id,c.issued_at,'c'||c.id from public.certificates c where r.trigger='course_done'
 union all select b.claimed_by,b.created_at,'p'||b.id from public.purchases b where r.trigger='payment' and b.status='claimed'
 union all select null::uuid,n.created_at,'n'||n.id from public.newsletters n where r.trigger='newsletter'
 union all select lp.student_id,min(lp.updated_at),'m0' from public.lesson_progress lp join public.lessons l on l.id=lp.lesson_id join public.chapters ch on ch.id=l.chapter_id where ch.is_free and r.trigger in ('m0_started','m0_done') and (r.trigger='m0_started' or public.journey_m0_status(lp.student_id)='done') group by lp.student_id
 union all select null::uuid,(d::date + coalesce((r.run_at at time zone 'Asia/Kolkata')::time,'09:00'::time)) at time zone 'Asia/Kolkata','d'||d::date
 from generate_series(day_ist-1,day_ist,'1 day'::interval) d where r.trigger in ('daily','weekly','monthly') and (r.run_at is null or d::date >= (r.run_at at time zone 'Asia/Kolkata')::date)
 and (r.trigger<>'weekly' or extract(isodow from d)=extract(isodow from r.run_at at time zone 'Asia/Kolkata'))
 and (r.trigger<>'monthly' or extract(day from d)=extract(day from r.run_at at time zone 'Asia/Kolkata')))
 select p.student_id,p.lead_id,p.phone,p.name,e.at+make_interval(mins=>r.delay_minutes),p.dedupe||':'||e.ref
 from people p join events e on e.sid=p.student_id or (e.sid is null and r.trigger in ('newsletter','daily','weekly','monthly'));
end; $$;
revoke all on function public.custom_targets(public.automation_rules) from public,anon,authenticated;

create function public.wa_stamp_queue() returns trigger language plpgsql security definer set search_path='' as $$
begin
 new.test_send:=new.test_send or (select test_mode from public.wa_settings where id)
 or coalesce((select test_only from public.automation_rules where key=new.rule_key),false);
 if public.automation_dnc(new.phone) or exists(select from public.profiles p where p.id=new.student_id
 and (p.is_test or p.duplicate_of is not null or public.automation_dnc(public.automation_phone(p.guardian_phone)))) then
 new.status:='skipped';new.error:='Do not contact';
 end if;
 return new;
end; $$;
revoke all on function public.wa_stamp_queue from public,anon,authenticated;
create trigger wa_stamp before insert on public.message_queue for each row execute function public.wa_stamp_queue();

create function public.admin_wa_duplicate(p_key text) returns text language plpgsql security definer set search_path='' as $$
declare r public.automation_rules; k text;
begin
 if not public.is_admin() then raise exception 'Admins only'; end if;
 select * into strict r from public.automation_rules where key=p_key and custom;
 r.key:='c_'||substr(replace(gen_random_uuid()::text,'-',''),1,16);
 r.title:=left('Copy of '||r.title,80); r.enabled:=false;r.enabled_at:=null;r.updated_at:=now();
 insert into public.automation_rules select r.* returning key into k;return k;
end; $$;
revoke all on function public.admin_wa_duplicate from public,anon;
grant execute on function public.admin_wa_duplicate to authenticated;

alter table public.profiles add column wa_tags text[] not null default '{}', add column wa_language text check(wa_language in ('en','kn'));
alter table public.leads add column wa_tags text[] not null default '{}', add column wa_language text check(wa_language in ('en','kn'));
alter function public.custom_targets(public.automation_rules) rename to wa_event_targets;
create function public.custom_targets(r public.automation_rules)
returns table(student_id uuid,lead_id uuid,phone text,name text,due timestamptz,dedupe text)
language sql stable security definer set search_path='' as $$
 select x.* from public.wa_event_targets(coalesce((select jsonb_populate_record(r,jsonb_build_object(
   'recipient',aud.recipient,'aud_school',aud.school,'aud_grade',aud.grade,'aud_stage',aud.stage,'aud_m0',aud.m0))
   from public.wa_segments aud where aud.id=r.segment_id),r)) x
 left join public.wa_segments s on s.id=r.segment_id
 left join public.profiles p on p.id=x.student_id
 left join public.leads l on l.id=x.lead_id
 left join public.schools school on school.id=p.school_id
 left join public.course_access ca on ca.student_id=p.id and ca.course_id='ai-for-students'
 left join lateral (select max(lp.updated_at) as last_at from public.lesson_progress lp where lp.student_id=p.id) activity on true
 where (s.school is null or s.school=p.school_id or l.school_name=(select sc.name from public.schools sc where sc.id=s.school))
 and (s.grade is null or s.grade=coalesce(p.grade,l.grade))
 and (s.stage is null or s.stage='any' or (s.stage='enrolled')=(ca.student_id is not null))
 and (s.m0 is null or s.m0=public.journey_m0_status(p.id))
 and (not coalesce(s.filters ? 'schools',false) or s.filters->'schools' ? coalesce(school.name,l.school_name,''))
 and (not coalesce(s.filters ? 'sources',false) or s.filters->'sources' ? coalesce(l.source,ca.source,'LMS sign-up'))
 and (not coalesce(s.filters ? 'languages',false) or s.filters->'languages' ? coalesce(p.wa_language,l.wa_language,''))
 and (not coalesce(s.filters ? 'grades',false) or s.filters->'grades' ? coalesce(p.grade,l.grade)::text)
 and (not coalesce(s.filters ? 'tags',false) or (s.filters->'tags') ?| coalesce(p.wa_tags,l.wa_tags,'{}'))
 and (not coalesce(s.filters ? 'batch',false) or public.batch_number_for('ai-for-students',ca.granted_at)::text=s.filters->>'batch')
 and (s.filters->>'after' is null or coalesce(p.created_at,l.created_at) >= ((s.filters->>'after')::date::timestamp at time zone 'Asia/Kolkata'))
 and (s.filters->>'before' is null or coalesce(p.created_at,l.created_at) < (((s.filters->>'before')::date+1)::timestamp at time zone 'Asia/Kolkata'))
 and (s.filters->>'inactive' is null or coalesce(activity.last_at,p.created_at,l.created_at)<=now()-make_interval(days=>(s.filters->>'inactive')::int))
 and (s.filters->>'module' is null or exists(select from public.chapters ch where ch.course_id='ai-for-students' and ch.position=(s.filters->>'module')::int and public.journey_module_pct(p.id,ch.id)>=90))
 and not exists(select from public.purchases b where x.lead_id is not null and r.aud_stage='not_enrolled' and b.phone=public.automation_phone(x.phone) and b.status in ('pending','claimed'))
$$;
revoke all on function public.custom_targets(public.automation_rules), public.wa_event_targets(public.automation_rules) from public,anon,authenticated;
create or replace function public.admin_save_custom_rule(p jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_key text := nullif(trim(p ->> 'key'), '');
  v_trigger text := p ->> 'trigger';
  v_run timestamptz := nullif(p ->> 'run_at', '')::timestamptz;
begin
  if not public.is_admin() then raise exception 'Only an admin can edit automations' using errcode = '42501'; end if;
  if char_length(trim(coalesce(p ->> 'title', ''))) not between 1 and 80 then raise exception 'Give the rule a name (up to 80 letters)'; end if;
  if v_trigger in ('date','daily','weekly','monthly') and v_run is null then raise exception 'Pick a starting date and time'; end if;
  if v_trigger = 'date' and v_run < now() - interval '1 minute' then raise exception 'Pick a date and time in the future'; end if;
  if v_key is null then
    insert into public.automation_rules (key, title, description, position, custom, trigger, run_at) values
      ('c_' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 12), trim(p ->> 'title'), '', 200, true, v_trigger,
       case when v_trigger in ('date','daily','weekly','monthly') then v_run end)
    returning key into v_key;
  elsif not exists (select 1 from public.automation_rules where key = v_key and custom) then
    raise exception 'Unknown rule';
  end if;
  update public.automation_rules set
    segment_id=case when p ? 'segment_id' then nullif(p->>'segment_id','')::uuid else segment_id end,
    title = trim(p ->> 'title'), trigger = v_trigger,
    delay_minutes = case when v_trigger in ('date','daily','weekly','monthly') then 0 else coalesce((p ->> 'delay_minutes')::int, 0) end,
    from_hour = coalesce((p ->> 'from_hour')::smallint, 9), to_hour = coalesce((p ->> 'to_hour')::smallint, 21),
    run_at = case when v_trigger in ('date','daily','weekly','monthly') then v_run end,
    recipient = coalesce(p ->> 'recipient', 'parent'), aud_stage = coalesce(p ->> 'aud_stage', 'any'),
    aud_school = nullif(p ->> 'aud_school', '')::uuid, aud_grade = nullif(p ->> 'aud_grade', '')::smallint,
    aud_module = case when v_trigger = 'module_open' then nullif(p ->> 'aud_module', '')::smallint end,
    aud_m0 = nullif(p ->> 'aud_m0', ''), include_past = coalesce((p ->> 'include_past')::boolean, false),
    template_key = nullif(trim(p ->> 'template_key'), ''),
    enabled = enabled and nullif(trim(p ->> 'template_key'), '') is not null,
    updated_at = now()
  where key = v_key;
  return v_key;
end;
$$;

create function public.wa_student_field(k text, uid uuid, ch uuid) returns text language plpgsql stable security definer set search_path='' as $$
declare p public.profiles; a public.course_access; m public.chapters; next_m public.chapters; school public.schools; stats record; value text;
begin
 select * into p from public.profiles where id=uid;
 if p.id is null then return null; end if;
 select * into a from public.course_access where student_id=uid and course_id='ai-for-students';
 select * into school from public.schools where id=p.school_id;
 select * into m from public.chapters where id=ch;
 if m.id is null then select c.* into m from public.chapters c where c.course_id='ai-for-students' and public.chapter_release_for(c.id,uid)<=now() order by c.position desc limit 1;end if;
 select * into next_m from public.chapters where course_id='ai-for-students' and position>coalesce(m.position,0) order by position limit 1;
 case k
 when 'section' then value:=p.section;
 when 'batch' then value:=coalesce(school.name,'Batch '||public.batch_number_for('ai-for-students',a.granted_at));
 when 'batch_start' then value:=to_char(coalesce(school.batch_start,public.batch_start_for('ai-for-students',a.granted_at)) at time zone 'Asia/Kolkata','Dy DD Mon');
 when 'next_number' then value:=next_m.position::text;
 when 'next_title' then value:=next_m.title;
 when 'next_date' then value:=to_char(public.chapter_release_for(next_m.id,uid) at time zone 'Asia/Kolkata','Dy DD Mon');
 when 'module_number' then value:=m.position::text;
 when 'module_title' then value:=m.title;
 when 'module_blurb' then value:=coalesce(nullif(m.blurb,''),m.title);
 when 'module_percent' then value:=public.journey_module_pct(uid,m.id)::text;
 when 'remaining' then select * into stats from public.journey_module_state(uid,m.id); value:=concat_ws(' and ',case when not stats.quiz_ok then 'the quiz' end,case when not stats.asg_ok then 'the assignment' end);
 when 'm0' then value:=public.journey_m0_status(uid);
 when 'points' then value:=public.student_xp(uid)->>'total';
 when 'rank' then
 select (1+count(*))::text into value from public.profiles peer
 join public.course_access access on access.student_id=peer.id and access.course_id='ai-for-students'
 left join public.schools ps on ps.id=peer.school_id
 where not peer.is_test and peer.duplicate_of is null
 and coalesce(ps.batch_start,public.batch_start_for('ai-for-students',access.granted_at))=coalesce(school.batch_start,public.batch_start_for('ai-for-students',a.granted_at))
 and (public.student_xp(peer.id)->>'total')::int>coalesce((public.student_xp(uid)->>'total')::int,0);
 when 'quizzes' then select count(distinct quiz_id)::text into value from public.quiz_attempts where student_id=uid and passed;
 when 'assignments' then select count(distinct assignment_id)::text into value from public.assignment_submissions where student_id=uid;
 when 'classmates' then select count(*)::text into value from public.profiles peer where peer.school_id=p.school_id and peer.id<>uid and not peer.is_test and peer.duplicate_of is null and public.journey_module_pct(peer.id,m.id)>=90;
 when 'amount','receipt' then select case when k='amount' then round(amount_paise/100.0)::text else reference end into value from public.purchases where claimed_by=uid and status='claimed' order by claimed_at desc limit 1;
 when 'invite' then value:=p.invite_code;
 when 'link' then value:='https://learn.beyondtatva.in/course';
 when 'days' then value:=(current_date-p.created_at::date)::text;
 else value:=null;
 end case;
 return value;
end; $$;
revoke all on function public.wa_student_field from public,anon,authenticated;
create function public.wa_m0_line(student uuid,lang text) returns text
language sql stable security definer set search_path='' as $$
 select case public.journey_m0_status(student)
 when 'part' then case when lang='kn' then 'Module 0 ಅರ್ಧ ಮುಗಿದಿದೆ. ಇಂದು ಪೂರ್ಣಗೊಳಿಸಲಿ.' else 'You''re '||coalesce((select public.journey_module_pct(student,c.id)::text from public.chapters c where c.course_id='ai-for-students' and c.is_free order by position limit 1),'0')||'% into Module 0. Finish it today.' end
 when 'watched' then case when lang='kn' then 'Module 0 ನೋಡಿದ್ದಾರೆ. ಕ್ವಿಜ್ ಬಾಕಿ ಇದೆ.' else 'Module 0 watched. Take the quiz.' end
 when 'done' then case when lang='kn' then 'Module 0 ಪೂರ್ಣ. ಪೂರ್ಣ ಕೋರ್ಸ್‌ಗೆ ಸಿದ್ಧ.' else 'Module 0 done. You''re ready for the full course.' end
 else case when lang='kn' then 'Module 0 ಕೇವಲ 30 ನಿಮಿಷ. ಇಂದೇ ಶುರು ಮಾಡಲಿ.' else 'Module 0 takes just 30 minutes. Start today.' end end;
$$;
revoke all on function public.wa_m0_line from public,anon,authenticated;
-- Preview and sending use exactly the same variable resolution and cleaning.
create function public.wa_render_params(t public.wa_templates,inputs jsonb,event_values jsonb,lead uuid,student uuid,chapter uuid)
returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(left(trim(regexp_replace(coalesce(nullif(case
   when p ~ '^event:[1-9][0-9]?$' then event_values->>(split_part(p,':',2)::int-1)
   when p='field:m0' then public.wa_m0_line(student,t.language)
   when p like 'field:%' then public.wa_student_field(substr(p,7),student,chapter)
   when p='event:digest' and jsonb_array_length(event_values)>=5 then concat_ws(' | ','ವೀಡಿಯೊ '||(event_values->>2),'ಕ್ವಿಜ್ '||(event_values->>3),'ಅಸೈನ್‌ಮೆಂಟ್ '||(event_values->>4))
   when p like 'input:%' then inputs->>substr(p,7)
   when p='event:digest' then null
   else public.wa_fill(p,w.parent_name,w.student_name,w.school,w.grade,w.stage)
 end,''),nullif(t.variable_options->(i::int-1)->>('fallback_'||t.language),''),''),'[[:space:]]+',' ','g')),
 least(60,greatest(1,coalesce((t.variable_options->(i::int-1)->>'max_len')::int,60)))) order by i),'[]')
 from unnest(t.params) with ordinality u(p,i) left join public.wa_person(lead,student) w on true;
$$;
revoke all on function public.wa_render_params from public,anon,authenticated;

create function public.wa_preview(p_template text,p_segment uuid,p_values jsonb default '{}')
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare t public.wa_templates; s public.wa_segments; r public.automation_rules; person record; vals jsonb;
begin
 if not public.is_admin() then raise exception 'Admins only'; end if;
 select * into strict t from public.wa_templates where key=p_template;
 select * into strict s from public.wa_segments where id=p_segment;
 r.segment_id:=s.id;r.trigger:='date';r.run_at:=now();r.recipient:=s.recipient;r.aud_stage:=s.stage;
 select * into person from public.custom_targets(r) x where not public.automation_dnc(x.phone) order by x.student_id,x.lead_id limit 1;
 if not found then return jsonb_build_object('error','No eligible people in this audience');end if;
 vals:=public.wa_render_params(t,p_values,'[]',person.lead_id,person.student_id,null);
 return jsonb_build_object('name',person.name,'params',vals,'ready',not exists(select from jsonb_array_elements_text(vals) v where trim(v)=''));
end; $$;
revoke all on function public.wa_preview from public,anon;
grant execute on function public.wa_preview to authenticated;

-- Preserve the event's due time so a delayed scheduler cannot restart the expiry clock.
create or replace function public.automation_custom_tick() returns int
language plpgsql security definer set search_path='' as $$
declare r public.automation_rules; target record; n int:=0;
begin
 for r in select * from public.automation_rules where custom and enabled and template_key is not null loop
   for target in select * from public.custom_targets(r) x where x.phone is not null and x.due<=now()
     and x.due>now()-interval '7 days' and (r.include_past or x.due>=coalesce(r.enabled_at,now()))
     and not exists(select from public.message_queue q where q.rule_key=r.key and q.dedupe=left(x.dedupe,120)) loop
     if public._automation_enqueue(r.key,target.dedupe,target.phone,target.name,'[]',target.lead_id,target.student_id)='queued' then
       update public.message_queue set due_at=target.due,
         status=case when target.due<now()-make_interval(hours=>r.expiry_hours) then 'skipped' else status end,
         error=case when target.due<now()-make_interval(hours=>r.expiry_hours) then 'Expired' else error end
       where rule_key=r.key and dedupe=left(target.dedupe,120);
       n:=n+1;
     end if;
   end loop;
 end loop;
 return n;
end; $$;

-- Record the provider response and outcome together, including opt-out propagation.
create function public.wa_complete(p_id uuid,p_ok boolean,p_error text,p_reply text,p_optout boolean default false)
returns void language plpgsql security definer set search_path='' as $$
declare q public.message_queue;
begin
 select * into q from public.message_queue where id=p_id for update;
 if not found or q.status<>'sending' then return; end if;
 if p_optout and not q.test_send then
   perform public.automation_opted_out(p_id,coalesce(p_error,'Opted out on WhatsApp'));
 else
   perform public.automation_done(p_id,p_ok,p_error);
 end if;
 update public.message_queue set provider_reply=left(p_reply,200) where id=p_id;
end; $$;
revoke all on function public.wa_complete from public,anon,authenticated;
grant execute on function public.wa_complete to service_role;

create or replace function public.admin_save_template(p jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Only an admin can edit templates' using errcode = '42501'; end if;
  insert into public.wa_templates (key, title, campaign, language, category, params, body, media_url, active,header_type,variable_options)
  values (lower(trim(p ->> 'key')), trim(p ->> 'title'), trim(p ->> 'campaign'), coalesce(p ->> 'language', 'kn'),
          coalesce(p ->> 'category', 'marketing'),
          coalesce((select array_agg(trim(v)) from jsonb_array_elements_text(coalesce(p -> 'params', '[]')) v where trim(v) <> ''), '{}'),
          coalesce(p ->> 'body', ''), nullif(trim(p ->> 'media_url'), ''), coalesce((p ->> 'active')::boolean, true),coalesce(p->>'header_type','none'),coalesce(p->'variable_options','[]'))
  on conflict (key) do update set title = excluded.title, campaign = excluded.campaign, language = excluded.language,
    category = excluded.category, params = excluded.params, body = excluded.body, media_url = excluded.media_url,
    header_type=excluded.header_type,variable_options=excluded.variable_options,active = excluded.active, updated_at = now();
end;
$$;
