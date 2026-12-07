-- WhatsApp V3 production hardening + dynamic weekly parent reports (Modules 2–5).
-- Root causes and rollout: docs/WHATSAPP-V3-HARDENING.md. Nothing here sends a message or changes a live rule:
-- every new column is null/off by default, and the three dynamic rules are created by hand (Off) after review.

-- 1. Rules: cross-rule exclusion group + where the module comes from.
alter table public.automation_rules
  add column if not exists dedupe_group text,
  add column if not exists module_source text;
alter table public.automation_rules
  add constraint automation_rules_dedupe_group_check check (dedupe_group ~ '^[a-z0-9_]{1,40}$'),
  add constraint automation_rules_module_source_check check (module_source in ('event', 'current'));

-- 2. Queue: group identity, intended time vs retry time, hard expiry.
alter table public.message_queue
  add column if not exists dedupe_group text,
  add column if not exists group_key text,
  add column if not exists intended_at timestamptz,
  add column if not exists expires_at timestamptz;
alter table public.message_queue
  add constraint message_queue_group_check check ((dedupe_group is null) = (group_key is null) and char_length(group_key) <= 160);
-- At most one live (waiting / sending / sent) message per person per group (per module for module groups).
-- Failed and skipped rows do not count, so they never block a later eligible message. Enforced by the index: concurrency-safe.
create unique index if not exists message_queue_group_live_idx on public.message_queue (dedupe_group, group_key, test_send)
  where dedupe_group is not null and status in ('queued', 'sending', 'sent');

-- 3. Events parked until a student is linked (guest payment claimed later). Engine-only table.
create table if not exists public.wa_event_waits (
  rule_key text not null references public.automation_rules(key) on delete cascade,
  event_id bigint not null references public.wa_events(id) on delete cascade,
  due_at timestamptz not null,
  until_at timestamptz not null,
  primary key (rule_key, event_id)
);
create index if not exists wa_event_waits_event_idx on public.wa_event_waits (event_id);
alter table public.wa_event_waits enable row level security;
create policy "admins read event waits" on public.wa_event_waits for select to authenticated using ((select public.is_admin()));

-- 4. Cost estimates (₹ per message; estimates until reconciled with AiSensy billing).
alter table public.wa_settings
  add column if not exists rate_marketing numeric(6,3) not null default 1.09,
  add column if not exists rate_utility numeric(6,3) not null default 0.145;

-- 5. Backfill intended/expiry for messages already waiting, so nothing changes for them.
update public.message_queue q set intended_at = coalesce(q.due_at, q.created_at),
  expires_at = coalesce(q.due_at, q.created_at) + make_interval(hours => coalesce((select r.expiry_hours from public.automation_rules r where r.key = q.rule_key), 24))
where q.status in ('queued', 'sending') and q.intended_at is null;

-- ── Pricing: one resolver for checkout and WhatsApp ──────────────────────────────────────────────
-- School price while its offer is running (no end date = always), else the course price. No invented fallback:
-- null when neither is set, and price-dependent messages are then blocked.
create or replace function public.checkout_price_inr(p_course text, p_student uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select s.price_inr from public.profiles p join public.schools s on s.id = p.school_id
     where p.id = p_student and s.price_inr is not null and (s.offer_ends_at is null or s.offer_ends_at > now())),
    (select c.price_inr from public.courses c where c.id = p_course))
$$;
revoke execute on function public.checkout_price_inr(text, uuid) from public, anon;
grant execute on function public.checkout_price_inr(text, uuid) to authenticated, service_role;

-- Same rule for a lead without an account (school matched by name, as wa_field_value does).
create or replace function public.wa_price_for(p_student uuid, p_lead uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select case when p_student is not null then public.checkout_price_inr('ai-for-students', p_student)
    else coalesce((select s.price_inr from public.leads l join public.schools s on s.name = l.school_name
                   where l.id = p_lead and s.price_inr is not null and (s.offer_ends_at is null or s.offer_ends_at > now()) limit 1),
                  (select c.price_inr from public.courses c where c.id = 'ai-for-students')) end
$$;
revoke execute on function public.wa_price_for(uuid, uuid) from public, anon, authenticated;

-- ── Exact module video progress (not rounded: 0.5 is started, 89.9 is not watched). Null = module has no video. ──
create or replace function public.wa_module_pct_exact(p_student uuid, p_chapter uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select case when count(l.id) = 0 then null else avg(coalesce(lp.watched_pct, 0))::numeric end
  from public.lessons l
  left join public.lesson_progress lp on lp.lesson_id = l.id and lp.student_id = p_student
  where l.chapter_id = p_chapter
$$;
revoke execute on function public.wa_module_pct_exact(uuid, uuid) from public, anon, authenticated;

-- ── Payment of one event: the exact successful purchase behind a payment_success event. ──
-- Never the latest purchase, never a login id, school price or failed attempt. Null (→ message blocked) when the
-- purchase is gone, revoked, free (complimentary) or has no reference.
create or replace function public.wa_event_payment(p_event bigint, p_what text)
returns text language sql stable security definer set search_path = '' as $$
  select case p_what
    when 'pay_amount' then case when pu.amount_paise % 100 = 0 then (pu.amount_paise / 100)::text
                                else to_char(pu.amount_paise / 100.0, 'FM9999990.00') end
    when 'pay_ref' then nullif(trim(pu.reference), '') end
  from public.wa_events e join public.purchases pu on pu.id::text = e.ref
  where e.id = p_event and e.kind = 'payment_success' and pu.status in ('pending', 'claimed')
    and coalesce(pu.amount_paise, 0) > 0 and nullif(trim(pu.reference), '') is not null
$$;
revoke execute on function public.wa_event_payment(bigint, text) from public, anon, authenticated;

-- ── Fillers: module results + price. Older keys still go to the previous resolver unchanged. ──
alter function public.wa_student_field(text, uuid, uuid) rename to wa_student_field_v5;
create or replace function public.wa_student_field(k text, uid uuid, ch uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare base text := k; m uuid; v text; pct numeric; a record;
begin
  if uid is null then return null; end if;
  if k ~ '^[a-z_]+@[0-5]$' then base := split_part(k, '@', 1); end if;
  if base not in ('watched_pct', 'quiz_result', 'assignment_result', 'price', 'module_video') then
    return public.wa_student_field_v5(k, uid, ch);
  end if;
  if base = 'price' then return public.checkout_price_inr('ai-for-students', uid)::text; end if;
  if k ~ '@[0-5]$' then
    select c.id into ch from public.chapters c where c.course_id = 'ai-for-students' and c.position = split_part(k, '@', 2)::int order by c.id limit 1;
    if ch is null then return null; end if;
  end if;
  m := coalesce(ch, public.wa_current_module(uid));
  if m is null then return null; end if;
  case base
  when 'watched_pct', 'module_video' then
    pct := public.wa_module_pct_exact(uid, m);
    if pct is null then return null; end if;            -- no video in this module: missing, not zero
    -- Shown number agrees with the report category: started but under 1% shows 1, under 90 never rounds up to 90.
    v := (case when pct > 0 and pct < 1 then 1 else floor(pct) end)::int::text
         || case when base = 'watched_pct' then '%' else '' end;
  when 'quiz_result' then
    if not exists (select 1 from public.quizzes q where q.chapter_id = m and q.published) then return 'No quiz'; end if;
    select qa.score, qa.total, qa.passed into a from public.quiz_attempts qa join public.quizzes q on q.id = qa.quiz_id
      where q.chapter_id = m and qa.student_id = uid order by qa.passed desc, qa.score * 1.0 / nullif(qa.total, 0) desc nulls last, qa.created_at desc limit 1;
    if a is null or a.total is null then return 'Not attempted'; end if;
    v := a.score || '/' || a.total || case when a.passed then ' (passed)' else ' (not passed yet)' end;
  else -- assignment_result
    if not exists (select 1 from public.assignments x where x.chapter_id = m and x.published) then return 'No assignment'; end if;
    select b.status, b.marks into a from public.assignment_submissions b join public.assignments x on x.id = b.assignment_id
      where x.chapter_id = m and b.student_id = uid order by (b.status = 'graded') desc, b.updated_at desc limit 1;
    v := case when a.status is null then 'Not submitted'
              when a.status = 'graded' then 'Evaluated' || coalesce(': ' || a.marks || ' marks', '')
              when a.status = 'returned' then 'Returned for changes'
              else 'Pending review' end;
  end case;
  return v;
end $$;
revoke execute on function public.wa_student_field(text, uuid, uuid) from public, anon, authenticated;
revoke execute on function public.wa_student_field_v5(text, uuid, uuid) from public, anon, authenticated;

-- ── Render with the triggering event: payment fillers come from that event only. Strict fillers never take a fallback. ──
create or replace function public.wa_render_params(t public.wa_templates, inputs jsonb, event_values jsonb, lead uuid, student uuid, chapter uuid, p_event bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
 select coalesce(jsonb_agg(left(trim(regexp_replace(coalesce(nullif(case
   when p ~ '^event:[1-9][0-9]?$' then event_values->>(split_part(p,':',2)::int-1)
   when p='field:m0' then public.wa_m0_line(student,t.language)
   when p in ('field:pay_amount','field:pay_ref') then public.wa_event_payment(p_event, substr(p,7))
   when p='field:price' then public.wa_price_for(student, lead)::text
   when p like 'field:%' then public.wa_student_field(substr(p,7),student,chapter)
   when p='event:digest' and jsonb_array_length(event_values)>=5 then concat_ws(' | ','ವೀಡಿಯೊ '||(event_values->>2),'ಕ್ವಿಜ್ '||(event_values->>3),'ಅಸೈನ್‌ಮೆಂಟ್ '||(event_values->>4))
   when p like 'input:%' then inputs->>substr(p,7)
   when p='event:digest' then null
   else public.wa_fill(p,w.parent_name,w.student_name,w.school,w.grade,w.stage)
 end,''),case when p in ('field:pay_amount','field:pay_ref','field:price','field:amount','field:receipt') then null
              else nullif(t.variable_options->(i::int-1)->>('fallback_'||t.language),'') end,''),'[[:space:]]+',' ','g')),
 least(60,greatest(1,coalesce((t.variable_options->(i::int-1)->>'max_len')::int,60)))) order by i),'[]')
 from unnest(t.params) with ordinality u(p,i) left join public.wa_person(lead,student) w on true;
$$;
revoke execute on function public.wa_render_params(public.wa_templates, jsonb, jsonb, uuid, uuid, uuid, bigint) from public, anon, authenticated;

create or replace function public.wa_render_params(t public.wa_templates, inputs jsonb, event_values jsonb, lead uuid, student uuid, chapter uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select public.wa_render_params(t, inputs, event_values, lead, student, chapter, null::bigint)
$$;

-- Why a filled message cannot go out (null = fine). Shown as the skip reason.
create or replace function public.wa_mapping_problem(t public.wa_templates, p jsonb, p_media text)
returns text language plpgsql stable set search_path = '' as $$
declare i int;
begin
  if t.key is null then return 'Template missing'; end if;
  if not t.active then return 'Template switched off'; end if;
  if trim(t.campaign) = '' then return 'Template has no AiSensy campaign name'; end if;
  if cardinality(t.params) <> jsonb_array_length(coalesce(p, '[]')) then
    return 'Template has ' || cardinality(t.params) || ' blanks but ' || jsonb_array_length(coalesce(p, '[]')) || ' values'; end if;
  for i in 1..cardinality(t.params) loop
    if trim(coalesce(p ->> (i - 1), '')) = '' or (p ->> (i - 1)) ~ '^(event:|input:|\{.+\}$)' then
      return 'Blank value for {{' || i || '}} (' || coalesce(nullif(t.params[i], ''), 'not mapped') || ')'; end if;
  end loop;
  if t.header_type <> 'none' and p_media is null then return 'Missing ' || t.header_type || ' for the template header'; end if;
  return null;
end $$;
revoke execute on function public.wa_mapping_problem(public.wa_templates, jsonb, text) from public, anon, authenticated;

-- Header file: the rule's, the template's, or "module:thumbnail" = the module's own picture.
create or replace function public.wa_rule_media(r public.automation_rules, t public.wa_templates, p_module smallint)
returns text language sql stable security definer set search_path = '' as $$
  select case when r.media_url = 'module:thumbnail'
    then (select nullif(c.thumbnail_url, '') from public.chapters c where c.id = public.wa_chapter_of(p_module))
    else coalesce(r.media_url, t.media_url) end
$$;
revoke execute on function public.wa_rule_media(public.automation_rules, public.wa_templates, smallint) from public, anon, authenticated;

-- ── Conditions: "current module" (batch schedule) and >= / <= ──
create or replace function public.wa_eval(p_tree jsonb, p_student uuid, p_lead uuid, p_event_module smallint default null)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare item jsonb; m smallint;
begin
  if p_tree is null or p_tree = '{}'::jsonb then return true; end if;
  if p_tree ? 'all' then
    for item in select * from jsonb_array_elements(p_tree -> 'all') loop
      if not public.wa_eval(item, p_student, p_lead, p_event_module) then return false; end if;
    end loop;
    return true;
  end if;
  if p_tree ? 'any' then
    for item in select * from jsonb_array_elements(p_tree -> 'any') loop
      if public.wa_eval(item, p_student, p_lead, p_event_module) then return true; end if;
    end loop;
    return false;
  end if;
  m := case when p_tree ->> 'module' = 'event' then p_event_module
            -- the rule's stored module when it has one (dynamic reports), else the student's current module now
            when p_tree ->> 'module' = 'current' then coalesce(p_event_module, public.wa_module_of(public.wa_current_module(p_student)))
            when p_tree ->> 'module' ~ '^[0-5]$' then (p_tree ->> 'module')::smallint end;
  if p_tree ->> 'module' = 'current' and m is null then return false; end if;
  return public.wa_cmp(public.wa_field_value(p_tree ->> 'field', p_student, p_lead, m,
           jsonb_strip_nulls(jsonb_build_object('days', p_tree -> 'days'))), p_tree ->> 'op', p_tree -> 'value');
end $$;

create or replace function public.wa_cmp(v jsonb, op text, target jsonb)
returns boolean language plpgsql immutable set search_path = '' as $$
declare blank boolean := v is null or v in ('""'::jsonb, '[]'::jsonb, 'null'::jsonb);
begin
  if op = 'empty' then return blank; end if;
  if op = 'not_empty' then return not blank; end if;
  if blank or target is null then return false; end if;
  if jsonb_typeof(v) = 'array' then
    return case op when 'contains' then v ? (target #>> '{}') when 'not_contains' then not v ? (target #>> '{}') else false end;
  end if;
  if jsonb_typeof(v) = 'number' then
    return case op
      when 'eq' then (v #>> '{}')::numeric = (target #>> '{}')::numeric
      when 'neq' then (v #>> '{}')::numeric <> (target #>> '{}')::numeric
      when 'gt' then (v #>> '{}')::numeric > (target #>> '{}')::numeric
      when 'gte' then (v #>> '{}')::numeric >= (target #>> '{}')::numeric
      when 'lt' then (v #>> '{}')::numeric < (target #>> '{}')::numeric
      when 'lte' then (v #>> '{}')::numeric <= (target #>> '{}')::numeric
      when 'between' then (v #>> '{}')::numeric between (target ->> 0)::numeric and (target ->> 1)::numeric
      else false end;
  end if;
  return case op
    when 'eq' then lower(v #>> '{}') = lower(target #>> '{}')
    when 'neq' then lower(v #>> '{}') <> lower(target #>> '{}')
    when 'contains' then strpos(lower(v #>> '{}'), lower(target #>> '{}')) > 0
    when 'not_contains' then strpos(lower(v #>> '{}'), lower(target #>> '{}')) = 0
    else false end;
exception when others then return false;
end $$;

-- Light check for messages due later: only what can never change. Everything else is checked when they are due.
create or replace function public.wa_rule_block_now(p_rule public.automation_rules, p_student uuid, p_phone text)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when p_rule.mode = 'off' or p_rule.archived_at is not null then 'Rule is off'
    when p_student is not null and exists (select 1 from public.profiles p where p.id = p_student and (p.is_test or p.duplicate_of is not null)) then 'Test or duplicate account'
    when public.automation_dnc(p_phone) then 'Opted out' end
$$;
revoke execute on function public.wa_rule_block_now(public.automation_rules, uuid, text) from public, anon, authenticated;

-- ── Queue stamp: intended time and a hard expiry that delays never extend. ──
create or replace function public.wa_stamp_queue()
returns trigger language plpgsql security definer set search_path = '' as $$
declare r public.automation_rules;
begin
 new.test_send:=new.test_send or (select test_mode from public.wa_settings where id)
 or coalesce((select test_only from public.automation_rules where key=new.rule_key),false);
 if public.automation_dnc(new.phone) or exists(select from public.profiles p where p.id=new.student_id
 and (p.is_test or p.duplicate_of is not null or public.automation_dnc(public.automation_phone(p.guardian_phone)))) then
 new.status:='skipped';new.error:='Do not contact';
 end if;
 select * into r from public.automation_rules where key = new.rule_key;
 new.intended_at := coalesce(new.intended_at, new.due_at, now());
 new.expires_at := coalesce(new.expires_at, new.intended_at + make_interval(hours =>
   case when r.purpose = 'service' then greatest(coalesce(r.expiry_hours, 24), 48) else coalesce(r.expiry_hours, 24) end));
 return new;
end; $$;

-- ── Delay: moves only the next try. The intended time stays; past the expiry it is skipped, never stretched. ──
create or replace function public.wa_delay(p_id uuid, p_at timestamptz, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare q public.message_queue;
begin
  select * into q from public.message_queue where id = p_id;
  if q.expires_at is not null and p_at > q.expires_at then
    update public.message_queue set status = 'skipped', error = left('Expired: ' || p_reason || ' until '
      || to_char(p_at at time zone 'Asia/Kolkata', 'DD Mon HH24:MI') || ' IST, after its expiry '
      || to_char(q.expires_at at time zone 'Asia/Kolkata', 'DD Mon HH24:MI') || ' IST', 300) where id = p_id;
    return;
  end if;
  update public.message_queue set status = 'queued', next_try = p_at, due_at = coalesce(due_at, p_at),
    attempts = greatest(0, attempts - 1), error = null
  where id = p_id returning * into q;
  perform public.wa_decide(q.rule_key, q.id, q.event_id, q.student_id, q.lead_id, q.phone, 'delayed',
    p_reason || ': moved to ' || to_char(p_at at time zone 'Asia/Kolkata', 'DD Mon HH24:MI') || ' IST');
end $$;

-- ── Enqueue ──
create or replace function public.wa_v3_enqueue(p_rule public.automation_rules, p_event bigint, p_student uuid, p_lead uuid, p_module smallint,
  p_due timestamptz, p_occ text, p_phone text default null, p_values jsonb default '[]')
returns integer language plpgsql security definer set search_path = '' as $$
declare rcp record; who text := coalesce(p_student::text, p_lead::text, p_phone); dd text; why text; tk text; t public.wa_templates;
  w record; params jsonb; n int := 0; due timestamptz := public.wa_next_slot(p_due, p_rule.at_time);
  tf boolean := coalesce((select s.test_mode from public.wa_settings s limit 1), true) or coalesce(p_rule.test_only, false);
  live int; tries int; total int; gk text; other record; v_log boolean := p_event is not null or p_rule.module_source is not null;
begin
  if (p_rule.frequency = 'once_per_module' or p_rule.module_source is not null) and p_module is null then
    if p_event is not null then perform public.wa_decide(p_rule.key, null, p_event, p_student, p_lead, p_phone, 'skipped', 'No module for this person'); end if;
    return 0;
  end if;
  for rcp in select * from public.wa_recipients(p_rule, p_student, p_lead, p_phone) loop
    dd := left(case p_rule.frequency
      when 'once_per_person' then 'v3:' || who
      when 'once_per_module' then 'v3:' || who || ':m' || p_module::text
      when 'once_per_event' then 'v3:' || coalesce('e' || p_event, p_occ) || ':' || who
      else 'v3:' || who || ':' || coalesce('e' || p_event, p_occ) end || ':' || rcp.role, 112);
    -- A waiting or sent copy blocks; failed copies allow up to 3 tries; skipped copies (re-checked and not due) never block.
    select count(*) filter (where q.status in ('queued', 'sending', 'sent')), count(*) filter (where q.status = 'failed'), count(*)
      into live, tries, total
    from public.message_queue q where q.rule_key = p_rule.key and (q.dedupe = dd or left(q.dedupe, char_length(dd) + 2) = dd || ':r');
    if live > 0 or tries >= 3 then continue; end if;
    if total > 0 then dd := dd || ':r' || total; end if;
    -- Due later: persist the candidate; audience, payment, progress and stop conditions are checked when it is due.
    why := case when due > now() + interval '5 minutes' then public.wa_rule_block_now(p_rule, p_student, rcp.phone)
                else public.wa_rule_block(p_rule, p_student, p_lead, p_module, rcp.phone) end;
    tk := public.wa_template_for(p_rule.template_key, rcp.lang);
    if why is null and tk is null then why := 'No ' || case rcp.lang when 'kn' then 'Kannada' else 'English' end || ' version of this template'; end if;
    gk := null;
    if why is null and p_rule.dedupe_group is not null then
      gk := left(who || case when p_rule.module_source is not null or p_rule.frequency = 'once_per_module' then ':m' || p_module else '' end
                 || ':' || rcp.role, 160);
      select q.id, q.status, coalesce(ar.priority, 0) prio, ar.title into other from public.message_queue q
        left join public.automation_rules ar on ar.key = q.rule_key
        where q.dedupe_group = p_rule.dedupe_group and q.group_key = gk and q.test_send = tf and q.status in ('queued', 'sending', 'sent')
        for update of q;
      if other.id is not null then
        if other.status in ('sending', 'sent') then why := 'Already sent in group ' || p_rule.dedupe_group || ' (' || coalesce(other.title, 'another rule') || ')';
        elsif other.prio >= p_rule.priority then why := 'Waiting in group ' || p_rule.dedupe_group || ': ' || coalesce(other.title, 'another rule');
        else
          update public.message_queue set status = 'skipped', error = left('Replaced by: ' || p_rule.title, 300) where id = other.id and status = 'queued';
        end if;
      end if;
    end if;
    if why is not null then
      if v_log then perform public.wa_decide(p_rule.key, null, p_event, p_student, p_lead, rcp.phone, 'skipped', why); end if;
      continue;
    end if;
    select * into t from public.wa_templates where key = tk;
    params := public.wa_render_params(t, p_rule.send_values, coalesce(p_values, '[]'), p_lead, p_student, public.wa_chapter_of(p_module), p_event);
    select * into w from public.wa_person(p_lead, p_student);
    insert into public.message_queue (rule_key, template_key, dedupe, phone, name, params, lead_id, student_id, status, due_at, next_try,
      media_url, tags, attributes, event_id, module, recipient_role, dedupe_group, group_key, intended_at)
    values (p_rule.key, tk, dd, rcp.phone, left(rcp.name, 80), coalesce(params, '[]'), coalesce(p_lead, w.lead_id), p_student, 'queued', due,
      case when due > now() then due end, public.wa_rule_media(p_rule, t, p_module),
      array_remove(array[nullif(w.school, ''), w.stage, 'lms'], null),
      coalesce(jsonb_strip_nulls(jsonb_build_object('student', nullif(w.student_name, ''), 'school', nullif(w.school, ''), 'grade', w.grade, 'stage', w.stage)), '{}'),
      p_event, p_module, rcp.role, case when gk is not null then p_rule.dedupe_group end, gk, due)
    on conflict do nothing;   -- includes the group index: a concurrent tick that won the race wins
    if found then n := n + 1; end if;
  end loop;
  return n;
end $$;

-- ── Dispatch: re-check, switch to the right progress report, re-fill values (prices, progress) at send time. ──
create or replace function public.wa_dispatch(p_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare q public.message_queue; cfg public.wa_settings; r public.automation_rules; t public.wa_templates; why text; sib public.automation_rules;
  ist timestamp := public.wa_ist_now(); day0 timestamptz := date_trunc('day', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata';
  s_from time; s_to time; used int; cap int; nxt timestamptz; cur smallint; v_params jsonb; v_media text; tk text;
begin
  select * into q from public.message_queue where id = p_id and status = 'sending';
  if not found then return null; end if;
  select * into cfg from public.wa_settings;
  select * into r from public.automation_rules where key = q.rule_key;
  select * into t from public.wa_templates where key = coalesce(q.template_key, r.template_key);
  if q.test_send and r.engine is distinct from 'v3' then return public.wa_dispatch_v2(p_id); end if;
  perform pg_advisory_xact_lock(hashtextextended(q.phone, 0));
  if q.expires_at is not null and q.expires_at < now() then
    update public.message_queue set status = 'skipped', error = left('Expired: was due ' || to_char(q.intended_at at time zone 'Asia/Kolkata', 'DD Mon HH24:MI') || ' IST', 300) where id = p_id;
    return null;
  end if;
  if r.engine = 'v3' then
    -- A queued module report never changes module: if the batch moved on, it is cancelled (next week's report covers it).
    if r.module_source = 'current' and q.module is not null then
      cur := public.wa_module_of(public.wa_current_module(q.student_id));
      if cur is distinct from q.module then why := 'Current module changed since queued (Module ' || q.module || ' → ' || coalesce('Module ' || cur, 'none') || ')'; end if;
    end if;
    if why is null then why := public.wa_rule_block(r, q.student_id, q.lead_id, q.module, q.phone, q.id); end if;
    -- Progress changed before sending: switch to the sibling report of the same group whose conditions hold now (same module, same row = no duplicate).
    if why = 'Conditions not met' and r.dedupe_group is not null then
      select * into sib from public.automation_rules s where s.dedupe_group = r.dedupe_group and s.key <> r.key and s.engine = 'v3'
        and s.mode <> 'off' and s.archived_at is null and s.template_key is not null
        and s.module_source is not distinct from r.module_source
        and public.wa_rule_block(s, q.student_id, q.lead_id, q.module, q.phone, q.id) is null
        order by s.priority desc, s.key limit 1;
      if sib.key is not null then
        tk := public.wa_template_for(sib.template_key, t.language);
        if tk is not null then
          update public.message_queue set rule_key = sib.key, template_key = tk, dedupe = left('v3:sw:' || q.id || ':' || sib.key, 120) where id = p_id;
          perform public.wa_decide(sib.key, q.id, q.event_id, q.student_id, q.lead_id, q.phone, 'queued', 'Switched from "' || r.title || '": progress changed before sending');
          r := sib; why := null;
          select * into t from public.wa_templates where key = tk;
        end if;
      end if;
    end if;
    if why is null and q.event_id is not null and exists (select 1 from public.wa_events e join public.schools s on s.id = e.school_id
        where e.id = q.event_id and e.kind = 'offer_expiry' and s.offer_ends_at is distinct from e.occurred_at) then why := 'Offer date changed'; end if;
    if why is null then
      -- Values filled now (price, progress, payment of this event), always for the stored module.
      v_params := coalesce(public.wa_render_params(t, r.send_values, '[]', q.lead_id, q.student_id, public.wa_chapter_of(q.module), q.event_id), '[]');
      v_media := public.wa_rule_media(r, t, q.module);
      why := public.wa_mapping_problem(t, v_params, v_media);
      if why is null then update public.message_queue set params = v_params, media_url = v_media where id = p_id; end if;
    end if;
    if why is not null then
      update public.message_queue set status = 'skipped', error = left('Cancelled: ' || why, 300) where id = p_id;
      return null;
    end if;
  end if;
  if q.test_send or cfg.test_mode or coalesce(r.test_only, false) then return public.wa_dispatch_v2(p_id); end if;
  if q.recipient_role = 'student' then
    select coalesce(s.school_from, cfg.school_from), coalesce(s.school_to, cfg.school_to) into s_from, s_to
      from public.profiles p left join public.schools s on s.id = p.school_id where p.id = q.student_id;
    s_from := coalesce(s_from, cfg.school_from); s_to := coalesce(s_to, cfg.school_to);
    if extract(isodow from ist)::smallint = any (cfg.school_days) and ist::time >= s_from and ist::time < s_to then
      perform public.wa_delay(p_id, (ist::date + s_to) at time zone 'Asia/Kolkata', 'School hours');
      return null;
    end if;
  end if;
  cap := case when t.category = 'utility' then cfg.utility_cap else cfg.marketing_cap end;
  select count(*) into used from public.message_queue m
    left join public.automation_rules ar on ar.key = m.rule_key
    left join public.wa_templates mt on mt.key = coalesce(m.template_key, ar.template_key)
  where m.phone = q.phone and m.id <> q.id and not m.test_send and m.status in ('sending', 'sent')
    and m.dispatch_at >= day0
    and coalesce(mt.category, 'marketing') = coalesce(t.category, 'marketing');
  if used >= cap then
    nxt := (((day0 at time zone 'Asia/Kolkata')::date + 1) + greatest(coalesce(r.at_time, '09:00'), '09:00'::time)) at time zone 'Asia/Kolkata';
    perform public.wa_delay(p_id, nxt, 'Daily ' || coalesce(t.category, 'marketing') || ' limit (' || cap || ')');
    return null;
  end if;
  return public.wa_dispatch_v2(p_id);
end $$;

-- ── Patched copies of live functions (only the marked lines differ) ──

create or replace function public.wa_v3_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cfg public.wa_settings; r public.automation_rules; st public.wa_rule_state; e public.wa_events; k public.wa_event_kinds;
  n int := 0; top bigint; who record; due timestamptz; occ text; today date := (now() at time zone 'Asia/Kolkata')::date;
  v_mode text; slot timestamptz; quiet timestamptz; d date; wt public.wa_event_waits; stu uuid; mm smallint;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('wa_v3_tick', 0)) then return 0; end if;
  select * into cfg from public.wa_settings for update;
  perform public.wa_payment_abandon_sweep();   -- cheap (indexed on open attempts), every minute
  if cfg.last_hourly is null or cfg.last_hourly < now() - interval '1 hour' then
    perform public.wa_sweep(cfg.last_sweep is distinct from today);
    update public.wa_settings set last_hourly = now(), last_sweep = today where true;
  end if;
  select coalesce(max(id), 0) into top from public.wa_events;
  for r in select * from public.automation_rules where engine = 'v3' and mode <> 'off' and archived_at is null and template_key is not null
           order by priority desc, key loop
    insert into public.wa_rule_state (rule_key, last_event) values (r.key,
      coalesce((select max(id) from public.wa_events where created_at < coalesce(r.enabled_at, now())
        - case when r.include_past then interval '3 days' else interval '0' end), 0))
    on conflict (rule_key) do nothing;
    select * into st from public.wa_rule_state where rule_key = r.key for update;
    v_mode := coalesce(r.timing ->> 'mode', case when r.event_kind is not null then 'after' end);
    if v_mode in ('after', 'before') then
      select * into k from public.wa_event_kinds where kind = r.event_kind;
      -- Events parked because no student was linked yet (e.g. a guest payment claimed later): retry, give up after 24 h.
      for wt in select * from public.wa_event_waits w where w.rule_key = r.key order by w.event_id loop
        select * into e from public.wa_events where id = wt.event_id;
        stu := coalesce(e.student_id, case when e.kind = 'payment_success' then
          (select pu.claimed_by from public.purchases pu where pu.id::text = e.ref) end);
        if e.id is not null and (stu is not null or e.lead_id is not null) then
          delete from public.wa_event_waits w where w.rule_key = r.key and w.event_id = wt.event_id;
          due := greatest(wt.due_at, now());
          n := n + public.wa_v3_enqueue(r, e.id, stu, e.lead_id, e.module, due, null, e.phone);
        elsif e.id is null or wt.until_at < now() then
          delete from public.wa_event_waits w where w.rule_key = r.key and w.event_id = wt.event_id;
          if e.id is not null then perform public.wa_decide(r.key, null, e.id, null, null, e.phone, 'skipped',
            'No student linked within 24 hours of the event'); end if;
        end if;
      end loop;
      for e in select * from public.wa_events where kind = r.event_kind and id > st.last_event and id <= top order by id loop
        if k.param = 'pct' and coalesce(e.value, 0) <> coalesce((r.event_params ->> 'pct')::numeric, 0) then continue; end if;
        if k.param = 'min' and coalesce(e.value, -1) < coalesce((r.event_params ->> 'value')::numeric, 0) then continue; end if;
        if k.param = 'max' and coalesce(e.value, 1e9) > coalesce((r.event_params ->> 'value')::numeric, 1e9) then continue; end if;
        if r.event_params ->> 'module' ~ '^[0-5]$' and e.module is distinct from (r.event_params ->> 'module')::smallint then continue; end if;
        due := e.occurred_at + case when v_mode = 'before' then -1 else 1 end * make_interval(mins => coalesce((r.timing ->> 'minutes')::int, 0));
        if due < now() - interval '3 days' then continue; end if;   -- never send something days late
        -- "Include people already past this point": an event from before the rule was on is sent now, not queued already late.
        if r.include_past and e.occurred_at < coalesce(r.enabled_at, now()) and due < now() then due := now(); end if;
        -- Too late to be useful: log it instead of queueing a message that expires at once.
        if v_mode = 'after' and due + make_interval(hours => coalesce(r.expiry_hours, 24)) < now() then
          perform public.wa_decide(r.key, null, e.id, e.student_id, e.lead_id, e.phone, 'skipped',
            'Too late: was due ' || to_char(due at time zone 'Asia/Kolkata', 'DD Mon HH24:MI') || ' IST, past its ' || coalesce(r.expiry_hours, 24) || ' h expiry');
          continue;
        end if;
        if v_mode = 'before' and due < now() - interval '1 hour' then continue; end if;   -- a reminder after its moment is useless
        if k.scope = 'person' then
          stu := coalesce(e.student_id, case when e.kind = 'payment_success' then
            (select pu.claimed_by from public.purchases pu where pu.id::text = e.ref) end);
          if stu is null and e.lead_id is null then
            -- Nobody linked yet: park it (the cursor moves on, the event is not lost).
            insert into public.wa_event_waits (rule_key, event_id, due_at, until_at)
              values (r.key, e.id, due, greatest(e.occurred_at, now()) + interval '24 hours') on conflict do nothing;
            continue;
          end if;
          n := n + public.wa_v3_enqueue(r, e.id, stu, e.lead_id, e.module, due, null, e.phone);
        else
          for who in select * from public.wa_universe() u
                     where (e.school_id is null and k.scope = 'everyone') or u.school_id = e.school_id loop
            n := n + public.wa_v3_enqueue(r, e.id, who.student_id, who.lead_id, e.module, due, null);
          end loop;
        end if;
      end loop;
      update public.wa_rule_state set last_event = greatest(st.last_event, top), last_run = now() where rule_key = r.key;
    elsif v_mode = 'once' then
      slot := (r.timing ->> 'at')::timestamptz;
      if slot is null or slot > now() or st.last_occ is not distinct from 'once' or slot < now() - interval '1 day' then continue; end if;
      for who in select * from public.wa_universe() loop
        n := n + public.wa_v3_enqueue(r, null, who.student_id, who.lead_id, null, slot, 'once');
      end loop;
      update public.wa_rule_state set last_occ = 'once', last_run = now() where rule_key = r.key;
    elsif v_mode in ('daily', 'weekly', 'monthly', 'check') then
      -- The set time is the earliest start: today's occurrence if its time has come, else yesterday's if that day
      -- was missed completely (engine down). Never more than one day back, never from before the rule was on.
      occ := null;
      for d in select x::date from unnest(array[today, today - 1]) x loop
        if (v_mode = 'weekly' and not extract(isodow from d)::smallint = any (coalesce(r.days, array[1]::smallint[])))
           or (v_mode = 'monthly' and extract(day from d) <> coalesce((r.timing ->> 'day')::int, 1)) then continue; end if;
        slot := (d + coalesce(r.at_time, '09:00')) at time zone 'Asia/Kolkata';
        if slot > now() then continue; end if;
        if d < today and slot < coalesce(r.enabled_at, '-infinity') then exit; end if;
        occ := to_char(d, 'YYYYMMDD');
        exit;
      end loop;
      if occ is null or (st.last_occ ~ '^[0-9]{8}$' and st.last_occ >= occ) then continue; end if;
      for who in select * from public.wa_universe() loop
        -- Dynamic module rules: the student's own current module (batch schedule), resolved now and stored with the message.
        mm := case when r.module_source = 'current' then public.wa_module_of(public.wa_current_module(who.student_id)) end;
        if r.module_source = 'current' and mm is null then continue; end if;
        -- due = the slot itself (not now()), else wa_next_slot pushes it to the next day's slot.
        n := n + public.wa_v3_enqueue(r, null, who.student_id, who.lead_id, mm, slot, occ);
      end loop;
      update public.wa_rule_state set last_occ = occ, last_run = now() where rule_key = r.key;
    elsif v_mode = 'inactivity' then
      if st.last_run > now() - interval '1 hour' then continue; end if;
      for who in select * from public.wa_universe() u where u.student_id is not null loop
        quiet := case r.timing ->> 'what'
          when 'login' then public.wa_login_at(who.student_id, false)
          when 'video' then (select max(lp.updated_at) from public.lesson_progress lp where lp.student_id = who.student_id)
          else greatest((select max(lp.updated_at) from public.lesson_progress lp where lp.student_id = who.student_id),
                        (select max(a.created_at) from public.quiz_attempts a where a.student_id = who.student_id),
                        (select max(b.submitted_at) from public.assignment_submissions b where b.student_id = who.student_id)) end;
        quiet := coalesce(quiet, (select p.created_at from public.profiles p where p.id = who.student_id));
        if quiet <= now() - make_interval(mins => coalesce((r.timing ->> 'minutes')::int, 10080)) then
          n := n + public.wa_v3_enqueue(r, null, who.student_id, who.lead_id, null, now(), 'q' || extract(epoch from quiet)::bigint);
        end if;
      end loop;
      update public.wa_rule_state set last_run = now() where rule_key = r.key;
    end if;
  end loop;
  return n;
end $function$;

create or replace function public.wa_dispatch_v1(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 if coalesce(q.expires_at,coalesce(q.due_at,q.created_at)+make_interval(hours=>coalesce(r.expiry_hours,24))) < now() then reason:='Expired: was due '||to_char(coalesce(q.intended_at,q.due_at,q.created_at) at time zone 'Asia/Kolkata','DD Mon HH24:MI')||' IST';
 elsif q.rule_key is not null and not r.enabled then reason:='Cancelled';
 elsif public.automation_dnc(q.phone) or exists(select from public.profiles p where p.id=q.student_id and (p.is_test or p.duplicate_of is not null or public.automation_dnc(public.automation_phone(p.guardian_phone)))) then reason:='Do not contact';
 elsif q.rule_key is not null and exists(select from public.message_queue other join public.automation_rules high on high.key=other.rule_key
 where other.phone=q.phone and other.id<>q.id and high.enabled and high.priority>r.priority and other.status in ('queued','sending','sent')
 and abs(extract(epoch from other.created_at-q.created_at))<3600 and other.test_send=q.test_send) then reason:='Higher priority message';
 elsif r.custom and not exists(select from public.custom_targets(r) x where x.student_id is not distinct from q.student_id and x.lead_id is not distinct from q.lead_id and public.automation_phone(x.phone)=q.phone) then reason:='Audience changed';
 elsif t.key is not null and (not t.active or cardinality(t.params)<>jsonb_array_length(q.params) or exists(select from jsonb_array_elements_text(q.params) v where trim(v)='' or v ~ '^(event:|input:|\{.+\}$)') or (t.header_type<>'none' and q.media_url is null)) then reason:=coalesce(public.wa_mapping_problem(t,q.params,q.media_url),'Check template mapping');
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
end; $function$;

create or replace function public.automation_claim(p_limit integer DEFAULT 50)
 RETURNS TABLE(id uuid, rule_key text, campaign text, phone text, name text, params jsonb, media_url text, tags text[], attributes jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  update public.message_queue q set status = 'skipped', error = 'Expired'
  where q.status in ('queued', 'sending') and coalesce(q.expires_at, coalesce(q.due_at,q.created_at) + make_interval(hours=>coalesce((select expiry_hours from public.automation_rules where key=q.rule_key),24))) < now();
  update public.message_queue q set status = 'skipped', error = 'Do not contact'
  where q.status in ('queued','sending') and public.automation_dnc(q.phone);
  update public.message_queue q set status = 'skipped', error = 'Outcome unknown: check AiSensy before resending'
  where q.status = 'sending' and q.claimed_at < now() - interval '10 minutes' and q.dispatch_at >= q.claimed_at;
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
$function$;

create or replace function public.wa_field_value(p_field text, p_student uuid, p_lead uuid, p_module smallint DEFAULT NULL::smallint, p_arg jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p public.profiles; l public.leads; ch uuid; st record; v jsonb;
begin
  if p_student is not null then select * into p from public.profiles where id = p_student; end if;
  if p_lead is not null then select * into l from public.leads where id = p_lead;
  elsif p_student is not null then select * into l from public.leads where student_id = p_student order by created_at limit 1; end if;
  if p_module is not null then ch := public.wa_chapter_of(p_module); end if;
  v := case p_field
    when 'school' then to_jsonb(coalesce(p.school_id::text, (select s.id::text from public.schools s where s.name = l.school_name limit 1)))
    when 'batch' then to_jsonb((select public.batch_number_for('ai-for-students', ca.granted_at) from public.course_access ca where ca.student_id = p.id and ca.course_id = 'ai-for-students'))
    when 'grade' then to_jsonb(coalesce(p.grade, l.grade))
    when 'section' then to_jsonb(nullif(coalesce(p.section, l.section), ''))
    when 'source' then to_jsonb(nullif(coalesce(l.source, p.signup_source), ''))
    when 'lead_stage' then to_jsonb(nullif(l.status, ''))
    when 'days_since_registered' then to_jsonb(public.wa_since(coalesce(p.created_at, l.created_at), 'days'))
    when 'days_since_first_login' then to_jsonb(public.wa_since(public.wa_login_at(p.id, true), 'days'))
    when 'days_since_last_login' then to_jsonb(public.wa_since(public.wa_login_at(p.id, false), 'days'))
    when 'days_since_learning' then to_jsonb(public.wa_since(greatest(
        (select max(lp.updated_at) from public.lesson_progress lp where lp.student_id = p.id),
        (select max(a.created_at) from public.quiz_attempts a where a.student_id = p.id),
        (select max(s.submitted_at) from public.assignment_submissions s where s.student_id = p.id)), 'days'))
    when 'hours_since_video' then to_jsonb(public.wa_since((select max(lp.updated_at) from public.lesson_progress lp where lp.student_id = p.id), 'hours'))
    when 'paid' then to_jsonb(public.wa_paid(p.id, l.id))
    when 'enrolled' then to_jsonb(p.id is not null and exists (select 1 from public.course_access ca where ca.student_id = p.id))
    when 'current_module' then to_jsonb(public.wa_module_of(public.wa_current_module(p.id)))
    when 'module_unlocked' then case when ch is null or p.id is null then null else to_jsonb(public.chapter_release_for(ch, p.id) <= now()) end
    when 'video_pct' then case when ch is null or p.id is null then null else to_jsonb(public.wa_module_pct_exact(p.id, ch)) end   -- exact; null = module has no video
    when 'quiz_status' then case when ch is null or p.id is null then null else to_jsonb(case
        when not exists (select 1 from public.quizzes q where q.chapter_id = ch and q.published) then 'none'
        when exists (select 1 from public.quiz_attempts a join public.quizzes q on q.id = a.quiz_id where q.chapter_id = ch and a.student_id = p.id and a.passed) then 'passed'
        when exists (select 1 from public.quiz_attempts a join public.quizzes q on q.id = a.quiz_id where q.chapter_id = ch and a.student_id = p.id) then 'tried'
        else 'not_started' end) end
    when 'quiz_score' then to_jsonb((select max(round(100.0 * a.score / nullif(a.total, 0))) from public.quiz_attempts a join public.quizzes q on q.id = a.quiz_id
        where q.chapter_id = ch and a.student_id = p.id))
    when 'assignment_status' then case when ch is null or p.id is null then null else to_jsonb(case
        when not exists (select 1 from public.assignments x where x.chapter_id = ch and x.published) then 'none'
        when exists (select 1 from public.assignment_submissions b join public.assignments x on x.id = b.assignment_id where x.chapter_id = ch and b.student_id = p.id and b.status = 'graded') then 'graded'
        when exists (select 1 from public.assignment_submissions b join public.assignments x on x.id = b.assignment_id where x.chapter_id = ch and b.student_id = p.id) then 'submitted'
        else 'pending' end) end
    when 'modules_completed' then case when p.id is null then null else to_jsonb((select count(*) from public.chapters c, lateral public.journey_module_state(p.id, c.id) s
        where c.course_id = 'ai-for-students' and c.position between 0 and 5 and s.pct >= 90 and s.quiz_ok and s.asg_ok)) end
    when 'ai_points' then case when p.id is null then null else to_jsonb((public.student_xp(p.id) ->> 'total')::int) end
    when 'school_rank' then to_jsonb(nullif(public.wa_student_field('school_rank', p.id, null), '')::int)
    when 'streak_weeks' then case when p.id is null then null else to_jsonb(public.wa_streak_weeks(p.id)) end
    when 'course_completed' then case when p.id is null then null else to_jsonb(exists (select 1 from public.wa_events e where e.kind = 'course_completed' and e.student_id = p.id)) end
    when 'has_certificate' then case when p.id is null then null else to_jsonb(exists (select 1 from public.certificates c where c.student_id = p.id)) end
    when 'has_student_phone' then to_jsonb(public.wa_student_phone(p.id) is not null)
    when 'has_parent_phone' then to_jsonb(public.automation_phone(coalesce(l.phone, p.guardian_phone)) is not null)
    when 'opted_out' then to_jsonb(coalesce(l.do_not_contact, false) or public.automation_dnc(public.automation_phone(coalesce(l.phone, p.guardian_phone)))
        or public.automation_dnc(public.wa_student_phone(p.id)))
    when 'price' then to_jsonb(public.wa_price_for(p.id, l.id))
    when 'school_price' then to_jsonb((select s.price_inr from public.schools s where s.id = p.school_id))
    when 'hours_to_offer_end' then to_jsonb((select floor(extract(epoch from s.offer_ends_at - now()) / 3600) from public.schools s where s.id = p.school_id and s.offer_ends_at > now()))
    when 'templates_sent' then (select coalesce(jsonb_agg(distinct q.template_key), '[]') from public.message_queue q
        where q.status = 'sent' and not q.test_send and q.template_key is not null
          and ((p.id is not null and q.student_id = p.id) or (l.id is not null and q.lead_id = l.id))
          and (p_arg ->> 'days' is null or q.sent_at > now() - make_interval(days => (p_arg ->> 'days')::int)))
  end;
  return case when v = 'null'::jsonb then null else v end;
end $function$;

create or replace function public.wa_filler_catalog()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  return jsonb_build_array(
    jsonb_build_object('key', '{student_name}',         'label', 'Student full name',              'example', 'Asha Rao'),
    jsonb_build_object('key', '{student_first}',        'label', 'Student first name',             'example', 'Asha'),
    jsonb_build_object('key', '{parent_name}',          'label', 'Parent name',                    'example', 'Ravi'),
    jsonb_build_object('key', '{school}',               'label', 'School',                         'example', 'SVVN School'),
    jsonb_build_object('key', '{grade}',                'label', 'Class',                          'example', '8'),
    jsonb_build_object('key', 'field:school_batch_name','label', 'Batch (school + class)',          'example', 'SVVN School – Class 8'),
    jsonb_build_object('key', 'field:batch_start',      'label', 'Batch start date',               'example', 'Sun 06 Dec'),
    jsonb_build_object('key', 'field:module_label',     'label', 'Current module (number + name)', 'example', 'Module 2: Prompting'),
    jsonb_build_object('key', 'field:module_title',     'label', 'Current module name',            'example', 'Prompting'),
    jsonb_build_object('key', 'field:next_title',       'label', 'Next module name',               'example', 'AI Art'),
    jsonb_build_object('key', 'field:next_date',        'label', 'Next module date',               'example', 'Sun 13 Dec'),
    jsonb_build_object('key', 'field:watched',          'label', 'Video watched (number only, add % in the text)', 'example', '64', 'module', true),
    jsonb_build_object('key', 'field:pdf', 'label', 'PDF status', 'example', 'Opened', 'module', true),
    jsonb_build_object('key', 'field:assignment', 'label', 'Assignment status', 'example', 'Submitted', 'module', true),
    jsonb_build_object('key', 'field:overall_watched',  'label', 'Watch % (whole course so far)',  'example', '72%'),
    jsonb_build_object('key', 'field:modules_done',     'label', 'Modules completed',              'example', '2 of 6'),
    jsonb_build_object('key', 'field:m0',               'label', 'Module 0 status line',           'example', 'Module 0 watched. Take the quiz.'),
    jsonb_build_object('key', 'field:quiz_status',      'label', 'Quiz status', 'example', 'Passed', 'module', true),
    jsonb_build_object('key', 'field:quizzes',          'label', 'Quizzes passed',                 'example', '3'),
    jsonb_build_object('key', 'field:pending',          'label', 'What is pending',                'example', 'Module 2 quiz and assignment'),
    jsonb_build_object('key', 'field:assignments',      'label', 'Assignments submitted',          'example', '2'),
    jsonb_build_object('key', 'field:points',           'label', 'AI points',                      'example', '340'),
    jsonb_build_object('key', 'field:school_rank',      'label', 'Rank in school',                 'example', '3'),
    jsonb_build_object('key', 'field:overall_rank',     'label', 'Rank overall',                   'example', '12'),
    jsonb_build_object('key', 'field:days',             'label', 'Days since joining',             'example', '9'),
    jsonb_build_object('key', 'field:login',            'label', 'Login (email or phone)',         'example', 'asha@gmail.com'),
    jsonb_build_object('key', 'field:amount', 'label', 'Latest payment amount (₹, any payment)', 'example', '499'),
    jsonb_build_object('key', 'field:receipt', 'label', 'Latest payment ID (any payment)', 'example', 'pay_Nx8Kq2LmR1'),
    jsonb_build_object('key', 'field:module_number',    'label', 'Module number (this message''s module)', 'example', '2', 'module', true),
    jsonb_build_object('key', 'field:module_video',     'label', 'Video watched, matches the report (number only, add % in the text)', 'example', '89', 'module', true),
    jsonb_build_object('key', 'field:watched_pct',      'label', 'Video watched with % sign (do not add % in the text)', 'example', '64%', 'module', true),
    jsonb_build_object('key', 'field:quiz_result',      'label', 'Quiz result (score or Not attempted)', 'example', '8/10 (passed)', 'module', true),
    jsonb_build_object('key', 'field:assignment_result','label', 'Assignment result (Not submitted / Pending review / Evaluated)', 'example', 'Pending review', 'module', true),
    jsonb_build_object('key', 'field:pay_amount',       'label', 'Amount paid in THIS payment (₹, payment rules only)', 'example', '299', 'event', 'payment_success'),
    jsonb_build_object('key', 'field:pay_ref',          'label', 'Payment ID of THIS payment (payment rules only)', 'example', 'pay_Nx8Kq2LmR1', 'event', 'payment_success'),
    jsonb_build_object('key', 'field:price',            'label', 'Course price now (number, same as checkout)', 'example', '499'),
    jsonb_build_object('key', 'field:link',             'label', 'Course link',                    'example', 'https://learn.beyondtatva.in/course')
  );
end $function$;

create or replace function public.wa_v3_catalog()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  return jsonb_build_object(
    'events', (select coalesce(jsonb_agg(jsonb_build_object('kind', k.kind, 'label', k.label, 'scope', k.scope, 'has_module', k.has_module,
                 'param', k.param, 'available', k.available) order by k.position), '[]') from public.wa_event_kinds k),
    'fields', (select coalesce(jsonb_agg(jsonb_build_object('key', f.key, 'label', f.label, 'type', f.type, 'options', f.options,
                 'needs_module', f.needs_module) order by f.position), '[]') from public.wa_fields f),
    'templates', (select coalesce(jsonb_agg(jsonb_build_object('key', t.key, 'title', t.title, 'language', t.language, 'category', t.category,
                 'group_key', t.group_key, 'parent_english_ok', t.parent_english_ok, 'active', t.active, 'params', to_jsonb(t.params),
                 'header_type', t.header_type, 'warnings', public.wa_template_warnings(t)) order by t.title), '[]') from public.wa_templates t),
    'segments', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'recipient', s.recipient) order by s.name), '[]')
                 from public.wa_segments s),
    'schools', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'price_inr', s.price_inr, 'offer_ends_at', s.offer_ends_at,
                 'school_from', s.school_from, 'school_to', s.school_to) order by s.name), '[]') from public.schools s),
    'settings', (select jsonb_build_object('test_mode', c.test_mode, 'has_test_phone', c.test_phone is not null, 'new_rule_cap', c.new_rule_cap, 'marketing_cap', c.marketing_cap,
                 'utility_cap', c.utility_cap, 'weekly_cap', c.weekly_cap, 'school_from', c.school_from, 'school_to', c.school_to,
                 'school_days', to_jsonb(c.school_days)) from public.wa_settings c limit 1),
    'timings', '["after","before","once","daily","weekly","monthly","check","inactivity"]'::jsonb,
    'frequencies', '["once_per_person","once_per_event","once_per_module","recurring"]'::jsonb,
    'purposes', '["conversion","learning","service"]'::jsonb,
    'module_sources', '["event","current"]'::jsonb,
    'dedupe_groups', (select coalesce(jsonb_agg(distinct g.dedupe_group), '[]') from public.automation_rules g where g.dedupe_group is not null),
    'operators', '{"number":["eq","neq","gt","gte","lt","lte","between","empty","not_empty"],"list":["contains","not_contains","empty","not_empty"],"bool":["eq","neq","empty","not_empty"],"text":["eq","neq","contains","not_contains","empty","not_empty"],"enum":["eq","neq","contains","not_contains","empty","not_empty"]}'::jsonb);
end $function$;

create or replace function public.wa_v3_check(p_key text)
 RETURNS TABLE(student_id uuid, lead_id uuid, name text, phone text, role text, lang text, template_key text, reason text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.automation_rules; who record; rcp record; why text; tk text; m smallint;
begin
  select * into r from public.automation_rules where key = p_key and engine = 'v3';
  if r.key is null then raise exception 'Unknown rule'; end if;
  r.mode := 'on'; r.archived_at := null;          -- preview as if it were on
  m := case when r.event_params ->> 'module' ~ '^[0-5]$' then (r.event_params ->> 'module')::smallint end;
  for who in select * from public.wa_universe() loop
    if r.module_source = 'current' then m := public.wa_module_of(public.wa_current_module(who.student_id)); end if;
    for rcp in select * from public.wa_recipients(r, who.student_id, who.lead_id) loop
      why := public.wa_rule_block(r, who.student_id, who.lead_id, m, rcp.phone);
      tk := public.wa_template_for(r.template_key, rcp.lang);
      if why is null and r.template_key is null then why := 'No template chosen'; end if;
      if why is null and tk is null then why := 'No ' || case rcp.lang when 'kn' then 'Kannada' else 'English' end || ' version of this template'; end if;
      return query select who.student_id, who.lead_id, rcp.name, rcp.phone, rcp.role, rcp.lang, tk, why;
    end loop;
    if not found then
      return query select who.student_id, who.lead_id, null::text, null::text, null::text, null::text, null::text, 'No WhatsApp number'::text;
    end if;
  end loop;
end $function$;

create or replace function public.wa_v3_preview(p_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare res jsonb; r public.automation_rules; who record; t public.wa_templates; params jsonb; txt text;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  select * into r from public.automation_rules where key = p_key and engine = 'v3';
  if r.key is null then raise exception 'Unknown rule'; end if;
  select * into who from public.wa_v3_check(p_key) where reason is null order by name limit 1;
  if who.template_key is not null then
    select * into t from public.wa_templates where key = who.template_key;
    params := coalesce(public.wa_render_params(t, r.send_values, '[]', who.lead_id, who.student_id,
      public.wa_chapter_of(case when r.module_source = 'current' then public.wa_module_of(public.wa_current_module(who.student_id))
        when r.event_params ->> 'module' ~ '^[0-5]$' then (r.event_params ->> 'module')::smallint end)), '[]');
    txt := t.body;
    for i in reverse jsonb_array_length(params)..1 loop
      txt := replace(txt, '{{' || i || '}}', coalesce(nullif(params ->> (i - 1), ''), '[missing]'));
    end loop;
  end if;
  with wa_v3_preview_x as (select * from public.wa_v3_check(p_key))
  select jsonb_build_object(
    'count', (select count(*) from wa_v3_preview_x where reason is null),
    'people', (select count(distinct coalesce(student_id, lead_id)) from wa_v3_preview_x where reason is null),
    'by_role', (select coalesce(jsonb_object_agg(role, n), '{}') from (select role, count(*) n from wa_v3_preview_x where reason is null group by role) a),
    'sample', (select coalesce(jsonb_agg(nm), '[]') from (select split_part(name, ' ', 1) nm from wa_v3_preview_x where reason is null order by name limit 5) s),
    'excluded', (select coalesce(jsonb_agg(jsonb_build_object('reason', reason, 'count', n) order by n desc), '[]')
                 from (select reason, count(*) n from wa_v3_preview_x where reason is not null group by reason) e),
    'message', case when who.template_key is null then null else jsonb_build_object(
      'name', split_part(who.name, ' ', 1), 'role', who.role, 'lang', who.lang, 'template_key', who.template_key,
      'text', txt, 'params', params, 'ready', not exists (select from jsonb_array_elements_text(params) v where trim(v) = '')) end)
  into res;
  return res;
end $function$;

create or replace function public.wa_v3_test_send(p_key text, p_student uuid DEFAULT NULL::uuid, p_lead uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.automation_rules; cfg public.wa_settings; who record; t public.wa_templates; params jsonb; queued uuid;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  select * into cfg from public.wa_settings limit 1;
  if cfg.test_phone is null then raise exception 'Save your test number in Sending settings first'; end if;
  select * into r from public.automation_rules where key = p_key and engine = 'v3';
  if r.key is null then raise exception 'Unknown rule'; end if;
  if p_student is null and p_lead is null then
    select * into who from public.wa_v3_check(p_key) where reason is null order by name limit 1;
    if who.template_key is null then raise exception 'Nobody matches this rule yet, so there is nothing to fill in'; end if;
  else
    select * into who from public.wa_v3_check(p_key) where (p_student is not null and student_id = p_student)
      or (p_student is null and lead_id = p_lead) order by reason nulls first limit 1;
    if who.template_key is null then raise exception 'This person has no message from this rule: %', coalesce(who.reason, 'not found'); end if;
  end if;
  select * into t from public.wa_templates where key = who.template_key;
  params := public.wa_render_params(t, r.send_values, '[]', who.lead_id, who.student_id,
    public.wa_chapter_of(case when r.module_source = 'current' then public.wa_module_of(public.wa_current_module(who.student_id))
      when r.event_params ->> 'module' ~ '^[0-5]$' then (r.event_params ->> 'module')::smallint end));
  insert into public.message_queue (template_key, dedupe, phone, name, params, media_url, test_send, sent_by)
  values (t.key, gen_random_uuid()::text, cfg.test_phone, 'Test: ' || left(coalesce(split_part(who.name, ' ', 1), ''), 60),
    coalesce(params, '[]'), public.wa_rule_media(r, t, case when r.module_source = 'current' then public.wa_module_of(public.wa_current_module(who.student_id)) end), true, (select auth.uid()))
  returning id into queued;
  return queued;
end $function$;

create or replace function public.admin_wa_v3_save(p jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_key text := nullif(trim(p ->> 'key'), ''); r public.automation_rules;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then raise exception 'Send the rule as an object'; end if;
  if char_length(trim(coalesce(p ->> 'title', ''))) not between 1 and 80 then raise exception 'Give the rule a name (up to 80 letters)'; end if;
  if p ? 'template_key' and nullif(p ->> 'template_key', '') is not null
     and not exists (select 1 from public.wa_templates t where t.key = p ->> 'template_key') then raise exception 'Unknown template'; end if;
  if nullif(p ->> 'segment_id', '') is not null and not exists (select 1 from public.wa_segments s where s.id = (p ->> 'segment_id')::uuid) then
    raise exception 'Unknown audience'; end if;
  if nullif(p ->> 'dedupe_group', '') is not null and (p ->> 'dedupe_group') !~ '^[a-z0-9_]{1,40}$' then
    raise exception 'Group name: lowercase letters, numbers and _ only (up to 40)'; end if;
  if nullif(p ->> 'module_source', '') is not null and p ->> 'module_source' not in ('event', 'current') then
    raise exception 'Module must be event or current'; end if;
  if p ->> 'module_source' = 'current' and coalesce(p -> 'timing' ->> 'mode', '') not in ('daily', 'weekly', 'monthly', 'check') then
    raise exception 'Current-module rules must run on a schedule (daily, weekly or monthly)'; end if;
  if v_key is null then
    v_key := 'v3_' || substr(md5(gen_random_uuid()::text), 1, 10);
    insert into public.automation_rules (key, title, engine, event_kind, timing, mode)
      values (v_key, trim(p ->> 'title'), 'v3', nullif(p ->> 'event_kind', ''), coalesce(p -> 'timing', '{}'), 'off');
  else
    select * into r from public.automation_rules where key = v_key for update;
    if r.key is null or r.engine <> 'v3' then raise exception 'Unknown rule'; end if;
    if r.archived_at is not null then raise exception 'Restore the rule before editing it'; end if;
  end if;
  update public.automation_rules set
    title = trim(p ->> 'title'),
    description = left(coalesce(p ->> 'description', description), 500),
    event_kind = case when p ? 'event_kind' then nullif(p ->> 'event_kind', '') else event_kind end,
    event_params = coalesce(p -> 'event_params', event_params),
    timing = coalesce(p -> 'timing', timing),
    cond_tree = coalesce(p -> 'cond_tree', cond_tree),
    stop_tree = coalesce(p -> 'stop_tree', stop_tree),
    segment_id = case when p ? 'segment_id' then nullif(p ->> 'segment_id', '')::uuid else segment_id end,
    recipient = coalesce(nullif(p ->> 'recipient', ''), recipient),
    template_key = case when p ? 'template_key' then nullif(p ->> 'template_key', '') else template_key end,
    max_sends = case when p ? 'max_sends' then nullif(p ->> 'max_sends', '')::smallint else max_sends end,
    min_gap_minutes = coalesce((p ->> 'min_gap_minutes')::int, min_gap_minutes),
    at_time = case when p ? 'at_time' then nullif(p ->> 'at_time', '')::time else at_time end,
    days = case when p ? 'days' then (select array_agg(x::smallint) from jsonb_array_elements_text(p -> 'days') x) else days end,
    priority = coalesce((p ->> 'priority')::smallint, priority),
    purpose = coalesce(nullif(p ->> 'purpose', ''), purpose),
    expiry_hours = coalesce((p ->> 'expiry_hours')::int, expiry_hours),
    include_past = coalesce((p ->> 'include_past')::boolean, include_past),
    send_values = coalesce(p -> 'send_values', send_values),
    media_url = case when p ? 'media_url' then nullif(p ->> 'media_url', '') else media_url end,
    dedupe_group = case when p ? 'dedupe_group' then nullif(p ->> 'dedupe_group', '') else dedupe_group end,
    module_source = case when p ? 'module_source' then nullif(p ->> 'module_source', '') else module_source end,
    frequency = case when p ->> 'module_source' = 'current' then 'once_per_module' else coalesce(nullif(p ->> 'frequency', ''), frequency) end
  where key = v_key;
  return v_key;
end $function$;

-- Conditions: allow >= / <= and "current module" (patched copy of wa_tree_error).
create or replace function public.wa_tree_error(p_tree jsonb, p_depth integer DEFAULT 1)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare item jsonb; f public.wa_fields; err text; ops text[];
begin
  if p_tree is null or p_tree = '{}'::jsonb then return null; end if;
  if jsonb_typeof(p_tree) <> 'object' then return 'Each condition must be an object'; end if;
  if p_depth > 4 then return 'Conditions can be nested 3 levels deep at most'; end if;
  if p_tree ? 'all' or p_tree ? 'any' then
    if jsonb_typeof(coalesce(p_tree -> 'all', p_tree -> 'any')) <> 'array' or jsonb_array_length(coalesce(p_tree -> 'all', p_tree -> 'any')) = 0 then
      return 'A group needs at least one condition'; end if;
    for item in select * from jsonb_array_elements(coalesce(p_tree -> 'all', p_tree -> 'any')) loop
      err := public.wa_tree_error(item, p_depth + 1);
      if err is not null then return err; end if;
    end loop;
    return null;
  end if;
  select * into f from public.wa_fields where key = p_tree ->> 'field';
  if f.key is null then return 'Unknown field: ' || coalesce(p_tree ->> 'field', '(none)'); end if;
  ops := case f.type when 'number' then array['eq','neq','gt','gte','lt','lte','between','empty','not_empty']
                     when 'list' then array['contains','not_contains','empty','not_empty']
                     when 'bool' then array['eq','neq','empty','not_empty']
                     else array['eq','neq','contains','not_contains','empty','not_empty'] end;
  if not (p_tree ->> 'op') = any (ops) then return f.label || ': operator not allowed'; end if;
  if p_tree ->> 'op' not in ('empty', 'not_empty') and not p_tree ? 'value' then return f.label || ': enter a value'; end if;
  if p_tree ->> 'op' = 'between' and (jsonb_typeof(p_tree -> 'value') <> 'array' or jsonb_array_length(p_tree -> 'value') <> 2) then
    return f.label || ': between needs two numbers'; end if;
  if f.needs_module and coalesce(p_tree ->> 'module', '') !~ '^([0-5]|event|current)$' then return f.label || ': choose a module'; end if;
  return null;
end $function$;

-- ── Template checks ──
create or replace function public.wa_template_warnings(t public.wa_templates)
returns jsonb language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(w), '[]') from (
    select 'Price or amount typed in the text: use the "Course price now" or "Amount paid in THIS payment" filler' w
      where t.body ~* '(₹|rs\.?|inr)[[:space:]]*[0-9]{2,}'
    union all select 'Uses "Latest payment" fillers: payment confirmations should use "Amount paid in THIS payment" and "Payment ID of THIS payment"'
      where t.params && array['field:amount', 'field:receipt']
    union all select '% sign twice: {{' || i || '}} already includes %' from unnest(t.params) with ordinality u(p, i)
      where p = 'field:watched_pct' and strpos(t.body, '{{' || i || '}}%') > 0
    union all select 'Add a % sign after {{' || i || '}} in the approved text, or use "Video watched with % sign"' from unnest(t.params) with ordinality u(p, i)
      where p = 'field:watched' and t.body <> '' and strpos(t.body, '{{' || i || '}}%') = 0
    union all select '{{' || i || '}} is a fixed number (' || p || '): use the price or payment filler so the amount is real' from unnest(t.params) with ordinality u(p, i)
      where p ~ '^[[:space:]]*(₹|rs\.?)?[[:space:]]*[0-9]{2,}[[:space:]]*$'
    union all select 'Blank {{' || i || '}} is not mapped' from unnest(t.params) with ordinality u(p, i) where trim(p) = ''
    union all select 'Needs a ' || t.header_type || ' file for the header' where t.header_type <> 'none' and t.media_url is null
  ) x
$$;
revoke execute on function public.wa_template_warnings(public.wa_templates) from public, anon;

create or replace function public.wa_validate_template()
returns trigger language plpgsql set search_path = '' as $$
declare slots int[]; expected int[];
begin
 -- Campaign names: no leading/trailing whitespace (a pasted tab made AiSensy reject the campaign), no hidden characters.
 new.campaign := regexp_replace(coalesce(new.campaign, ''), '^[[:space:]]+|[[:space:]]+$', '', 'g');
 if new.campaign ~ '[[:cntrl:]]' then raise exception 'Campaign name has hidden characters: retype it'; end if;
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
drop trigger if exists validate_wa_template on public.wa_templates;
create trigger validate_wa_template before insert or update of body, params, variable_options, campaign on public.wa_templates
  for each row execute function public.wa_validate_template();

-- Normalise names already saved with stray whitespace (fixes sends; no other data changes).
update public.wa_templates set campaign = regexp_replace(campaign, '^[[:space:]]+|[[:space:]]+$', '', 'g')
  where campaign ~ '^[[:space:]]|[[:space:]]$';
update public.automation_rules set campaign = regexp_replace(campaign, '^[[:space:]]+|[[:space:]]+$', '', 'g')
  where campaign ~ '^[[:space:]]|[[:space:]]$';

-- Switching a rule to Test or On: refuse what would only produce skipped or broken messages.
create or replace function public.admin_wa_v3_set_mode(p_key text, p_mode text)
returns text language plpgsql security definer set search_path = '' as $$
declare r public.automation_rules; t public.wa_templates; i int;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  if p_mode not in ('off', 'test', 'on') then raise exception 'Mode must be off, test or on'; end if;
  select * into r from public.automation_rules where key = p_key and engine = 'v3' and archived_at is null;
  if r.key is null then raise exception 'Unknown or archived rule'; end if;
  if p_mode <> 'off' then
    select * into t from public.wa_templates where key = r.template_key;
    if t.key is null then raise exception 'Choose a message first'; end if;
    if not t.active then raise exception 'The message "%" is switched off', t.title; end if;
    if trim(t.campaign) = '' then raise exception 'The message "%" has no AiSensy campaign name', t.title; end if;
    for i in 1..cardinality(t.params) loop
      if trim(t.params[i]) = '' then raise exception 'Map blank {{%}} of "%" before switching on', i, t.title; end if;
      if t.params[i] in ('field:pay_amount', 'field:pay_ref') and r.event_kind is distinct from 'payment_success' then
        raise exception '{{%}} uses this payment''s amount/ID: only for "Payment successful" rules', i; end if;
    end loop;
    if t.header_type <> 'none' and public.wa_rule_media(r, t, 2::smallint) is null and r.media_url is distinct from 'module:thumbnail' then
      raise exception 'The message "%" needs a % file for its header', t.title, t.header_type; end if;
    if r.module_source = 'current' and r.frequency <> 'once_per_module' then raise exception 'Current-module rules send once per module'; end if;
  end if;
  update public.automation_rules set mode = p_mode where key = p_key;
  return p_mode;
end $$;

-- Condition field: course price (same as checkout).
insert into public.wa_fields (key, label, type, needs_module, position)
values ('price', 'Course price now (₹, same as checkout)', 'number', false, 32)
on conflict (key) do nothing;
update public.wa_fields set label = 'Video watched % (exact; empty = module has no video)' where key = 'video_pct';

-- Next time a scheduled rule fires (for previews).
create or replace function public.wa_rule_next_at(r public.automation_rules)
returns timestamptz language sql stable set search_path = '' as $$
  select min(((d::date) + coalesce(r.at_time, '09:00')) at time zone 'Asia/Kolkata')
  from generate_series((now() at time zone 'Asia/Kolkata')::date, (now() at time zone 'Asia/Kolkata')::date + 31, interval '1 day') d
  where ((d::date) + coalesce(r.at_time, '09:00')) at time zone 'Asia/Kolkata' > now()
    and case coalesce(r.timing ->> 'mode', '')
      when 'weekly' then extract(isodow from d)::smallint = any (coalesce(r.days, array[1]::smallint[]))
      when 'monthly' then extract(day from d) = coalesce((r.timing ->> 'day')::int, 1)
      when 'daily' then true when 'check' then true else false end
$$;

-- ── Preview of a dynamic report group, per student. Read-only: sends nothing, writes nothing. ──
create or replace function public.wa_v3_module_preview(p_group text, p_limit int default 200)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare rr public.automation_rules; who record; rcp record; m smallint; ch uuid; pct numeric; chosen public.automation_rules;
  why text; first_why text; tk text; t public.wa_templates; params jsonb; rows jsonb := '[]'; tot jsonb := '{}'; cat text; gk text; n int := 0;
  sch text; probe public.automation_rules;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  if not exists (select 1 from public.automation_rules where dedupe_group = p_group and archived_at is null) then raise exception 'No rules in this group'; end if;
  select * into probe from public.automation_rules where dedupe_group = p_group and archived_at is null order by priority desc, key limit 1;
  for who in select * from public.wa_universe() u where u.student_id is not null loop
    m := public.wa_module_of(public.wa_current_module(who.student_id));
    ch := public.wa_chapter_of(m);
    pct := case when ch is null then null else public.wa_module_pct_exact(who.student_id, ch) end;
    chosen := null; first_why := null; tk := null; params := null;
    select * into rcp from public.wa_recipients(probe, who.student_id, who.lead_id) limit 1;
    if rcp.phone is null then first_why := 'No WhatsApp number';
    else
      for rr in select * from public.automation_rules where dedupe_group = p_group and archived_at is null order by priority desc, key loop
        rr.mode := 'on';
        why := case when rr.module_source = 'current' and m is null then 'No module unlocked yet'
                    else public.wa_rule_block(rr, who.student_id, who.lead_id, m, rcp.phone) end;
        if why is null then chosen := rr; exit; end if;
        first_why := coalesce(first_why, case when why = 'Conditions not met' then null else why end);
      end loop;
      if chosen.key is null then first_why := coalesce(first_why, 'No report matches (module ' || coalesce(m::text, 'none') || ', video ' || coalesce(round(pct, 1)::text, 'no video') || ')');
      else
        gk := who.student_id::text || ':m' || m || ':' || rcp.role;
        if exists (select 1 from public.message_queue q where q.dedupe_group = p_group and q.group_key = gk and q.status in ('queued', 'sending', 'sent')
                   and q.test_send = (select s.test_mode from public.wa_settings s limit 1)) then
          first_why := 'Already ' || (select q.status from public.message_queue q where q.dedupe_group = p_group and q.group_key = gk
                         and q.status in ('queued', 'sending', 'sent') order by q.created_at desc limit 1) || ' for Module ' || m;
        end if;
        tk := public.wa_template_for(chosen.template_key, rcp.lang);
        select * into t from public.wa_templates where key = tk;
        if t.key is not null then
          params := public.wa_render_params(t, chosen.send_values, '[]', who.lead_id, who.student_id, ch, null);
          first_why := coalesce(first_why, public.wa_mapping_problem(t, params, public.wa_rule_media(chosen, t, m)));
        else first_why := coalesce(first_why, 'No ' || case rcp.lang when 'kn' then 'Kannada' else 'English' end || ' version of this template'); end if;
      end if;
    end if;
    cat := coalesce(case when first_why is null then chosen.title end, 'Skipped: ' || split_part(first_why, ':', 1));
    tot := jsonb_set(tot, array[cat], to_jsonb(coalesce((tot ->> cat)::int, 0) + 1));
    n := n + 1;
    if n <= least(greatest(coalesce(p_limit, 200), 1), 1000) then
      select s.name into sch from public.profiles p left join public.schools s on s.id = p.school_id where p.id = who.student_id;
      rows := rows || jsonb_build_object(
        'student', (select coalesce(nullif(split_part(trim(p.full_name), ' ', 1), ''), 'Student') from public.profiles p where p.id = who.student_id),
        'school', sch, 'batch', public.wa_student_field('batch_start', who.student_id, null),
        'module', m, 'module_title', (select c.title from public.chapters c where c.id = ch),
        'video_pct', round(pct, 1), 'category', chosen.title, 'rule_key', chosen.key,
        'template', t.title, 'campaign', t.campaign, 'values', params,
        'send_at', case when chosen.key is not null then public.wa_rule_next_at(chosen) end,
        'eligible', first_why is null, 'reason', first_why);
    end if;
  end loop;
  return jsonb_build_object('group', p_group, 'total', n, 'by_outcome', tot, 'rows', rows);
end $$;
revoke execute on function public.wa_v3_module_preview(text, int) from public, anon;
grant execute on function public.wa_v3_module_preview(text, int) to authenticated;

-- ── Monitoring ──
create or replace function public.wa_report(p_days int default 7)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare since timestamptz := now() - make_interval(days => least(greatest(coalesce(p_days, 7), 1), 90)); cfg public.wa_settings; res jsonb;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  select * into cfg from public.wa_settings limit 1;
  with m as (
    select q.*, coalesce(t.category, 'marketing') cat, ar.title rule_title, ar.purpose, s.name school_name,
      case when q.status = 'sent' and not q.test_send then case when coalesce(t.category, 'marketing') = 'utility' then cfg.rate_utility else cfg.rate_marketing end else 0 end cost
    from public.message_queue q
    left join public.automation_rules ar on ar.key = q.rule_key
    left join public.wa_templates t on t.key = coalesce(q.template_key, ar.template_key)
    left join public.profiles p on p.id = q.student_id
    left join public.schools s on s.id = p.school_id
    where q.created_at >= since)
  select jsonb_build_object(
    'since', since,
    'rates', jsonb_build_object('marketing', cfg.rate_marketing, 'utility', cfg.rate_utility, 'note', 'Estimates until reconciled with AiSensy billing'),
    'delivery_note', 'Sent = accepted by the AiSensy API. Delivered/read receipts are not available on the current AiSensy plan.',
    'live', (select jsonb_build_object(
        'waiting', count(*) filter (where status = 'queued' and coalesce(next_try, due_at, created_at) <= coalesce(due_at, created_at)),
        'delayed', count(*) filter (where status = 'queued' and next_try > coalesce(intended_at, due_at)),
        'scheduled', count(*) filter (where status = 'queued' and coalesce(next_try, due_at) > now()),
        'sent_marketing', count(*) filter (where status = 'sent' and cat = 'marketing'),
        'sent_utility', count(*) filter (where status = 'sent' and cat = 'utility'),
        'failed', count(*) filter (where status = 'failed'),
        'skipped', count(*) filter (where status = 'skipped' and error not like 'Expired%'),
        'expired', count(*) filter (where status = 'skipped' and error like 'Expired%'),
        'cost_inr', round(sum(cost), 2)) from m where not test_send),
    'test', (select jsonb_build_object('queued', count(*) filter (where status = 'queued'), 'sent', count(*) filter (where status = 'sent'),
        'skipped', count(*) filter (where status = 'skipped')) from m where test_send),
    'by_rule', (select coalesce(jsonb_agg(x order by x ->> 'cost_inr' desc), '[]') from (select jsonb_build_object('rule', rule_key, 'title', rule_title,
        'sent', count(*) filter (where status = 'sent'), 'skipped', count(*) filter (where status = 'skipped'), 'failed', count(*) filter (where status = 'failed'),
        'cost_inr', round(sum(cost), 2)) x from m where not test_send group by rule_key, rule_title) a),
    'by_school', (select coalesce(jsonb_agg(x), '[]') from (select jsonb_build_object('school', coalesce(school_name, 'No school / lead'),
        'sent', count(*) filter (where status = 'sent'), 'cost_inr', round(sum(cost), 2)) x from m where not test_send group by school_name) a),
    'by_student', (select coalesce(jsonb_agg(x), '[]') from (select jsonb_build_object('name', split_part(max(name), ' ', 1), 'phone', public.wa_mask(phone),
        'sent', count(*) filter (where status = 'sent'), 'cost_inr', round(sum(cost), 2)) x from m where not test_send group by phone
        order by sum(cost) desc limit 20) a),
    'skip_reasons', (select coalesce(jsonb_agg(x), '[]') from (select jsonb_build_object('reason', reason, 'count', count(*)) x
        from (select left(regexp_replace(coalesce(error, ''), ' until .*| \(.*\)$|: moved to .*', ''), 80) reason from m where status = 'skipped' and not test_send) r
        group by reason order by count(*) desc limit 20) a),
    'missing_values', (select count(*) from m where status = 'skipped' and (error like '%Blank value%' or error like '%template mapping%' or error like '%Missing %')),
    'multiple_offers', (select count(*) from (select coalesce(student_id::text, lead_id::text, phone) from m
        where purpose = 'conversion' and status in ('queued', 'sending', 'sent') and not test_send group by 1 having count(*) > 1) z)
  ) into res;
  return res;
end $$;
revoke execute on function public.wa_report(int) from public, anon;
grant execute on function public.wa_report(int) to authenticated;
