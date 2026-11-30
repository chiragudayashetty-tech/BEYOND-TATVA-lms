-- WhatsApp phase 2 + 3: the course journey as editable rules.
-- Adds: time of day after an event, several weekdays, conditions, once-per-person and max sends,
-- two events (module completed, weekly check of the current module), Module 0 in module rules,
-- more message fields, and the v3 templates with their rules (every rule starts Off).

alter table public.automation_rules
  add column at_time time,
  add column days smallint[] check (days <@ array[1,2,3,4,5,6,7]::smallint[]),
  add column conditions jsonb not null default '{}' check (jsonb_typeof(conditions) = 'object'),
  add column per_event boolean not null default true,
  add column max_sends smallint check (max_sends between 1 and 50);
alter table public.automation_rules drop constraint automation_rules_aud_module_check;
alter table public.automation_rules add constraint automation_rules_aud_module_check check (aud_module between 0 and 5);
alter table public.automation_rules drop constraint automation_rules_trigger_check;
alter table public.automation_rules add constraint automation_rules_trigger_check check (trigger in
 ('signup','access','module_open','lead_added','date','quiz_passed','assignment_submitted','payment','course_done','newsletter',
  'daily','weekly','monthly','m0_started','m0_done','module_done','module_weekday'));

-- Move a due time to the rule's time of day (India time): the same day if still ahead, else the next day.
create function public.wa_at_time(p_due timestamptz, p_at time) returns timestamptz
language sql immutable set search_path = '' as $$
  select case when p_at is null or p_due is null then p_due
    else (((p_due at time zone 'Asia/Kolkata')::date + p_at) at time zone 'Asia/Kolkata')
         + case when (((p_due at time zone 'Asia/Kolkata')::date + p_at) at time zone 'Asia/Kolkata') < p_due
                then interval '1 day' else interval '0' end end
$$;
revoke all on function public.wa_at_time(timestamptz, time) from public, anon;

-- The module a student is on now: the most recently opened one (Module 0 included).
create function public.wa_current_module(p_student uuid) returns uuid
language sql stable security definer set search_path = '' as $$
  select c.id from public.chapters c
  where c.course_id = 'ai-for-students' and c.position between 0 and 5
    and public.chapter_release_for(c.id, p_student) <= now()
  order by public.chapter_release_for(c.id, p_student) desc, c.position desc limit 1
$$;
revoke all on function public.wa_current_module(uuid) from public, anon, authenticated;

-- Does a target still meet the rule's conditions? Chapter = the module the message is about, if any.
-- conditions keys: video_below (0-100), pending (true = video done but quiz or assignment left),
-- inactive_days (no lesson activity for N days), modules_done_min (N).
create function public.wa_conditions_ok(r public.automation_rules, p_student uuid, p_chapter uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare c jsonb := r.conditions; ch uuid := coalesce(p_chapter, public.wa_current_module(p_student)); st record;
begin
  if c = '{}'::jsonb then return true; end if;
  if p_student is null then return not (c ? 'video_below' or c ? 'pending' or c ? 'modules_done_min' or c ? 'inactive_days'); end if;
  if c ? 'video_below' and (ch is null or public.journey_module_pct(p_student, ch) >= (c ->> 'video_below')::int) then return false; end if;
  if coalesce((c ->> 'pending')::boolean, false) then
    if ch is null then return false; end if;
    select * into st from public.journey_module_state(p_student, ch);
    if st.pct < 90 or (st.quiz_ok and st.asg_ok) then return false; end if;
  end if;
  if c ? 'inactive_days' and exists (select 1 from public.lesson_progress lp where lp.student_id = p_student
       and lp.updated_at > now() - make_interval(days => (c ->> 'inactive_days')::int)) then return false; end if;
  if c ? 'modules_done_min' and public.wa_modules_done(p_student) < (c ->> 'modules_done_min')::int then return false; end if;
  return true;
end $$;

create function public.wa_modules_done(p_student uuid) returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.chapters c
  where c.course_id = 'ai-for-students' and c.position between 0 and 5 and public.journey_module_pct(p_student, c.id) >= 90
$$;
revoke all on function public.wa_modules_done(uuid), public.wa_conditions_ok(public.automation_rules, uuid, uuid) from public, anon, authenticated;

-- New outer layer: new events, time of day, conditions, once-per-person and max sends.
alter function public.custom_targets(public.automation_rules) rename to wa_segment_targets;
create function public.custom_targets(r public.automation_rules)
returns table(student_id uuid, lead_id uuid, phone text, name text, due timestamptz, dedupe text)
language plpgsql stable security definer set search_path = '' as $$
declare probe public.automation_rules := r; day_ist date := (now() at time zone 'Asia/Kolkata')::date;
begin
  probe.trigger := 'date'; probe.run_at := now();
  return query
  with base as (
    select x.* from public.wa_segment_targets(r) x where r.trigger not in ('module_done', 'module_weekday')
    union all
    -- Module completed: video 90%+, quiz and assignment done. Time = last lesson activity in that module.
    select p.student_id, p.lead_id, p.phone, p.name, done.at, p.dedupe || ':' || ch.id
    from public.wa_segment_targets(probe) p
    join public.chapters ch on ch.course_id = 'ai-for-students' and ch.position between 0 and 5
      and (r.aud_module is null or ch.position = r.aud_module)
    cross join lateral (select st.* from public.journey_module_state(p.student_id, ch.id) st) s
    cross join lateral (select max(lp.updated_at) as at from public.lesson_progress lp join public.lessons l on l.id = lp.lesson_id
                        where lp.student_id = p.student_id and l.chapter_id = ch.id) done
    where r.trigger = 'module_done' and p.student_id is not null and s.pct >= 90 and s.quiz_ok and s.asg_ok and done.at is not null
    union all
    -- Weekly check of the module a student is on now, on the chosen weekdays at the rule's time.
    select p.student_id, p.lead_id, p.phone, p.name,
           (d::date + coalesce(r.at_time, '18:00'::time)) at time zone 'Asia/Kolkata',
           p.dedupe || ':' || cur.id || ':' || d::date
    from public.wa_segment_targets(probe) p
    cross join lateral (select public.wa_current_module(p.student_id) as id) cur
    join public.chapters ch on ch.id = cur.id and (r.aud_module is null or ch.position = r.aud_module)
    cross join generate_series(day_ist - 1, day_ist, interval '1 day') d
    where r.trigger = 'module_weekday' and p.student_id is not null and cur.id is not null
      and extract(isodow from d)::smallint = any (coalesce(r.days, array[extract(isodow from now() at time zone 'Asia/Kolkata')::smallint]))
  ), shaped as (
    select b.student_id, b.lead_id, b.phone, b.name,
           case when r.trigger = 'module_weekday' then b.due else public.wa_at_time(b.due, r.at_time) end as due,
           case when r.per_event then b.dedupe else 'c:' || coalesce(b.student_id, b.lead_id)::text end as dedupe,
           case when split_part(b.dedupe, ':', 3) ~ '^[0-9a-f-]{36}$' then split_part(b.dedupe, ':', 3)::uuid end as chapter
    from base b
  )
  select distinct on (s.dedupe) s.student_id, s.lead_id, s.phone, s.name, s.due, s.dedupe
  from shaped s
  where public.wa_conditions_ok(r, s.student_id, s.chapter)
    and (r.max_sends is null or (select count(*) from public.message_queue q where q.rule_key = r.key
         and q.status in ('queued', 'sending', 'sent')
         and (q.student_id = s.student_id or (s.student_id is null and q.lead_id = s.lead_id))) < r.max_sends
         or exists (select 1 from public.message_queue q where q.rule_key = r.key and q.dedupe = left(s.dedupe, 120)))
  order by s.dedupe, s.due;
end $$;
revoke all on function public.custom_targets(public.automation_rules), public.wa_segment_targets(public.automation_rules) from public, anon, authenticated;

-- More message fields for the v3 templates. Others fall through to the existing list.
alter function public.wa_student_field(text, uuid, uuid) rename to wa_student_field_base;
create function public.wa_student_field(k text, uid uuid, ch uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare m public.chapters; st record; v text;
begin
  if uid is null then return null; end if;
  select * into m from public.chapters where id = coalesce(ch, public.wa_current_module(uid));
  case k
  when 'watched' then v := coalesce(public.journey_module_pct(uid, m.id), 0)::text || '%';
  when 'module_label' then v := case when m.id is null then null else 'Module ' || m.position || ': ' || m.title end;
  when 'modules_done' then v := public.wa_modules_done(uid)::text || ' of 6';
  when 'pending' then
    if m.id is null then return null; end if;
    select * into st from public.journey_module_state(uid, m.id);
    v := 'Module ' || m.position || ' ' || concat_ws(' and ', case when not st.quiz_ok then 'quiz' end, case when not st.asg_ok then 'assignment' end);
    if st.quiz_ok and st.asg_ok then v := null; end if;
  when 'login' then select coalesce(nullif(u.email, ''), nullif(u.phone, '')) into v from auth.users u where u.id = uid;
  else v := public.wa_student_field_base(k, uid, ch);
  end case;
  return v;
end $$;
revoke all on function public.wa_student_field(text, uuid, uuid), public.wa_student_field_base(text, uuid, uuid) from public, anon, authenticated;

-- Studio saves the new rule fields. Same checks as before plus the new ones.
create or replace function public.admin_save_custom_rule(p jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_key text := nullif(trim(p ->> 'key'), '');
  v_trigger text := p ->> 'trigger';
  v_run timestamptz := nullif(p ->> 'run_at', '')::timestamptz;
  v_days smallint[] := case when jsonb_typeof(p -> 'days') = 'array'
    then (select array_agg(distinct d::smallint order by d::smallint) from jsonb_array_elements_text(p -> 'days') d) end;
  v_cond jsonb := coalesce(p -> 'conditions', '{}');
begin
  if not public.is_admin() then raise exception 'Only an admin can edit automations' using errcode = '42501'; end if;
  if char_length(trim(coalesce(p ->> 'title', ''))) not between 1 and 80 then raise exception 'Give the rule a name (up to 80 letters)'; end if;
  if v_trigger in ('date','daily','weekly','monthly') and v_run is null then raise exception 'Pick a starting date and time'; end if;
  if v_trigger = 'date' and v_run < now() - interval '1 minute' then raise exception 'Pick a date and time in the future'; end if;
  if v_trigger = 'module_weekday' and coalesce(cardinality(v_days), 0) = 0 then raise exception 'Pick at least one day of the week'; end if;
  if jsonb_typeof(v_cond) <> 'object' or exists (select 1 from jsonb_object_keys(v_cond) k
       where k not in ('video_below', 'pending', 'inactive_days', 'modules_done_min')) then raise exception 'Unknown condition'; end if;
  if v_cond ? 'video_below' and coalesce(v_cond ->> 'video_below', '') !~ '^([1-9][0-9]?|100)$' then raise exception 'Video condition must be 1 to 100'; end if;
  if v_cond ? 'inactive_days' and coalesce(v_cond ->> 'inactive_days', '') !~ '^([1-9]|[1-5][0-9]|60)$' then raise exception 'Inactive days must be 1 to 60'; end if;
  if v_cond ? 'modules_done_min' and coalesce(v_cond ->> 'modules_done_min', '') !~ '^[1-6]$' then raise exception 'Modules done must be 1 to 6'; end if;
  if v_cond ? 'pending' and jsonb_typeof(v_cond -> 'pending') <> 'boolean' then raise exception 'Pending must be true or false'; end if;
  if v_key is null then
    insert into public.automation_rules (key, title, description, position, custom, trigger, run_at) values
      ('c_' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 12), trim(p ->> 'title'), '', 200, true, v_trigger,
       case when v_trigger in ('date','daily','weekly','monthly') then v_run end)
    returning key into v_key;
  elsif not exists (select 1 from public.automation_rules where key = v_key and custom) then
    raise exception 'Unknown rule';
  end if;
  update public.automation_rules set
    segment_id = case when p ? 'segment_id' then nullif(p ->> 'segment_id', '')::uuid else segment_id end,
    title = trim(p ->> 'title'), trigger = v_trigger,
    delay_minutes = case when v_trigger in ('date','daily','weekly','monthly','module_weekday') then 0 else coalesce((p ->> 'delay_minutes')::int, 0) end,
    from_hour = coalesce((p ->> 'from_hour')::smallint, 9), to_hour = coalesce((p ->> 'to_hour')::smallint, 21),
    run_at = case when v_trigger in ('date','daily','weekly','monthly') then v_run end,
    recipient = coalesce(p ->> 'recipient', 'parent'), aud_stage = coalesce(p ->> 'aud_stage', 'any'),
    aud_school = nullif(p ->> 'aud_school', '')::uuid, aud_grade = nullif(p ->> 'aud_grade', '')::smallint,
    aud_module = case when v_trigger in ('module_open', 'module_done', 'module_weekday') then nullif(p ->> 'aud_module', '')::smallint end,
    aud_m0 = nullif(p ->> 'aud_m0', ''), include_past = coalesce((p ->> 'include_past')::boolean, false),
    template_key = nullif(trim(p ->> 'template_key'), ''),
    at_time = nullif(p ->> 'at_time', '')::time,
    days = case when v_trigger = 'module_weekday' then v_days end,
    conditions = v_cond,
    per_event = coalesce((p ->> 'per_event')::boolean, true),
    max_sends = nullif(p ->> 'max_sends', '')::smallint,
    send_values = case when jsonb_typeof(p -> 'send_values') = 'object' then p -> 'send_values' else send_values end,
    enabled = enabled and nullif(trim(p ->> 'template_key'), '') is not null,
    updated_at = now()
  where key = v_key;
  return v_key;
end;
$$;

-- v3 templates (30 Nov 2026). The text lives in AiSensy; Studio stores the blanks and the header type.
-- campaign = template name. Rows only fill blanks; nothing sends until a rule using one is switched On.
insert into public.wa_templates (key, title, campaign, language, category, params, body, header_type, active)
select v.k, v.title, v.k, v.lang, v.cat, v.params, '', v.hdr, true
from (values
 ('bt_wsfollow1','Workshop thank you (student)','en','marketing',array['{student_first}','{school}'],'image'),
 ('bt_wsfollow1kn','Workshop thank you (parent)','kn','marketing',array['{student_first}','{school}'],'image'),
 ('bt_wsfollow2','Can we call? (student)','en','marketing',array['{student_first}'],'video'),
 ('bt_wsfollow2kn','Can we call? (parent)','kn','marketing',array['{student_first}'],'video'),
 ('bt_wsfollow3','Workshop price ends tonight (student)','en','marketing',array['{student_first}','input:Offer price','input:Full value'],'none'),
 ('bt_wsfollow3kn','Workshop price ends tonight (parent)','kn','marketing',array['{student_first}','input:Offer price','input:Full value'],'none'),
 ('bt_nudge_d2','Sign-up day 2: Module 0 status','en','marketing',array['{student_first}','field:m0'],'none'),
 ('bt_nudge_d4','Sign-up day 4','en','marketing',array['{student_first}'],'none'),
 ('bt_nudge_d7','Sign-up day 7 (last)','en','marketing',array['{student_first}'],'none'),
 ('bt_nudge_kn','Sign-up day 3 (parent)','kn','marketing',array['{student_first}','field:m0'],'none'),
 ('bt_refer','Referral (student)','en','marketing',array['{student_first}','field:invite'],'none'),
 ('bt_refer_kn','Referral (parent)','kn','marketing',array['{student_first}','field:invite'],'none'),
 ('bt_callback','We will call you (student)','en','marketing',array['{student_first}'],'none'),
 ('bt_callback_kn','We will call you (parent)','kn','marketing',array['{student_first}'],'none'),
 ('bt_paid','Payment confirmed (student)','en','utility',array['{student_first}','field:receipt'],'none'),
 ('bt_paid_kn','Payment confirmed (parent)','kn','utility',array['{student_first}','field:receipt'],'none'),
 ('bt_login','Login details (student)','en','utility',array['{student_first}','field:login'],'document'),
 ('bt_login_kn','Login details (parent)','kn','utility',array['{student_first}','field:login'],'document'),
 ('bt_start','All set, start Module 0 (student)','en','utility',array['{student_first}'],'document'),
 ('bt_start_kn','All set (parent)','kn','utility',array['{student_first}'],'document'),
 ('bt_unlock_m0','Module 0 unlocked','en','utility',array['{student_first}'],'image'),
 ('bt_unlock_m1','Module 1 unlocked','en','utility',array['{student_first}'],'image'),
 ('bt_unlock_m2','Module 2 unlocked','en','utility',array['{student_first}'],'image'),
 ('bt_unlock_m3','Module 3 unlocked','en','utility',array['{student_first}'],'image'),
 ('bt_unlock_m4','Module 4 unlocked','en','utility',array['{student_first}'],'image'),
 ('bt_unlock_m5','Module 5 unlocked','en','utility',array['{student_first}'],'image'),
 ('bt_unlock_m0kn','Module 0 unlocked (parent)','kn','utility',array['{student_first}'],'none'),
 ('bt_unlock_m1kn','Module 1 unlocked (parent)','kn','utility',array['{student_first}'],'none'),
 ('bt_unlock_m2kn','Module 2 unlocked (parent)','kn','utility',array['{student_first}'],'none'),
 ('bt_unlock_m3kn','Module 3 unlocked (parent)','kn','utility',array['{student_first}'],'none'),
 ('bt_unlock_m4kn','Module 4 unlocked (parent)','kn','utility',array['{student_first}'],'none'),
 ('bt_unlock_m5kn','Module 5 unlocked (parent)','kn','utility',array['{student_first}'],'none'),
 ('bt_rem_m0a','Module 0 reminder Wed','en','utility',array['{student_first}','field:watched'],'none'),
 ('bt_rem_m1a','Module 1 reminder Wed','en','utility',array['{student_first}','field:watched'],'none'),
 ('bt_rem_m2a','Module 2 reminder Wed','en','utility',array['{student_first}','field:watched'],'none'),
 ('bt_rem_m3a','Module 3 reminder Wed','en','utility',array['{student_first}','field:watched'],'none'),
 ('bt_rem_m4a','Module 4 reminder Wed','en','utility',array['{student_first}','field:watched'],'none'),
 ('bt_rem_m5a','Module 5 reminder Wed','en','utility',array['{student_first}','field:watched'],'none'),
 ('bt_rem_m0b','Module 0 reminder Sat','en','utility',array['{student_first}','field:watched'],'none'),
 ('bt_rem_m1b','Module 1 reminder Sat','en','utility',array['{student_first}','field:watched'],'none'),
 ('bt_rem_m2b','Module 2 reminder Sat','en','utility',array['{student_first}','field:watched'],'none'),
 ('bt_rem_m3b','Module 3 reminder Sat','en','utility',array['{student_first}','field:watched'],'none'),
 ('bt_rem_m4b','Module 4 reminder Sat','en','utility',array['{student_first}','field:watched'],'none'),
 ('bt_rem_m5b','Module 5 reminder Sat','en','utility',array['{student_first}','field:watched'],'none'),
 ('bt_halfway','Halfway (student)','en','utility',array['{student_first}','field:modules_done','field:points'],'none'),
 ('bt_halfway_kn','Halfway (parent)','kn','utility',array['{student_first}','field:modules_done'],'none'),
 ('bt_quiz','Quiz or assignment waiting','en','utility',array['{student_first}','field:pending','input:Doubt session'],'none'),
 ('bt_cert','Certificate (student)','en','utility',array['{student_first}'],'document'),
 ('bt_cert_kn','Certificate (parent)','kn','utility',array['{student_first}'],'document'),
 ('bt_prog_sun_kn','Sunday progress (parent)','kn','utility',array['{student_first}','field:modules_done','field:points'],'none'),
 ('bt_prog_wed_kn','Wednesday progress (parent)','kn','utility',array['{student_first}','field:module_label','field:watched'],'none'),
 ('bt_optout','Opt-out confirmation (student)','en','utility',array['{student_first}'],'none'),
 ('bt_optout_kn','Opt-out confirmation (parent)','kn','utility',array['{student_first}'],'none')
) as v(k, title, lang, cat, params, hdr)
on conflict (key) do nothing;

update public.wa_templates t set variable_options = (select coalesce(jsonb_agg(case
   when p = '{student_first}' then jsonb_build_object('fallback_en', 'there', 'fallback_kn', 'ನಿಮ್ಮ ಮಗು', 'max_len', 20)
   when p = '{school}' then jsonb_build_object('fallback_en', 'your school', 'fallback_kn', 'ನಿಮ್ಮ', 'max_len', 60)
   when p = 'field:watched' then jsonb_build_object('fallback_en', '0%', 'fallback_kn', '0%', 'max_len', 5)
   else jsonb_build_object('max_len', 60) end order by i), '[]') from unnest(t.params) with ordinality u(p, i))
where t.key like 'bt\_%' and t.variable_options = '[]' and t.body = '';

-- v3 rules, all Off. Keys v3_*. Switch on in Studio once the AiSensy template is approved.
insert into public.automation_rules (key, title, description, position, custom, trigger, recipient, aud_stage, aud_module,
  delay_minutes, at_time, days, conditions, from_hour, to_hour, template_key, send_values, max_sends, per_event, include_past)
select v.key, v.title, v.note, 300 + v.ord, true, v.trg, v.rcp, v.stage, v.modl, v.delay, v.at::time, v.days::smallint[], v.cond::jsonb,
       v.fh, 21, v.tpl, v.vals::jsonb, null, true, false
from (values
 (1,'v3_ws1_kn','Workshop thank you, 7 PM (parent)','Lead added from a workshop. Add the workshop photo before switching on.','lead_added','parent','not_enrolled',null::smallint,0,'19:00',null,'{}',9,'bt_wsfollow1kn','{}'),
 (2,'v3_ws2_kn','Can we call? next morning 8 AM (parent)','','lead_added','parent','not_enrolled',null,720,'08:00',null,'{}',8,'bt_wsfollow2kn','{}'),
 (3,'v3_ws3_kn','Workshop price ends, day 2 6 PM (parent)','Set the two prices (numbers only) before switching on.','lead_added','parent','not_enrolled',null,1440,'18:00',null,'{}',9,'bt_wsfollow3kn','{"Offer price":"499","Full value":"799"}'),
 (4,'v3_nudge_d2','Sign-up day 2, 6 PM (student)','','signup','student','not_enrolled',null,2880,'18:00',null,'{}',9,'bt_nudge_d2','{}'),
 (5,'v3_nudge_kn','Sign-up day 3, 7 PM (parent)','','signup','parent','not_enrolled',null,4320,'19:00',null,'{}',9,'bt_nudge_kn','{}'),
 (6,'v3_nudge_d4','Sign-up day 4, 6 PM (student)','','signup','student','not_enrolled',null,5760,'18:00',null,'{}',9,'bt_nudge_d4','{}'),
 (7,'v3_nudge_d7','Sign-up day 7, 6 PM (student, last)','','signup','student','not_enrolled',null,10080,'18:00',null,'{}',9,'bt_nudge_d7','{}'),
 (8,'v3_paid','Payment confirmed (student)','','payment','student','enrolled',null,0,null,null,'{}',9,'bt_paid','{}'),
 (9,'v3_paid_kn','Payment confirmed (parent)','','payment','parent','enrolled',null,0,null,null,'{}',9,'bt_paid_kn','{}'),
 (10,'v3_login','Login details, 1 min after payment (student)','Attach the course guide PDF.','payment','student','enrolled',null,1,null,null,'{}',9,'bt_login','{}'),
 (11,'v3_login_kn','Login details, 1 min after payment (parent)','Attach the course guide PDF.','payment','parent','enrolled',null,1,null,null,'{}',9,'bt_login_kn','{}'),
 (12,'v3_start','All set, 6 min after payment (student)','Attach the course guide PDF.','payment','student','enrolled',null,6,null,null,'{}',9,'bt_start','{}'),
 (13,'v3_start_kn','All set, 6 min after payment (parent)','Attach the course guide PDF.','payment','parent','enrolled',null,6,null,null,'{}',9,'bt_start_kn','{}'),
 (14,'v3_unlock_m1','Module 1 unlocked, 10 AM (student)','Attach the Module 1 thumbnail.','module_open','student','enrolled',1,0,'10:00',null,'{}',9,'bt_unlock_m1','{}'),
 (15,'v3_unlock_m2','Module 2 unlocked, 10 AM (student)','Attach the Module 2 thumbnail.','module_open','student','enrolled',2,0,'10:00',null,'{}',9,'bt_unlock_m2','{}'),
 (16,'v3_unlock_m3','Module 3 unlocked, 10 AM (student)','Attach the Module 3 thumbnail.','module_open','student','enrolled',3,0,'10:00',null,'{}',9,'bt_unlock_m3','{}'),
 (17,'v3_unlock_m4','Module 4 unlocked, 10 AM (student)','Attach the Module 4 thumbnail.','module_open','student','enrolled',4,0,'10:00',null,'{}',9,'bt_unlock_m4','{}'),
 (18,'v3_unlock_m5','Module 5 unlocked, 10 AM (student)','Attach the Module 5 thumbnail.','module_open','student','enrolled',5,0,'10:00',null,'{}',9,'bt_unlock_m5','{}'),
 (19,'v3_unlock_m1kn','Module 1 unlocked, 7 PM (parent)','','module_open','parent','enrolled',1,0,'19:00',null,'{}',9,'bt_unlock_m1kn','{}'),
 (20,'v3_unlock_m2kn','Module 2 unlocked, 7 PM (parent)','','module_open','parent','enrolled',2,0,'19:00',null,'{}',9,'bt_unlock_m2kn','{}'),
 (21,'v3_unlock_m3kn','Module 3 unlocked, 7 PM (parent)','','module_open','parent','enrolled',3,0,'19:00',null,'{}',9,'bt_unlock_m3kn','{}'),
 (22,'v3_unlock_m4kn','Module 4 unlocked, 7 PM (parent)','','module_open','parent','enrolled',4,0,'19:00',null,'{}',9,'bt_unlock_m4kn','{}'),
 (23,'v3_unlock_m5kn','Module 5 unlocked, 7 PM (parent)','','module_open','parent','enrolled',5,0,'19:00',null,'{}',9,'bt_unlock_m5kn','{}'),
 (24,'v3_rem_m0a','Module 0 reminder Wed 6 PM, under 90%','','module_weekday','student','enrolled',0,0,'18:00','{3}','{"video_below":90}',9,'bt_rem_m0a','{}'),
 (25,'v3_rem_m1a','Module 1 reminder Wed 6 PM, under 90%','','module_weekday','student','enrolled',1,0,'18:00','{3}','{"video_below":90}',9,'bt_rem_m1a','{}'),
 (26,'v3_rem_m2a','Module 2 reminder Wed 6 PM, under 90%','','module_weekday','student','enrolled',2,0,'18:00','{3}','{"video_below":90}',9,'bt_rem_m2a','{}'),
 (27,'v3_rem_m3a','Module 3 reminder Wed 6 PM, under 90%','','module_weekday','student','enrolled',3,0,'18:00','{3}','{"video_below":90}',9,'bt_rem_m3a','{}'),
 (28,'v3_rem_m4a','Module 4 reminder Wed 6 PM, under 90%','','module_weekday','student','enrolled',4,0,'18:00','{3}','{"video_below":90}',9,'bt_rem_m4a','{}'),
 (29,'v3_rem_m5a','Module 5 reminder Wed 6 PM, under 90%','','module_weekday','student','enrolled',5,0,'18:00','{3}','{"video_below":90}',9,'bt_rem_m5a','{}'),
 (30,'v3_rem_m0b','Module 0 reminder Sat 6 PM, under 90%','','module_weekday','student','enrolled',0,0,'18:00','{6}','{"video_below":90}',9,'bt_rem_m0b','{}'),
 (31,'v3_rem_m1b','Module 1 reminder Sat 6 PM, under 90%','','module_weekday','student','enrolled',1,0,'18:00','{6}','{"video_below":90}',9,'bt_rem_m1b','{}'),
 (32,'v3_rem_m2b','Module 2 reminder Sat 6 PM, under 90%','','module_weekday','student','enrolled',2,0,'18:00','{6}','{"video_below":90}',9,'bt_rem_m2b','{}'),
 (33,'v3_rem_m3b','Module 3 reminder Sat 6 PM, under 90%','','module_weekday','student','enrolled',3,0,'18:00','{6}','{"video_below":90}',9,'bt_rem_m3b','{}'),
 (34,'v3_rem_m4b','Module 4 reminder Sat 6 PM, under 90%','','module_weekday','student','enrolled',4,0,'18:00','{6}','{"video_below":90}',9,'bt_rem_m4b','{}'),
 (35,'v3_rem_m5b','Module 5 reminder Sat 6 PM, under 90%','','module_weekday','student','enrolled',5,0,'18:00','{6}','{"video_below":90}',9,'bt_rem_m5b','{}'),
 (36,'v3_halfway','Halfway: Module 2 done, 6 PM (student)','','module_done','student','enrolled',2,0,'18:00',null,'{}',9,'bt_halfway','{}'),
 (37,'v3_halfway_kn','Halfway: Module 2 done, 7 PM (parent)','','module_done','parent','enrolled',2,0,'19:00',null,'{}',9,'bt_halfway_kn','{}'),
 (38,'v3_quiz','Quiz or assignment waiting, Fri 6 PM','Set the next doubt session before switching on.','module_weekday','student','enrolled',null,0,'18:00','{5}','{"pending":true}',9,'bt_quiz','{"Doubt session":"Saturday 7 PM"}'),
 (39,'v3_cert','Certificate, 6 PM (student)','Needs a certificate file header; see notes.','course_done','student','enrolled',null,0,'18:00',null,'{}',9,'bt_cert','{}'),
 (40,'v3_cert_kn','Certificate, 7 PM (parent)','Needs a certificate file header; see notes.','course_done','parent','enrolled',null,0,'19:00',null,'{}',9,'bt_cert_kn','{}'),
 (41,'v3_prog_sun_kn','Sunday progress 7 PM (parent)','','module_weekday','parent','enrolled',null,0,'19:00','{7}','{}',9,'bt_prog_sun_kn','{}'),
 (42,'v3_prog_wed_kn','Wednesday progress 7 PM (parent)','','module_weekday','parent','enrolled',null,0,'19:00','{3}','{}',9,'bt_prog_wed_kn','{}'),
 (43,'v3_refer','Referral, 2 days after course, 6 PM (student)','Keep Off until referral rewards exist.','course_done','student','enrolled',null,2880,'18:00',null,'{}',9,'bt_refer','{}'),
 (44,'v3_refer_kn','Referral, 2 days after course, 7 PM (parent)','Keep Off until referral rewards exist.','course_done','parent','enrolled',null,2880,'19:00',null,'{}',9,'bt_refer_kn','{}')
) as v(ord, key, title, note, trg, rcp, stage, modl, delay, at, days, cond, fh, tpl, vals)
on conflict (key) do nothing;
-- Module 0 is not a module_open event (it is open from sign-up); v3_start covers paid students.
-- Reply-triggered messages (bt_callback*, bt_optout*) need AiSensy webhooks, which the Basic plan lacks.

-- Studio: set WhatsApp tags and language on a student or a lead (used by audience filters).
create function public.admin_set_wa_person(p_student uuid, p_lead uuid, p_tags text[], p_language text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_tags text[] := (select coalesce(array_agg(distinct lower(trim(t)) order by lower(trim(t))), '{}')
                          from unnest(coalesce(p_tags, '{}')) t where trim(t) <> '');
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  if (p_student is null) = (p_lead is null) then raise exception 'Pick one student or one lead'; end if;
  if cardinality(v_tags) > 10 or exists (select 1 from unnest(v_tags) t where t !~ '^[a-z0-9 _-]{1,30}$')
    then raise exception 'Up to 10 tags, letters and numbers only, 30 characters each'; end if;
  if p_language is not null and p_language not in ('en', 'kn') then raise exception 'Language must be English or Kannada'; end if;
  if p_student is not null then
    update public.profiles set wa_tags = v_tags, wa_language = p_language where id = p_student;
  else
    update public.leads set wa_tags = v_tags, wa_language = p_language where id = p_lead;
  end if;
  if not found then raise exception 'Not found'; end if;
end $$;
revoke all on function public.admin_set_wa_person(uuid, uuid, text[], text) from public, anon;
grant execute on function public.admin_set_wa_person(uuid, uuid, text[], text) to authenticated;
