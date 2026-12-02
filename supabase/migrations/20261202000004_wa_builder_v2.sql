-- WhatsApp Studio v2: the owner's builder (Chirag 2026-12-02). Everything is set by the owner in Studio;
-- nothing here creates templates, audiences or rules.
--   1. Audiences: new filters (logged in, enrolled, school batch, module watch %, quiz, PDF, assignment), any
--      combination, plus "both" recipients (parent and student each get the message). wa_filter_catalog() lists
--      them for the Studio builder; wa_audience_count() counts an unsaved audience.
--   2. Rules: "On login" (= the existing signup event), weekly on chosen days (none chosen = the start date's weekday), repeat every N days, stop when
--      enrolled / module done / quiz passed, and two milestones: an N-week activity streak and top 3 in school.
--   3. Safety: at most 4 messages a week per number across all rules (wa_settings.weekly_cap; a rule can be
--      marked important to always go, but still counts), and a rule pauses itself when too many people opt out
--      or too many sends fail (pause_optouts / pause_fail_pct, counted since it was last switched on).
--   4. wa_rule_stats(): sent, failed, skipped, opted out, last sent, and what happened in the 7 days after a
--      send (came back to learn, enrolled, revenue).
-- Layers (each calls the one below): custom_targets (new) → wa_people (both recipients) → wa_rule_targets_v3
-- (conditions, time of day) → wa_segment_targets (saved audience filters) → wa_event_targets → wa_original_targets.

-- ── 0. Settings and new columns ─────────────────────────────────────────────
alter table public.wa_settings
  add column weekly_cap smallint not null default 4 check (weekly_cap between 1 and 20),
  add column pause_fail_pct smallint not null default 30 check (pause_fail_pct between 5 and 100),
  add column pause_optouts smallint not null default 3 check (pause_optouts between 1 and 50);

alter table public.automation_rules
  add column repeat_days smallint check (repeat_days between 1 and 60),
  add column stop_when text[] not null default '{}' check (stop_when <@ array['enrolled', 'module_done', 'quiz_passed']),
  add column streak_weeks smallint check (streak_weeks between 2 and 12),
  add column skip_cap boolean not null default false,
  add column paused_reason text check (char_length(paused_reason) <= 200);
alter table public.automation_rules drop constraint automation_rules_trigger_check;
alter table public.automation_rules add constraint automation_rules_trigger_check check (trigger in
 ('signup','access','module_open','lead_added','date','quiz_passed','assignment_submitted','payment','course_done','newsletter',
  'daily','weekly','monthly','m0_started','m0_done','module_done','module_weekday','streak','top_school'));

alter table public.message_queue add column opted_out boolean not null default false;
create index if not exists message_queue_rule_idx on public.message_queue (rule_key, created_at);
create index if not exists message_queue_phone_dispatch_idx on public.message_queue (phone, dispatch_at);

alter table public.wa_segments drop constraint wa_segments_recipient_check;
alter table public.wa_segments add constraint wa_segments_recipient_check check (recipient in ('parent', 'student', 'both'));
alter table public.wa_segments alter column stage set default 'any';

-- Saved audiences drop ticked-but-empty filters ("", [] or null): the older filters would read an empty list as
-- "nobody".
create function public.wa_segment_clean() returns trigger language plpgsql set search_path = '' as $$
begin
  if jsonb_typeof(new.filters) = 'object' then
    select coalesce(jsonb_object_agg(e.key, e.value), '{}') into new.filters from jsonb_each(new.filters) e
    where e.value not in ('""'::jsonb, '[]'::jsonb, 'null'::jsonb);
  end if;
  return new;
end $$;
revoke all on function public.wa_segment_clean() from public, anon, authenticated;
create trigger wa_segment_clean before insert or update of filters on public.wa_segments
  for each row execute function public.wa_segment_clean();

-- Switching a rule back on clears the automatic-pause note.
create function public.wa_rule_unpause() returns trigger language plpgsql set search_path = '' as $$
begin
  if new.enabled and not old.enabled then new.paused_reason := null; end if;
  return new;
end $$;
revoke all on function public.wa_rule_unpause() from public, anon, authenticated;
create trigger wa_rule_unpause before update of enabled on public.automation_rules
  for each row execute function public.wa_rule_unpause();

-- ── 1. Lower layers: weekly on chosen days; "both" recipients ───────────────
create or replace function public.wa_event_targets(r public.automation_rules)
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
 and (r.trigger<>'weekly' or extract(isodow from d)::smallint=any(coalesce(r.days,array[extract(isodow from r.run_at at time zone 'Asia/Kolkata')::smallint])))
 and (r.trigger<>'monthly' or extract(day from d)=extract(day from r.run_at at time zone 'Asia/Kolkata')))
 select p.student_id,p.lead_id,p.phone,p.name,e.at+make_interval(mins=>r.delay_minutes),p.dedupe||':'||e.ref
 from people p join events e on e.sid=p.student_id or (e.sid is null and r.trigger in ('newsletter','daily','weekly','monthly'));
end; $$;
create or replace function public.wa_segment_targets(r public.automation_rules)
returns table(student_id uuid,lead_id uuid,phone text,name text,due timestamptz,dedupe text)
language sql stable security definer set search_path='' as $$
 select x.* from public.wa_event_targets(coalesce((select jsonb_populate_record(r,jsonb_build_object(
   'recipient',case when aud.recipient='both' then r.recipient else aud.recipient end,'aud_school',aud.school,'aud_grade',aud.grade,'aud_stage',aud.stage,'aud_m0',aud.m0))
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
revoke all on function public.wa_event_targets(public.automation_rules), public.wa_segment_targets(public.automation_rules) from public, anon, authenticated;

-- ── 2. Helpers ──────────────────────────────────────────────────────────────
-- Do a saved audience's progress filters match this student? Unknown or malformed values never match and never
-- raise (one bad audience must not stop every other rule). Leads (no account) only pass account-free filters.
create function public.wa_filters_ok(f jsonb, sid uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare ch uuid; pct int; v text; enrolled boolean; quiz text; pdfs int; opened boolean; st record; ok boolean;
begin
  if f is null or jsonb_typeof(f) <> 'object' or f = '{}'::jsonb then return true; end if;
  -- A ticked filter with no value yet ("", [] or null) is ignored.
  select coalesce(jsonb_object_agg(e.key, e.value), '{}') into f from jsonb_each(f) e
  where e.value not in ('""'::jsonb, '[]'::jsonb, 'null'::jsonb);
  v := f ->> 'logged_in';
  if v = 'yes' and sid is null then return false; end if;
  if v = 'no' and sid is not null then return false; end if;
  v := f ->> 'enrolled';
  if v is not null then
    enrolled := sid is not null and exists (select 1 from public.course_access ca where ca.student_id = sid);
    if (v = 'yes') <> enrolled then return false; end if;
  end if;
  if not (f ? 'school_batch' or f ? 'watch' or f ? 'watch_min' or f ? 'watch_max' or f ? 'quiz' or f ? 'pdf' or f ? 'assignment') then
    return true;
  end if;
  if sid is null then return false; end if;
  if jsonb_typeof(f -> 'school_batch') = 'array' and jsonb_array_length(f -> 'school_batch') > 0 and not exists (
       select 1 from public.profiles p where p.id = sid and (f -> 'school_batch') ? (p.school_id::text || '|' || coalesce(p.grade::text, ''))) then
    return false;
  end if;
  if not (f ? 'watch' or f ? 'watch_min' or f ? 'watch_max' or f ? 'quiz' or f ? 'pdf' or f ? 'assignment') then return true; end if;
  if coalesce(f ->> 'focus_module', '') ~ '^[0-5]$' then
    select c.id into ch from public.chapters c where c.course_id = 'ai-for-students' and c.position = (f ->> 'focus_module')::int;
  else
    ch := public.wa_current_module(sid);
  end if;
  if ch is null then return false; end if;
  pct := coalesce(public.journey_module_pct(sid, ch), 0);
  v := f ->> 'watch';
  if v is not null then
    ok := case v when 'not_started' then pct = 0 when 'in_progress' then pct between 1 and 89
       when 'under_half' then pct < 50 when 'half_or_more' then pct >= 50
       when 'complete' then pct >= 90 when 'not_complete' then pct < 90 else false end;
    if not ok then return false; end if;
  end if;
  if coalesce(f ->> 'watch_min', '') ~ '^[0-9]{1,3}$' and pct < (f ->> 'watch_min')::int then return false; end if;
  if coalesce(f ->> 'watch_max', '') ~ '^[0-9]{1,3}$' and pct >= (f ->> 'watch_max')::int then return false; end if;
  if f ? 'watch_min' and coalesce(f ->> 'watch_min', '') !~ '^[0-9]{1,3}$' then return false; end if;
  if f ? 'watch_max' and coalesce(f ->> 'watch_max', '') !~ '^[0-9]{1,3}$' then return false; end if;
  v := f ->> 'quiz';
  if v is not null then
    quiz := case
      when not exists (select 1 from public.quizzes q where q.chapter_id = ch and q.published) then 'none'
      when exists (select 1 from public.quiz_attempts a join public.quizzes q on q.id = a.quiz_id where q.chapter_id = ch and a.student_id = sid and a.passed) then 'passed'
      when exists (select 1 from public.quiz_attempts a join public.quizzes q on q.id = a.quiz_id where q.chapter_id = ch and a.student_id = sid) then 'tried'
      else 'not_started' end;
    ok := case v when 'not_started' then quiz = 'not_started' when 'tried' then quiz = 'tried'
       when 'passed' then quiz = 'passed' when 'not_passed' then quiz <> 'passed' else false end;
    if quiz = 'none' or not ok then return false; end if;
  end if;
  v := f ->> 'pdf';
  if v is not null then
    select count(*) into pdfs from public.module_resources mr where mr.chapter_id = ch;
    opened := exists (select 1 from public.resource_views rv join public.module_resources mr on mr.id = rv.resource_id
                      where mr.chapter_id = ch and rv.student_id = sid and (rv.opens > 0 or rv.downloads > 0));
    ok := case v when 'opened' then opened when 'not_opened' then not opened else false end;
    if pdfs = 0 or not ok then return false; end if;
  end if;
  v := f ->> 'assignment';
  if v is not null then
    select * into st from public.journey_module_state(sid, ch);
    ok := case v when 'pending' then not st.asg_ok when 'done' then st.asg_ok else false end;
    if not ok then return false; end if;
  end if;
  return true;
end $$;

-- Has the student hit one of the rule's stop points? Chapter = the module the message is about, else the rule's
-- module, else the module they are on now.
create function public.wa_stopped(r public.automation_rules, sid uuid, p_chapter uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare ch uuid; st record;
begin
  if sid is null or cardinality(r.stop_when) = 0 then return false; end if;
  if 'enrolled' = any (r.stop_when) and exists (select 1 from public.course_access ca where ca.student_id = sid) then return true; end if;
  ch := coalesce(p_chapter,
    (select c.id from public.chapters c where c.course_id = 'ai-for-students' and c.position = r.aud_module),
    public.wa_current_module(sid));
  if ch is null then return false; end if;
  if 'module_done' = any (r.stop_when) then
    select * into st from public.journey_module_state(sid, ch);
    if st.pct >= 90 and st.quiz_ok and st.asg_ok then return true; end if;
  end if;
  if 'quiz_passed' = any (r.stop_when) and exists (select 1 from public.quiz_attempts a join public.quizzes q on q.id = a.quiz_id
       where q.chapter_id = ch and a.student_id = sid and a.passed) then return true; end if;
  return false;
end $$;

-- Weeks in a row (India time, Monday weeks) with any learning: a lesson watched, a quiz tried or an assignment
-- handed in. A streak stays alive until the end of the week after the last active week.
create function public.wa_streak_weeks(sid uuid) returns int
language plpgsql stable security definer set search_path = '' as $$
declare wk date := date_trunc('week', now() at time zone 'Asia/Kolkata')::date; n int := 0; active date[];
begin
  select array_agg(distinct date_trunc('week', t at time zone 'Asia/Kolkata')::date) into active from (
    select lp.updated_at as t from public.lesson_progress lp where lp.student_id = sid and lp.updated_at > now() - interval '15 weeks'
    union all select a.created_at from public.quiz_attempts a where a.student_id = sid and a.created_at > now() - interval '15 weeks'
    union all select s.submitted_at from public.assignment_submissions s where s.student_id = sid and s.submitted_at > now() - interval '15 weeks') x;
  if active is null then return 0; end if;
  if not wk = any (active) then wk := wk - 7; end if;
  while wk = any (active) loop n := n + 1; wk := wk - 7; end loop;
  return n;
end $$;
revoke all on function public.wa_filters_ok(jsonb, uuid), public.wa_stopped(public.automation_rules, uuid, uuid),
  public.wa_streak_weeks(uuid) from public, anon, authenticated;

-- ── 3. Target layers ────────────────────────────────────────────────────────
alter function public.custom_targets(public.automation_rules) rename to wa_rule_targets_v3;

-- "Both" audiences: once for the parent's number and once for the student's, each with its own dedupe.
create function public.wa_people(r public.automation_rules)
returns table (student_id uuid, lead_id uuid, phone text, name text, due timestamptz, dedupe text)
language plpgsql stable security definer set search_path = '' as $$
declare rec text; one public.automation_rules := r;
begin
  select s.recipient into rec from public.wa_segments s where s.id = r.segment_id;
  if rec is distinct from 'both' then return query select * from public.wa_rule_targets_v3(r); return; end if;
  one.recipient := 'parent';
  return query select x.student_id, x.lead_id, x.phone, x.name, x.due, x.dedupe || ':p' from public.wa_rule_targets_v3(one) x;
  one.recipient := 'student';
  return query select x.student_id, x.lead_id, x.phone, x.name, x.due, x.dedupe || ':s' from public.wa_rule_targets_v3(one) x
    where x.student_id is not null;
end $$;

-- Top layer. wa.enqueue = '1' only inside automation_custom_tick: the repeat gap and queued messages count there;
-- at send time (wa_dispatch re-checks the audience) only sent messages count, so the message itself never blocks.
create function public.custom_targets(r public.automation_rules)
returns table (student_id uuid, lead_id uuid, phone text, name text, due timestamptz, dedupe text)
language plpgsql stable security definer set search_path = '' as $$
declare
  base public.automation_rules := r; seg public.wa_segments;
  today date := (now() at time zone 'Asia/Kolkata')::date;
  slot timestamptz := (today + coalesce(r.at_time, '18:00'::time)) at time zone 'Asia/Kolkata';
  enqueue boolean := coalesce(current_setting('wa.enqueue', true), '') = '1';
  milestone boolean := r.trigger in ('streak', 'top_school');
begin
  if r.segment_id is not null then select * into seg from public.wa_segments s where s.id = r.segment_id; end if;
  base.max_sends := null;
  if milestone then base.trigger := 'date'; base.run_at := now(); base.at_time := null; base.per_event := false; end if;
  if r.repeat_days is not null then base.per_event := false; end if;
  return query
  with people as (select * from public.wa_people(base)),
  evented as (
    select p.* from people p where not milestone
    union all
    select p.student_id, p.lead_id, p.phone, p.name, slot, p.dedupe || ':st' || coalesce(r.streak_weeks, 3)
    from people p where r.trigger = 'streak' and p.student_id is not null and slot <= now()
      and public.wa_streak_weeks(p.student_id) >= coalesce(r.streak_weeks, 3)
    union all
    select p.student_id, p.lead_id, p.phone, p.name, slot, p.dedupe || ':w' || to_char(today, 'IYYYIW')
    from people p where r.trigger = 'top_school' and p.student_id is not null and slot <= now()
      and coalesce((public.student_xp(p.student_id) ->> 'total')::int, 0) > 0
      and coalesce(nullif(public.wa_student_field('school_rank', p.student_id, null), '')::int, 99) <= 3
  ), shaped as (
    select e.student_id, e.lead_id, e.phone, e.name,
      case when r.repeat_days is null then e.due when r.at_time is not null then slot else now() end as due,
      case when r.repeat_days is null then e.dedupe else e.dedupe || ':r' || to_char(today, 'YYYYMMDD') end as dedupe,
      case when split_part(e.dedupe, ':', 3) ~ '^[0-9a-f-]{36}$' then split_part(e.dedupe, ':', 3)::uuid end as chapter
    from evented e
    where r.repeat_days is null or e.due <= now()
  )
  select s.student_id, s.lead_id, s.phone, s.name, s.due, s.dedupe
  from shaped s
  where public.wa_filters_ok(seg.filters, s.student_id)
    and not public.wa_stopped(r, s.student_id, s.chapter)
    and (r.max_sends is null
      or (select count(*) from public.message_queue q where q.rule_key = r.key
          and q.student_id is not distinct from s.student_id and q.lead_id is not distinct from s.lead_id
          and q.phone = public.automation_phone(s.phone)
          and (q.status = 'sent' or (enqueue and q.status in ('queued', 'sending')))) < r.max_sends
      or exists (select 1 from public.message_queue q where q.rule_key = r.key and q.dedupe = left(s.dedupe, 120)))
    and (not enqueue or r.repeat_days is null or not exists (
      select 1 from public.message_queue q where q.rule_key = r.key
        and q.student_id is not distinct from s.student_id and q.lead_id is not distinct from s.lead_id
        and q.phone = public.automation_phone(s.phone)
        and q.status in ('queued', 'sending', 'sent') and q.created_at > now() - make_interval(days => r.repeat_days)));
end $$;
revoke all on function public.wa_people(public.automation_rules), public.custom_targets(public.automation_rules),
  public.wa_rule_targets_v3(public.automation_rules) from public, anon, authenticated;

alter function public.automation_custom_tick() rename to automation_custom_tick_v2;
create function public.automation_custom_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  perform set_config('wa.enqueue', '1', true);
  n := public.automation_custom_tick_v2();
  perform set_config('wa.enqueue', '', true);
  return n;
end $$;
revoke all on function public.automation_custom_tick(), public.automation_custom_tick_v2() from public, anon, authenticated;
grant execute on function public.automation_custom_tick() to service_role;

-- ── 4. Weekly limit per number, at send time ────────────────────────────────
alter function public.wa_dispatch(uuid) rename to wa_dispatch_v1;
create function public.wa_dispatch(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare q public.message_queue; cfg public.wa_settings; r public.automation_rules;
begin
  select * into q from public.message_queue where id = p_id and status = 'sending';
  if not found then return null; end if;
  select * into cfg from public.wa_settings;
  select * into r from public.automation_rules where key = q.rule_key;
  if not (cfg.test_mode or coalesce(r.test_only, false) or q.test_send or coalesce(r.skip_cap, false)) then
    perform pg_advisory_xact_lock(hashtextextended(q.phone, 0));
    if (select count(*) from public.message_queue m where m.phone = q.phone and m.id <> q.id and not m.test_send
          and m.status in ('sending', 'sent') and m.dispatch_at > now() - interval '7 days') >= cfg.weekly_cap then
      update public.message_queue set status = 'skipped', error = 'Weekly limit (' || cfg.weekly_cap || ' a week)' where id = p_id;
      return null;
    end if;
  end if;
  return public.wa_dispatch_v1(p_id);
end $$;
revoke all on function public.wa_dispatch(uuid), public.wa_dispatch_v1(uuid) from public, anon, authenticated;
grant execute on function public.wa_dispatch(uuid) to service_role;

-- ── 5. Automatic pause ──────────────────────────────────────────────────────
alter function public.wa_complete(uuid, boolean, text, text, boolean) rename to wa_complete_v1;
create function public.wa_complete(p_id uuid, p_ok boolean, p_error text, p_reply text, p_optout boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
declare q public.message_queue; cfg public.wa_settings; r public.automation_rules; finished int; bad int; outs int;
begin
  select * into q from public.message_queue where id = p_id;
  perform public.wa_complete_v1(p_id, p_ok, p_error, p_reply, p_optout);
  if q.id is null or q.test_send or q.status <> 'sending' then return; end if;
  if p_optout then update public.message_queue set opted_out = true where id = p_id; end if;
  select * into r from public.automation_rules where key = q.rule_key;
  if r.key is null or not r.enabled then return; end if;
  select * into cfg from public.wa_settings;
  select count(*) filter (where m.status in ('sent', 'failed') or m.opted_out), count(*) filter (where m.status = 'failed'),
         count(*) filter (where m.opted_out)
    into finished, bad, outs
  from public.message_queue m
  where m.rule_key = r.key and not m.test_send
    and coalesce(m.dispatch_at, m.created_at) > greatest(now() - interval '7 days', coalesce(r.enabled_at, '-infinity'));
  if outs >= cfg.pause_optouts or (finished >= 20 and bad * 100 >= cfg.pause_fail_pct * finished) then
    update public.automation_rules set enabled = false,
      paused_reason = left(case when outs >= cfg.pause_optouts then outs || ' people opted out'
                                else round(bad * 100.0 / finished) || '% of sends failed' end
                           || '. Paused automatically ' || to_char(now() at time zone 'Asia/Kolkata', 'DD Mon HH24:MI') || '.', 200)
    where key = r.key;
  end if;
end $$;
revoke all on function public.wa_complete(uuid, boolean, text, text, boolean), public.wa_complete_v1(uuid, boolean, text, text, boolean)
  from public, anon, authenticated;
grant execute on function public.wa_complete(uuid, boolean, text, text, boolean) to service_role;

-- ── 6. Saving rules with the new options ────────────────────────────────────
alter function public.admin_save_custom_rule(jsonb) rename to admin_save_custom_rule_v2;
create function public.admin_save_custom_rule(p jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare
  trig text := p ->> 'trigger'; q jsonb := p; k text;
  v_repeat text := nullif(p ->> 'repeat_days', ''); v_streak text := nullif(p ->> 'streak_weeks', '');
  v_stop text[] := case when jsonb_typeof(p -> 'stop_when') = 'array' then array(select jsonb_array_elements_text(p -> 'stop_when')) else '{}' end;
  v_days smallint[];
begin
  if not public.is_admin() then raise exception 'Only an admin can edit automations' using errcode = '42501'; end if;
  if trig = 'login' then trig := 'signup'; end if;
  if v_repeat is not null and v_repeat !~ '^([1-9]|[1-5][0-9]|60)$' then raise exception 'Repeat every 1 to 60 days'; end if;
  if v_streak is not null and v_streak !~ '^([2-9]|1[0-2])$' then raise exception 'Streak must be 2 to 12 weeks'; end if;
  if not v_stop <@ array['enrolled', 'module_done', 'quiz_passed'] then raise exception 'Unknown stop condition'; end if;
  if trig = 'weekly' then
    v_days := case when jsonb_typeof(p -> 'days') = 'array'
      then (select array_agg(distinct d::smallint order by d::smallint) from jsonb_array_elements_text(p -> 'days') d where d ~ '^[1-7]$') end;
    if jsonb_typeof(p -> 'days') = 'array' and coalesce(cardinality(v_days), 0) = 0 then raise exception 'Pick at least one day of the week'; end if;
  end if;
  q := q || jsonb_build_object('trigger', case when trig in ('streak', 'top_school') then 'date' else trig end);
  if trig in ('streak', 'top_school') then q := q || jsonb_build_object('run_at', (now() + interval '1 day')::text); end if;
  if q ->> 'recipient' = 'both' then q := q || '{"recipient":"parent"}'; end if;
  k := public.admin_save_custom_rule_v2(q);
  update public.automation_rules set
    trigger = trig,
    run_at = case when trig in ('streak', 'top_school') then null else run_at end,
    days = case when trig = 'weekly' then v_days else days end,
    repeat_days = v_repeat::smallint,
    stop_when = v_stop,
    streak_weeks = case when trig = 'streak' then coalesce(v_streak::smallint, 3) end,
    skip_cap = coalesce((p ->> 'skip_cap')::boolean, false)
  where key = k;
  return k;
end $$;
revoke all on function public.admin_save_custom_rule(jsonb), public.admin_save_custom_rule_v2(jsonb) from public, anon;
grant execute on function public.admin_save_custom_rule(jsonb) to authenticated;
revoke execute on function public.admin_save_custom_rule_v2(jsonb) from authenticated;

-- ── 7. Studio reads ─────────────────────────────────────────────────────────
create function public.wa_filter_catalog() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare yes_no jsonb := '[{"value":"yes","label":"Yes"},{"value":"no","label":"No"}]';
  modules jsonb;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('value', c.position::text, 'label', 'Module ' || c.position || ': ' || c.title) order by c.position), '[]')
    into modules from public.chapters c where c.course_id = 'ai-for-students' and c.position between 0 and 5;
  return jsonb_build_array(
    jsonb_build_object('key', 'logged_in', 'label', 'Has logged in', 'type', 'enum', 'options',
      '[{"value":"yes","label":"Yes (has an account)"},{"value":"no","label":"No (workshop lead only)"}]'::jsonb),
    jsonb_build_object('key', 'enrolled', 'label', 'Enrolled in the course', 'type', 'enum', 'options', yes_no),
    jsonb_build_object('key', 'schools', 'label', 'School', 'type', 'multi', 'options',
      coalesce((select jsonb_agg(jsonb_build_object('value', s.name, 'label', s.name) order by s.name) from public.schools s), '[]')),
    jsonb_build_object('key', 'school_batch', 'label', 'Batch (school + class)', 'type', 'multi', 'options',
      coalesce((select jsonb_agg(jsonb_build_object('value', b.v, 'label', b.l) order by b.l) from (
        select distinct p.school_id::text || '|' || coalesce(p.grade::text, '') as v, s.name || coalesce(' – Class ' || p.grade, '') as l
        from public.profiles p join public.schools s on s.id = p.school_id where p.role = 'student' and not p.is_test) b), '[]')),
    jsonb_build_object('key', 'grades', 'label', 'Class', 'type', 'multi', 'options',
      coalesce((select jsonb_agg(jsonb_build_object('value', g::text, 'label', 'Class ' || g) order by g) from (
        select distinct grade as g from public.profiles where role = 'student' and grade is not null) x), '[]')),
    jsonb_build_object('key', 'languages', 'label', 'WhatsApp language', 'type', 'multi', 'options',
      '[{"value":"en","label":"English"},{"value":"kn","label":"Kannada"}]'::jsonb),
    jsonb_build_object('key', 'tags', 'label', 'Tags (any of)', 'type', 'multi', 'options',
      coalesce((select jsonb_agg(jsonb_build_object('value', t, 'label', t) order by t) from (
        select distinct unnest(wa_tags) as t from public.profiles union select distinct unnest(wa_tags) from public.leads) x), '[]')),
    jsonb_build_object('key', 'after', 'label', 'Joined on or after', 'type', 'date'),
    jsonb_build_object('key', 'before', 'label', 'Joined on or before', 'type', 'date'),
    jsonb_build_object('key', 'inactive', 'label', 'No learning for at least (days)', 'type', 'number'),
    jsonb_build_object('key', 'focus_module', 'label', 'Module for the filters below (leave off = the module they are on now)', 'type', 'enum', 'options', modules),
    jsonb_build_object('key', 'watch', 'label', 'Video watched', 'type', 'enum', 'options',
      '[{"value":"not_started","label":"Not started (0%)"},{"value":"in_progress","label":"Started, not finished (1–89%)"},{"value":"under_half","label":"Under half (<50%)"},{"value":"half_or_more","label":"Half or more (50%+)"},{"value":"complete","label":"Finished (90%+)"},{"value":"not_complete","label":"Not finished (<90%)"}]'::jsonb),
    jsonb_build_object('key', 'watch_min', 'label', 'Watched at least (%)', 'type', 'number'),
    jsonb_build_object('key', 'watch_max', 'label', 'Watched less than (%)', 'type', 'number'),
    jsonb_build_object('key', 'quiz', 'label', 'Quiz', 'type', 'enum', 'options',
      '[{"value":"not_started","label":"Not tried"},{"value":"tried","label":"Tried, not passed"},{"value":"not_passed","label":"Not passed yet (not tried or failed)"},{"value":"passed","label":"Passed"}]'::jsonb),
    jsonb_build_object('key', 'pdf', 'label', 'Module PDF', 'type', 'enum', 'options',
      '[{"value":"opened","label":"Opened"},{"value":"not_opened","label":"Not opened"}]'::jsonb),
    jsonb_build_object('key', 'assignment', 'label', 'Assignment', 'type', 'enum', 'options',
      '[{"value":"pending","label":"Not handed in"},{"value":"done","label":"Handed in"}]'::jsonb),
    jsonb_build_object('key', 'module', 'label', 'Has finished module (video 90%+)', 'type', 'enum', 'options', modules)
  );
end $$;
revoke execute on function public.wa_filter_catalog() from public, anon;
grant execute on function public.wa_filter_catalog() to authenticated;

-- Count an unsaved audience: saves it inside a sub-transaction, counts, then rolls the save back.
create function public.wa_audience_count(p_filters jsonb, p_recipient text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare sid uuid; res jsonb;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  if p_recipient not in ('parent', 'student', 'both') then raise exception 'Unknown recipient'; end if;
  if jsonb_typeof(coalesce(p_filters, '{}')) <> 'object' then raise exception 'Filters must be an object'; end if;
  begin
    insert into public.wa_segments (name, recipient, filters, stage) values ('Draft count', p_recipient, coalesce(p_filters, '{}'), 'any')
      returning id into sid;
    res := public.wa_audience_sample(sid);
    raise exception 'wa_draft_rollback';
  exception when raise_exception then
    if sqlerrm <> 'wa_draft_rollback' then raise; end if;
  end;
  return res;
end $$;
revoke execute on function public.wa_audience_count(jsonb, text) from public, anon;
grant execute on function public.wa_audience_count(jsonb, text) to authenticated;

-- Results for one rule. Real sends only (test sends left out). "Converted" = a student who, within 7 days after a
-- send from this rule, watched a lesson, tried a quiz or enrolled. Revenue = payments they made in those 7 days.
create function public.wa_rule_stats(p_rule text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare res jsonb;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  with m as (select * from public.message_queue q where q.rule_key = p_rule and not q.test_send),
  sent as (select m.student_id, min(m.sent_at) as first_at, max(m.sent_at) as last_at from m
           where m.status = 'sent' and m.student_id is not null group by m.student_id),
  conv as (select s.student_id,
             exists (select 1 from public.lesson_progress lp where lp.student_id = s.student_id and lp.updated_at > s.first_at and lp.updated_at <= s.last_at + interval '7 days')
             or exists (select 1 from public.quiz_attempts a where a.student_id = s.student_id and a.created_at > s.first_at and a.created_at <= s.last_at + interval '7 days')
             or exists (select 1 from public.course_access ca where ca.student_id = s.student_id and ca.granted_at > s.first_at and ca.granted_at <= s.last_at + interval '7 days') as acted,
             exists (select 1 from public.course_access ca where ca.student_id = s.student_id and ca.granted_at > s.first_at and ca.granted_at <= s.last_at + interval '7 days') as enrolled,
             (select coalesce(sum(b.amount_paise), 0) from public.purchases b where b.claimed_by = s.student_id and b.status = 'claimed'
                and b.claimed_at > s.first_at and b.claimed_at <= s.last_at + interval '7 days') as paise
           from sent s)
  select jsonb_build_object(
    'sent', (select count(*) from m where status = 'sent'),
    'delivered', null,
    'failed', (select count(*) from m where status = 'failed'),
    'skipped', (select count(*) from m where status = 'skipped' and not opted_out),
    'opted_out', (select count(*) from m where opted_out),
    'waiting', (select count(*) from m where status in ('queued', 'sending')),
    'last_sent_at', (select max(sent_at) from m),
    'students_reached', (select count(*) from sent),
    'converted', (select count(*) from conv where acted),
    'enrolled', (select count(*) from conv where enrolled),
    'revenue', (select round(coalesce(sum(paise), 0) / 100.0) from conv),
    'paused_reason', (select r.paused_reason from public.automation_rules r where r.key = p_rule),
    'skip_reasons', coalesce((select jsonb_object_agg(e, n) from (select coalesce(error, 'Other') as e, count(*) as n from m
                               where status = 'skipped' and not opted_out group by 1 order by 2 desc limit 6) x), '{}')
  ) into res;
  return res;
end $$;
revoke execute on function public.wa_rule_stats(text) from public, anon;
grant execute on function public.wa_rule_stats(text) to authenticated;
