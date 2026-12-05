-- WhatsApp automation v3, part A: the engine (plan: docs/WHATSAPP-AUTOMATION-V3-PLAN.md, approved by Chirag
-- 2026-12-05 with answers D1–D6). Extends the existing queue, sender, templates and audiences; nothing is rebuilt.
--
--   1. wa_events: one row per real event (unique kind + ref = event-level dedupe), written by triggers.
--   2. A condition engine over a field catalog: wa_field_value() + wa_eval(tree) with nested all/any groups.
--   3. v3 rules (automation_rules.engine = 'v3'): trigger + timing + audience + conditions + stop conditions +
--      frequency, max sends, min gap, preferred time, priority, mode off/test/on, purpose. New rules start Off.
--   4. wa_v3_tick(): events and schedules → message_queue (called from automation_custom_tick, so the existing
--      sender runs it every minute with no app change).
--   5. Send-time safety for every message (wa_dispatch): 1 marketing + 2 utility a day per number (over the cap
--      → moved to the next day), school hours for student numbers, v3 rules re-checked in full, conversion
--      messages cancelled after payment. Weekly backstop raised to 7 (D2).
--   6. wa_decisions: why each message was queued, sent, skipped, delayed, cancelled or failed.
--   7. Opt-outs: recorded for any number (wa_optouts), cancel everything pending. No confirmation message (D3).
-- Existing rules keep their current path (engine 'v1'). Nothing here creates rules or templates.

-- ── 0. Settings and columns ─────────────────────────────────────────────────
alter table public.wa_settings
  add column marketing_cap smallint not null default 1 check (marketing_cap between 0 and 10),
  add column utility_cap smallint not null default 2 check (utility_cap between 0 and 10),
  add column school_from time not null default '08:30',
  add column school_to time not null default '15:30',
  add column school_days smallint[] not null default '{1,2,3,4,5,6}' check (school_days <@ array[1,2,3,4,5,6,7]::smallint[]),
  add column workshop_status text not null default 'workshop done' check (char_length(workshop_status) between 3 and 60),
  add column callback_status text not null default 'call back|callback' check (char_length(callback_status) between 3 and 60),
  add column last_sweep date,
  add column last_hourly timestamptz;
update public.wa_settings set weekly_cap = 7 where weekly_cap < 7;   -- D2: higher backstop

alter table public.schools
  add column price_inr int check (price_inr between 1 and 100000),
  add column offer_ends_at timestamptz,
  add column school_from time,
  add column school_to time;

alter table public.wa_templates
  add column group_key text check (group_key ~ '^[a-z0-9_]{1,40}$'),
  add column parent_english_ok boolean not null default false;
create index wa_templates_group_idx on public.wa_templates (group_key) where group_key is not null;

alter table public.automation_rules drop constraint automation_rules_recipient_check;
alter table public.automation_rules add constraint automation_rules_recipient_check check (recipient in ('parent', 'student', 'both'));
alter table public.automation_rules
  add column engine text not null default 'v1' check (engine in ('v1', 'v3')),
  add column event_kind text,
  add column event_params jsonb not null default '{}' check (jsonb_typeof(event_params) = 'object'),
  add column timing jsonb not null default '{}' check (jsonb_typeof(timing) = 'object'),
  add column cond_tree jsonb not null default '{}' check (jsonb_typeof(cond_tree) = 'object'),
  add column stop_tree jsonb not null default '{}' check (jsonb_typeof(stop_tree) = 'object'),
  add column frequency text not null default 'once_per_event' check (frequency in ('once_per_person', 'once_per_event', 'once_per_module', 'recurring')),
  add column min_gap_minutes int not null default 0 check (min_gap_minutes between 0 and 525600),
  add column mode text not null default 'off' check (mode in ('off', 'test', 'on')),
  add column purpose text not null default 'learning' check (purpose in ('conversion', 'learning', 'service')),
  add column archived_at timestamptz;
-- Existing rules: mode follows today's On/Off + test-only, so the new column tells the truth from day one.
update public.automation_rules set mode = case when not enabled then 'off' when test_only then 'test' else 'on' end;

alter table public.message_queue
  add column event_id bigint,
  add column module smallint,
  add column recipient_role text check (recipient_role in ('parent', 'student'));

-- ── 1. Events ───────────────────────────────────────────────────────────────
create table public.wa_event_kinds (
  kind text primary key,
  label text not null,
  scope text not null check (scope in ('person', 'everyone', 'school')),   -- who an event is about
  has_module boolean not null default false,
  param text check (param in ('pct', 'min', 'max')),                       -- rule threshold: value >= pct/min, value <= max
  available boolean not null default true,                                -- false = needs part B
  position smallint not null
);
alter table public.wa_event_kinds enable row level security;
create policy "admins read event kinds" on public.wa_event_kinds for select to authenticated using ((select public.is_admin()));
insert into public.wa_event_kinds (kind, label, scope, has_module, param, available, position) values
 ('account_created', 'Account created', 'person', false, null, true, 1),
 ('login_first', 'First login', 'person', false, null, true, 2),
 ('login', 'Came back (new login, max once a day)', 'person', false, null, true, 3),
 ('enrolled', 'Enrolment (course access, any way)', 'person', false, null, true, 4),
 ('payment_initiated', 'Payment started', 'person', false, null, false, 5),
 ('payment_success', 'Payment successful', 'person', false, null, true, 6),
 ('payment_failed', 'Payment failed', 'person', false, null, false, 7),
 ('payment_abandoned', 'Payment abandoned', 'person', false, null, false, 8),
 ('paid_access', 'Paid course access granted', 'person', false, null, true, 9),
 ('module_unlocked', 'Module unlocked', 'person', true, null, true, 10),
 ('module_started', 'Module started', 'person', true, null, true, 11),
 ('video_progress', 'Video reaches a percentage', 'person', true, 'pct', true, 12),
 ('video_completed', 'Video completed (90%)', 'person', true, null, true, 13),
 ('module_completed', 'Module completed (90% video + quiz + assignment)', 'person', true, null, true, 14),
 ('m0_completed', 'Module 0 completed', 'person', true, null, true, 15),
 ('quiz_passed', 'Quiz passed', 'person', true, null, true, 16),
 ('quiz_failed', 'Quiz failed', 'person', true, null, true, 17),
 ('assignment_submitted', 'Assignment submitted', 'person', true, null, true, 18),
 ('assignment_reviewed', 'Assignment reviewed', 'person', true, null, true, 19),
 ('course_completed', 'Course completed', 'person', false, null, true, 20),
 ('certificate_issued', 'Certificate issued', 'person', false, null, true, 21),
 ('points_reached', 'AI Points reach a number', 'person', false, 'min', true, 22),
 ('rank_reached', 'School rank reaches a place', 'person', false, 'max', true, 23),
 ('streak_reached', 'Learning streak reaches N weeks', 'person', false, 'min', true, 24),
 ('modules_completed', 'N modules completed', 'person', false, 'min', true, 25),
 ('workshop_completed', 'Workshop completed (lead status)', 'person', false, null, true, 26),
 ('callback_requested', 'Callback requested (lead status)', 'person', false, null, true, 27),
 ('opted_out', 'WhatsApp opt-out', 'person', false, null, true, 28),
 ('content_released', 'New course content released', 'everyone', false, null, true, 29),
 ('doubt_session', 'Doubt-clearing session (scheduled)', 'everyone', false, null, false, 30),
 ('offer_expiry', 'School offer ends', 'school', false, null, true, 31);

create table public.wa_events (
  id bigint generated always as identity primary key,
  kind text not null references public.wa_event_kinds (kind),
  ref text not null check (char_length(ref) between 1 and 120),
  student_id uuid references public.profiles (id) on delete cascade,
  lead_id uuid references public.leads (id) on delete cascade,
  school_id uuid references public.schools (id) on delete cascade,
  phone text check (phone ~ '^\+91[6-9][0-9]{9}$'),
  module smallint check (module between 0 and 20),
  value numeric,
  payload jsonb not null default '{}' check (jsonb_typeof(payload) = 'object' and pg_column_size(payload) <= 2000),
  occurred_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (kind, ref)
);
alter table public.wa_events enable row level security;
create policy "admins read events" on public.wa_events for select to authenticated using ((select public.is_admin()));
create index wa_events_kind_idx on public.wa_events (kind, id);
create index wa_events_student_idx on public.wa_events (student_id, kind);
create index wa_events_lead_idx on public.wa_events (lead_id);
create index wa_events_school_idx on public.wa_events (school_id);

-- Records an event once; a repeat of the same kind + ref is ignored. Never raises: an event must not break the
-- action that caused it (a quiz, a payment, a login).
create function public.wa_event(p_kind text, p_ref text, p_student uuid default null, p_lead uuid default null,
  p_module smallint default null, p_value numeric default null, p_at timestamptz default now(),
  p_school uuid default null, p_phone text default null, p_payload jsonb default '{}')
returns void language plpgsql security definer set search_path = '' as $$
begin
  insert into public.wa_events (kind, ref, student_id, lead_id, school_id, phone, module, value, payload, occurred_at)
  values (p_kind, left(p_ref, 120), p_student, p_lead, p_school, public.automation_phone(p_phone), p_module, p_value,
          coalesce(p_payload, '{}'), coalesce(p_at, now()))
  on conflict (kind, ref) do nothing;
exception when others then
  raise warning 'wa_event % skipped: %', p_kind, sqlerrm;
end $$;

-- Module position (0–5) of a chapter in the main course, null for anything else.
create function public.wa_module_of(p_chapter uuid) returns smallint
language sql stable security definer set search_path = '' as $$
  select c.position::smallint from public.chapters c where c.id = p_chapter and c.course_id = 'ai-for-students'
$$;
create function public.wa_chapter_of(p_module smallint) returns uuid
language sql stable security definer set search_path = '' as $$
  select c.id from public.chapters c where c.course_id = 'ai-for-students' and c.position = p_module
$$;

-- Module completed = 90% video + quiz passed (if any) + assignment handed in (if any). Also counts modules.
create function public.wa_check_module_done(p_student uuid, p_chapter uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare st record; m smallint := public.wa_module_of(p_chapter); n int;
begin
  if p_student is null or m is null then return; end if;
  select * into st from public.journey_module_state(p_student, p_chapter);
  if coalesce(st.pct, 0) >= 90 and st.quiz_ok and st.asg_ok then
    perform public.wa_event('module_completed', p_student || ':' || m, p_student, null, m);
    if m = 0 then perform public.wa_event('m0_completed', p_student::text, p_student, null, m); end if;
    select count(*) into n from public.chapters c, lateral public.journey_module_state(p_student, c.id) s
      where c.course_id = 'ai-for-students' and c.position between 0 and 5 and s.pct >= 90 and s.quiz_ok and s.asg_ok;
    perform public.wa_event('modules_completed', p_student || ':' || n, p_student, null, null, n);
    if n >= (select count(*) from public.chapters c where c.course_id = 'ai-for-students' and c.position between 0 and 5) then
      perform public.wa_event('course_completed', p_student::text, p_student);
    end if;
  end if;
end $$;

create function public.wa_on_profile() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.role = 'student' then perform public.wa_event('account_created', new.id::text, new.id, null, null, null, new.created_at); end if;
  return null;
end $$;
create trigger wa_on_profile after insert on public.profiles for each row execute function public.wa_on_profile();

-- Logins come from the app's own session tracking; the OTP flow is not touched.
create function public.wa_on_session() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.activity_sessions s where s.user_id = new.user_id
                 and (s.started_at, s.id::text) < (new.started_at, new.id::text)) then
    perform public.wa_event('login_first', new.user_id::text, new.user_id, null, null, null, new.started_at);
  else
    perform public.wa_event('login', new.user_id || ':' || ((new.started_at at time zone 'Asia/Kolkata')::date), new.user_id, null, null, null, new.started_at);
  end if;
  return null;
end $$;
create trigger wa_on_session after insert on public.activity_sessions for each row execute function public.wa_on_session();

create function public.wa_on_access() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.wa_event('enrolled', new.student_id || ':' || new.course_id, new.student_id, null, null, null, new.granted_at);
  if new.source = 'payment' then
    perform public.wa_event('paid_access', new.student_id || ':' || new.course_id, new.student_id, null, null, null, new.granted_at);
  end if;
  perform public.wa_cancel_conversion(new.student_id, null);
  return null;
end $$;

create function public.wa_on_purchase() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status in ('pending', 'claimed') and (tg_op = 'INSERT' or old.status not in ('pending', 'claimed')) then
    perform public.wa_event('payment_success', new.id::text, new.claimed_by, null, null, new.amount_paise / 100.0, new.created_at, null, new.phone);
    perform public.wa_cancel_conversion(new.claimed_by, public.automation_phone(new.phone));
  end if;
  return null;
end $$;

create function public.wa_on_progress() returns trigger language plpgsql security definer set search_path = '' as $$
declare ch uuid; m smallint; old_pct int := 0; b int;
begin
  select l.chapter_id into ch from public.lessons l where l.id = new.lesson_id;
  m := public.wa_module_of(ch);
  if m is null then return null; end if;
  perform public.wa_event('module_started', new.student_id || ':' || m, new.student_id, null, m, null, coalesce(new.updated_at, now()));
  if tg_op = 'UPDATE' then old_pct := coalesce(old.watched_pct, 0); end if;
  for b in select g from generate_series(10, 100, 10) g where g > old_pct and g <= coalesce(new.watched_pct, 0) loop
    perform public.wa_event('video_progress', new.student_id || ':' || new.lesson_id || ':' || b, new.student_id, null, m, b,
      now(), null, null, jsonb_build_object('lesson', new.lesson_id));
  end loop;
  if coalesce(new.watched_pct, 0) >= 90 and old_pct < 90 then
    perform public.wa_event('video_completed', new.student_id || ':' || new.lesson_id, new.student_id, null, m, null, now(),
      null, null, jsonb_build_object('lesson', new.lesson_id));
    perform public.wa_check_module_done(new.student_id, ch);
  end if;
  return null;
end $$;
create trigger wa_on_progress after insert or update of watched_pct on public.lesson_progress
  for each row execute function public.wa_on_progress();

create function public.wa_on_quiz() returns trigger language plpgsql security definer set search_path = '' as $$
declare ch uuid; m smallint;
begin
  select q.chapter_id into ch from public.quizzes q where q.id = new.quiz_id;
  m := public.wa_module_of(ch);
  perform public.wa_event(case when new.passed then 'quiz_passed' else 'quiz_failed' end, new.id::text, new.student_id, null, m,
    round(100.0 * new.score / nullif(new.total, 0)), new.created_at);
  if new.passed then perform public.wa_check_module_done(new.student_id, ch); end if;
  return null;
end $$;
create trigger wa_on_quiz after insert on public.quiz_attempts for each row execute function public.wa_on_quiz();

create function public.wa_on_assignment() returns trigger language plpgsql security definer set search_path = '' as $$
declare ch uuid; m smallint;
begin
  select a.chapter_id into ch from public.assignments a where a.id = new.assignment_id;
  m := public.wa_module_of(ch);
  if tg_op = 'INSERT' then
    perform public.wa_event('assignment_submitted', new.id::text, new.student_id, null, m, null, new.submitted_at);
    perform public.wa_check_module_done(new.student_id, ch);
  elsif new.status in ('graded', 'returned') and old.status is distinct from new.status then
    perform public.wa_event('assignment_reviewed', new.id || ':' || new.status, new.student_id, null, m, new.marks, coalesce(new.graded_at, now()));
  end if;
  return null;
end $$;
create trigger wa_on_assignment after insert or update of status on public.assignment_submissions
  for each row execute function public.wa_on_assignment();

create function public.wa_on_certificate() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.wa_event('certificate_issued', new.id::text, new.student_id, null, null, null, new.issued_at);
  return null;
end $$;
create trigger wa_on_certificate after insert on public.certificates for each row execute function public.wa_on_certificate();

-- Lead status (sheet or Studio): matches the patterns in wa_settings (D1: "Workshop done").
create function public.wa_on_lead() returns trigger language plpgsql security definer set search_path = '' as $$
declare cfg public.wa_settings;
begin
  select * into cfg from public.wa_settings;
  if new.status is distinct from old.status and new.status is not null then
    if new.status ~* cfg.workshop_status then
      perform public.wa_event('workshop_completed', new.id::text, new.student_id, new.id, null, null, now(), null, new.phone);
    end if;
    if new.status ~* cfg.callback_status then
      perform public.wa_event('callback_requested', new.id || ':' || to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD'),
        new.student_id, new.id, null, null, now(), null, new.phone);
    end if;
  end if;
  if new.do_not_contact and not old.do_not_contact then perform public.wa_record_optout(new.phone, 'Lead marked do not contact'); end if;
  return null;
end $$;

create function public.wa_on_content() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.wa_event('content_released', tg_table_name || ':' || new.id, null, null,
    public.wa_module_of((to_jsonb(new) ->> 'chapter_id')::uuid), null, now(), null, null,
    jsonb_build_object('title', left(to_jsonb(new) ->> 'title', 100)));
  return null;
end $$;
create trigger wa_on_newsletter after insert on public.newsletters for each row execute function public.wa_on_content();
create trigger wa_on_lesson after insert on public.lessons for each row execute function public.wa_on_content();

create function public.wa_on_school() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.offer_ends_at is not null and (tg_op = 'INSERT' or new.offer_ends_at is distinct from old.offer_ends_at) then
    perform public.wa_event('offer_expiry', new.id || ':' || extract(epoch from new.offer_ends_at)::bigint, null, null, null,
      null, new.offer_ends_at, new.id);
  end if;
  return null;
end $$;
create trigger wa_on_school after insert or update of offer_ends_at on public.schools for each row execute function public.wa_on_school();

-- ── 2. Opt-outs and cancellations ───────────────────────────────────────────
-- Any number can opt out, including a parent with no lead row (before, that refusal was not remembered).
create table public.wa_optouts (
  phone text primary key check (phone ~ '^\+91[6-9][0-9]{9}$'),
  reason text not null default '' check (char_length(reason) <= 200),
  at timestamptz not null default now()
);
alter table public.wa_optouts enable row level security;
create policy "admins manage opt-outs" on public.wa_optouts for all to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

create or replace function public.automation_dnc(p_phone text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.leads where phone = p_phone and do_not_contact)
      or exists (select 1 from public.wa_optouts where phone = p_phone)
$$;

-- Records the opt-out, cancels every pending message to that number and logs one opt-out event. Idempotent.
create function public.wa_record_optout(p_phone text, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare v text := public.automation_phone(p_phone);
begin
  if v is null then return; end if;
  insert into public.wa_optouts (phone, reason) values (v, left(coalesce(p_reason, ''), 200)) on conflict (phone) do nothing;
  if not found then return; end if;
  update public.message_queue set status = 'skipped', error = 'Cancelled: opted out'
  where phone = v and status = 'queued' and not test_send;
  perform public.wa_event('opted_out', v, (select p.id from public.profiles p where public.automation_phone(p.guardian_phone) = v
      or public.automation_phone(p.student_phone) = v order by p.created_at limit 1),
    (select l.id from public.leads l where l.phone = v order by l.created_at limit 1), null, null, now(), null, v);
end $$;

create or replace function public.automation_opted_out(p_id uuid, p_reason text default 'Opted out on WhatsApp')
returns text language plpgsql security definer set search_path = '' as $$
declare v_phone text;
begin
  update public.message_queue set status = 'skipped', error = left(coalesce(p_reason, 'Opted out on WhatsApp'), 300)
  where id = p_id and status = 'sending' returning phone into v_phone;
  if v_phone is null then return 'unknown'; end if;
  update public.leads set do_not_contact = true where phone = v_phone and not do_not_contact;
  perform public.wa_record_optout(v_phone, 'Opted out on WhatsApp');
  return 'opted_out';
end $$;

-- Payment stops lead-conversion messages at once, for the student and every number of that family.
create function public.wa_cancel_conversion(p_student uuid, p_phone text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.message_queue q set status = 'skipped', error = 'Cancelled: payment received'
  from public.automation_rules r
  where r.key = q.rule_key and r.purpose = 'conversion' and q.status = 'queued' and (
    (p_student is not null and q.student_id = p_student)
    or (p_phone is not null and q.phone = p_phone)
    or q.phone in (select public.automation_phone(x) from public.profiles p, unnest(array[p.guardian_phone, p.student_phone]) x
                   where p.id = p_student));
end $$;

create trigger wa_on_access after insert on public.course_access for each row execute function public.wa_on_access();
create trigger wa_on_purchase after insert or update of status on public.purchases for each row execute function public.wa_on_purchase();
create trigger wa_on_lead after update of status, do_not_contact on public.leads for each row execute function public.wa_on_lead();

-- Paid = course access, or money received on any of the family's numbers.
create function public.wa_paid(p_student uuid, p_lead uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.course_access ca where ca.student_id = p_student)
      or exists (select 1 from public.purchases b where b.status in ('pending', 'claimed') and (b.claimed_by = p_student
           or b.phone in (select public.automation_phone(l.phone) from public.leads l where l.id = p_lead or l.student_id = p_student)
           or b.phone in (select public.automation_phone(p.guardian_phone) from public.profiles p where p.id = p_student)))
$$;

-- ── 3. Fields and conditions ────────────────────────────────────────────────
-- Dates are offered as "days/hours since" numbers so one set of operators works everywhere.
create table public.wa_fields (
  key text primary key,
  label text not null,
  type text not null check (type in ('number', 'text', 'bool', 'enum', 'list')),
  options jsonb not null default '[]',
  needs_module boolean not null default false,
  position smallint not null
);
alter table public.wa_fields enable row level security;
create policy "admins read fields" on public.wa_fields for select to authenticated using ((select public.is_admin()));
insert into public.wa_fields (key, label, type, options, needs_module, position) values
 ('school', 'School', 'enum', '"schools"', false, 1),
 ('batch', 'Batch number', 'number', '[]', false, 2),
 ('grade', 'Class', 'number', '[]', false, 3),
 ('section', 'Section', 'text', '[]', false, 4),
 ('source', 'Registration source', 'text', '[]', false, 5),
 ('lead_stage', 'Lead stage (sheet status)', 'text', '[]', false, 6),
 ('days_since_registered', 'Days since registration', 'number', '[]', false, 7),
 ('days_since_first_login', 'Days since first login', 'number', '[]', false, 8),
 ('days_since_last_login', 'Days since last login', 'number', '[]', false, 9),
 ('days_since_learning', 'Days since last learning', 'number', '[]', false, 10),
 ('hours_since_video', 'Hours since last video', 'number', '[]', false, 11),
 ('paid', 'Has paid', 'bool', '[]', false, 12),
 ('enrolled', 'Has course access', 'bool', '[]', false, 13),
 ('current_module', 'Current module number', 'number', '[]', false, 14),
 ('module_unlocked', 'Module unlocked', 'bool', '[]', true, 15),
 ('video_pct', 'Video watched % (module)', 'number', '[]', true, 16),
 ('quiz_status', 'Quiz status (module)', 'enum', '[{"value":"not_started","label":"Not started"},{"value":"tried","label":"Tried, not passed"},{"value":"passed","label":"Passed"},{"value":"none","label":"No quiz"}]', true, 17),
 ('quiz_score', 'Best quiz score % (module)', 'number', '[]', true, 18),
 ('assignment_status', 'Assignment status (module)', 'enum', '[{"value":"pending","label":"Not handed in"},{"value":"submitted","label":"Handed in"},{"value":"graded","label":"Reviewed"},{"value":"none","label":"No assignment"}]', true, 19),
 ('modules_completed', 'Modules completed', 'number', '[]', false, 20),
 ('ai_points', 'Total AI Points', 'number', '[]', false, 21),
 ('school_rank', 'Rank in school', 'number', '[]', false, 22),
 ('streak_weeks', 'Learning streak (weeks)', 'number', '[]', false, 23),
 ('course_completed', 'Course completed', 'bool', '[]', false, 24),
 ('has_certificate', 'Has certificate', 'bool', '[]', false, 25),
 ('has_student_phone', 'Has own WhatsApp number', 'bool', '[]', false, 26),
 ('has_parent_phone', 'Has parent number', 'bool', '[]', false, 27),
 ('opted_out', 'Opted out of WhatsApp', 'bool', '[]', false, 28),
 ('school_price', 'School price (₹)', 'number', '[]', false, 29),
 ('hours_to_offer_end', 'Hours until school offer ends', 'number', '[]', false, 30),
 ('templates_sent', 'Templates already sent', 'list', '"templates"', false, 31);

create function public.wa_since(t timestamptz, unit text) returns numeric
language sql stable set search_path = '' as $$
  select case when t is null then null
    else floor(extract(epoch from now() - t) / case unit when 'hours' then 3600 else 86400 end) end
$$;

-- Value of one field for one person; null when the data does not exist (never invented). p_arg: {"days": n}
-- limits templates_sent to recent sends.
create function public.wa_field_value(p_field text, p_student uuid, p_lead uuid, p_module smallint default null, p_arg jsonb default '{}')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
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
    when 'days_since_first_login' then to_jsonb(public.wa_since((select min(s.started_at) from public.activity_sessions s where s.user_id = p.id), 'days'))
    when 'days_since_last_login' then to_jsonb(public.wa_since((select max(s.started_at) from public.activity_sessions s where s.user_id = p.id), 'days'))
    when 'days_since_learning' then to_jsonb(public.wa_since(greatest(
        (select max(lp.updated_at) from public.lesson_progress lp where lp.student_id = p.id),
        (select max(a.created_at) from public.quiz_attempts a where a.student_id = p.id),
        (select max(s.submitted_at) from public.assignment_submissions s where s.student_id = p.id)), 'days'))
    when 'hours_since_video' then to_jsonb(public.wa_since((select max(lp.updated_at) from public.lesson_progress lp where lp.student_id = p.id), 'hours'))
    when 'paid' then to_jsonb(public.wa_paid(p.id, l.id))
    when 'enrolled' then to_jsonb(p.id is not null and exists (select 1 from public.course_access ca where ca.student_id = p.id))
    when 'current_module' then to_jsonb(public.wa_module_of(public.wa_current_module(p.id)))
    when 'module_unlocked' then case when ch is null or p.id is null then null else to_jsonb(public.chapter_release_for(ch, p.id) <= now()) end
    when 'video_pct' then case when ch is null or p.id is null then null else to_jsonb(coalesce(public.journey_module_pct(p.id, ch), 0)) end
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
    when 'school_price' then to_jsonb((select s.price_inr from public.schools s where s.id = p.school_id))
    when 'hours_to_offer_end' then to_jsonb((select floor(extract(epoch from s.offer_ends_at - now()) / 3600) from public.schools s where s.id = p.school_id and s.offer_ends_at > now()))
    when 'templates_sent' then (select coalesce(jsonb_agg(distinct q.template_key), '[]') from public.message_queue q
        where q.status = 'sent' and not q.test_send and q.template_key is not null
          and ((p.id is not null and q.student_id = p.id) or (l.id is not null and q.lead_id = l.id))
          and (p_arg ->> 'days' is null or q.sent_at > now() - make_interval(days => (p_arg ->> 'days')::int)))
  end;
  return case when v = 'null'::jsonb then null else v end;
end $$;

-- A student's own number, only when it is not the parent's number.
create function public.wa_student_phone(p_student uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case when public.automation_phone(p.student_phone) is distinct from public.automation_phone(p.guardian_phone)
    then public.automation_phone(p.student_phone) end
  from public.profiles p where p.id = p_student
$$;

-- One comparison. Missing data only matches "is empty".
create function public.wa_cmp(v jsonb, op text, target jsonb) returns boolean
language plpgsql immutable set search_path = '' as $$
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
      when 'lt' then (v #>> '{}')::numeric < (target #>> '{}')::numeric
      when 'between' then (v #>> '{}')::numeric between (target ->> 0)::numeric and (target ->> 1)::numeric
      else false end;
  end if;
  return case op
    when 'eq' then lower(v #>> '{}') = lower(target #>> '{}')
    when 'neq' then lower(v #>> '{}') <> lower(target #>> '{}')
    when 'contains' then strpos(lower(v #>> '{}'), lower(target #>> '{}')) > 0
    when 'not_contains' then strpos(lower(v #>> '{}'), lower(target #>> '{}')) = 0
    else false end;
exception when others then return false;   -- a malformed value never matches and never stops other rules
end $$;

-- Tree: {} (always true) | {"all":[...]} | {"any":[...]} | {"field":..,"op":..,"value":..,"module":0-5|"event","days":n}
create function public.wa_eval(p_tree jsonb, p_student uuid, p_lead uuid, p_event_module smallint default null)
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
            when p_tree ->> 'module' ~ '^[0-5]$' then (p_tree ->> 'module')::smallint end;
  return public.wa_cmp(public.wa_field_value(p_tree ->> 'field', p_student, p_lead, m,
           jsonb_strip_nulls(jsonb_build_object('days', p_tree -> 'days'))), p_tree ->> 'op', p_tree -> 'value');
end $$;

-- Checks a tree's shape before it is saved: known fields, allowed operators, max 3 levels, max 30 leaves.
create function public.wa_tree_error(p_tree jsonb, p_depth int default 1) returns text
language plpgsql stable security definer set search_path = '' as $$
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
  ops := case f.type when 'number' then array['eq','neq','gt','lt','between','empty','not_empty']
                     when 'list' then array['contains','not_contains','empty','not_empty']
                     when 'bool' then array['eq','neq','empty','not_empty']
                     else array['eq','neq','contains','not_contains','empty','not_empty'] end;
  if not (p_tree ->> 'op') = any (ops) then return f.label || ': operator not allowed'; end if;
  if p_tree ->> 'op' not in ('empty', 'not_empty') and not p_tree ? 'value' then return f.label || ': enter a value'; end if;
  if p_tree ->> 'op' = 'between' and (jsonb_typeof(p_tree -> 'value') <> 'array' or jsonb_array_length(p_tree -> 'value') <> 2) then
    return f.label || ': between needs two numbers'; end if;
  if f.needs_module and coalesce(p_tree ->> 'module', '') !~ '^([0-5]|event)$' then return f.label || ': choose a module'; end if;
  return null;
end $$;

-- ── 4. Audience and recipients ──────────────────────────────────────────────
-- Everyone the engine can message: real students (no test or duplicate accounts) and leads without an account.
create function public.wa_universe() returns table (student_id uuid, lead_id uuid, school_id uuid)
language sql stable security definer set search_path = '' as $$
  select p.id, (select l.id from public.leads l where l.student_id = p.id order by l.created_at limit 1), p.school_id
  from public.profiles p where p.role = 'student' and not p.is_test and p.duplicate_of is null
  union all
  select null, l.id, (select s.id from public.schools s where s.name = l.school_name limit 1)
  from public.leads l where l.student_id is null
$$;

-- Saved audience (wa_segments) for one person; same filters as the existing audience builder.
create function public.wa_in_audience(p_segment uuid, p_student uuid, p_lead uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare s public.wa_segments; p public.profiles; l public.leads; school_name text; enrolled boolean; granted timestamptz; last_at timestamptz;
begin
  if p_segment is null then return true; end if;
  select * into s from public.wa_segments where id = p_segment;
  if s.id is null then return false; end if;
  if p_student is not null then select * into p from public.profiles where id = p_student; end if;
  if p_lead is not null then select * into l from public.leads where id = p_lead; end if;
  if s.recipient = 'student' and p.id is null then return false; end if;
  select sc.name into school_name from public.schools sc where sc.id = p.school_id;
  select ca.granted_at into granted from public.course_access ca where ca.student_id = p.id and ca.course_id = 'ai-for-students';
  enrolled := granted is not null;
  if s.school is not null and s.school is distinct from p.school_id and l.school_name is distinct from (select sc.name from public.schools sc where sc.id = s.school) then return false; end if;
  if s.grade is not null and s.grade is distinct from coalesce(p.grade, l.grade) then return false; end if;
  if s.stage = 'enrolled' and not enrolled then return false; end if;
  if s.stage = 'not_enrolled' and enrolled then return false; end if;
  if s.m0 is not null and (p.id is null or s.m0 <> public.journey_m0_status(p.id)) then return false; end if;
  if s.filters ? 'schools' and not s.filters -> 'schools' ? coalesce(school_name, l.school_name, '') then return false; end if;
  if s.filters ? 'sources' and not s.filters -> 'sources' ? coalesce(l.source, (select ca.source from public.course_access ca where ca.student_id = p.id limit 1), 'LMS sign-up') then return false; end if;
  if s.filters ? 'languages' and not s.filters -> 'languages' ? coalesce(p.wa_language, l.wa_language, '') then return false; end if;
  if s.filters ? 'grades' and not s.filters -> 'grades' ? coalesce(p.grade, l.grade)::text then return false; end if;
  if s.filters ? 'tags' and not (s.filters -> 'tags') ?| coalesce(p.wa_tags, l.wa_tags, '{}') then return false; end if;
  if s.filters ? 'batch' and public.batch_number_for('ai-for-students', granted)::text is distinct from s.filters ->> 'batch' then return false; end if;
  if s.filters ->> 'after' is not null and coalesce(p.created_at, l.created_at) < ((s.filters ->> 'after')::date::timestamp at time zone 'Asia/Kolkata') then return false; end if;
  if s.filters ->> 'before' is not null and coalesce(p.created_at, l.created_at) >= (((s.filters ->> 'before')::date + 1)::timestamp at time zone 'Asia/Kolkata') then return false; end if;
  if s.filters ->> 'inactive' is not null then
    select max(lp.updated_at) into last_at from public.lesson_progress lp where lp.student_id = p.id;
    if coalesce(last_at, p.created_at, l.created_at) > now() - make_interval(days => (s.filters ->> 'inactive')::int) then return false; end if;
  end if;
  if s.filters ->> 'module' is not null and (p.id is null or coalesce(public.journey_module_pct(p.id, public.wa_chapter_of((s.filters ->> 'module')::smallint)), 0) < 90) then return false; end if;
  return public.wa_filters_ok(s.filters, p.id);
exception when others then return false;
end $$;

-- Who gets the message and in which language (Beyond Tatva rules):
--   student → the student's own number in English; no own number → the parent in Kannada, or in English when the
--   template is ticked "may go to parent in English" (login/start messages); parent → Kannada; both → each.
create function public.wa_recipients(p_rule public.automation_rules, p_student uuid, p_lead uuid, p_phone text default null)
returns table (phone text, role text, lang text, name text)
language plpgsql stable security definer set search_path = '' as $$
declare p public.profiles; l public.leads; parent text; own text; english_ok boolean;
begin
  if p_student is not null then select * into p from public.profiles where id = p_student; end if;
  if p_lead is not null then select * into l from public.leads where id = p_lead;
  elsif p_student is not null then select * into l from public.leads where student_id = p_student order by created_at limit 1; end if;
  parent := public.automation_phone(coalesce(p.guardian_phone, l.phone, p_phone));
  own := public.wa_student_phone(p.id);
  select coalesce(bool_or(t.parent_english_ok), false) into english_ok from public.wa_templates t
    where t.key = p_rule.template_key or (t.group_key is not null and t.group_key = (select g.group_key from public.wa_templates g where g.key = p_rule.template_key));
  if p_rule.recipient in ('student', 'both') and own is not null then
    return query select own, 'student'::text, 'en'::text, coalesce(nullif(split_part(trim(p.full_name), ' ', 1), ''), 'Student');
  end if;
  if parent is not null and (p_rule.recipient in ('parent', 'both') or own is null) then
    return query select parent, 'parent'::text,
      case when p_rule.recipient = 'student' and english_ok then 'en' else 'kn' end,
      coalesce(nullif(trim(coalesce(p.guardian_name, l.parent_name)), ''), 'Parent');
  end if;
end $$;

-- The rule's template in the language needed: itself, or its paired version (same group_key). Null = no version
-- in that language (the message is not sent in the wrong language).
create function public.wa_template_for(p_template text, p_lang text) returns text
language sql stable security definer set search_path = '' as $$
  select t.key from public.wa_templates t, public.wa_templates base
  where base.key = p_template and t.active and t.language = p_lang
    and (t.key = base.key or (base.group_key is not null and t.group_key = base.group_key))
  order by (t.key = base.key) desc limit 1
$$;

-- ── 5. Decisions (the "why" log) ────────────────────────────────────────────
create table public.wa_decisions (
  id bigint generated always as identity primary key,
  rule_key text references public.automation_rules (key) on delete cascade,
  queue_id uuid references public.message_queue (id) on delete set null,
  event_id bigint,
  student_id uuid references public.profiles (id) on delete set null,
  lead_id uuid references public.leads (id) on delete set null,
  phone text,
  outcome text not null check (outcome in ('queued', 'sent', 'skipped', 'delayed', 'cancelled', 'failed')),
  reason text not null default '' check (char_length(reason) <= 300),
  at timestamptz not null default now()
);
alter table public.wa_decisions enable row level security;
create policy "admins read decisions" on public.wa_decisions for select to authenticated using ((select public.is_admin()));
create index wa_decisions_rule_idx on public.wa_decisions (rule_key, at desc);
create index wa_decisions_student_idx on public.wa_decisions (student_id, at desc);
create index wa_decisions_lead_idx on public.wa_decisions (lead_id, at desc);
create index wa_decisions_queue_idx on public.wa_decisions (queue_id);

create function public.wa_decide(p_rule text, p_queue uuid, p_event bigint, p_student uuid, p_lead uuid, p_phone text, p_outcome text, p_reason text)
returns void language sql security definer set search_path = '' as $$
  insert into public.wa_decisions (rule_key, queue_id, event_id, student_id, lead_id, phone, outcome, reason)
  values (p_rule, p_queue, p_event, p_student, p_lead, p_phone, p_outcome, left(coalesce(p_reason, ''), 300))
$$;

-- Every queue outcome is logged for every rule (old and new), from the status change itself.
create function public.wa_log_queue() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.test_send or (tg_op = 'UPDATE' and new.status is not distinct from old.status) then return null; end if;
  if new.status in ('sent', 'failed', 'skipped') or tg_op = 'INSERT' then
    perform public.wa_decide(new.rule_key, new.id, new.event_id, new.student_id, new.lead_id, new.phone,
      case when new.status = 'sent' then 'sent' when new.status = 'failed' then 'failed'
           when new.status = 'skipped' and coalesce(new.error, '') like 'Cancelled:%' then 'cancelled'
           when new.status = 'skipped' then 'skipped' else 'queued' end,
      case when new.status = 'sent' then 'Sent' when new.status = 'queued' then 'Queued for ' || to_char(coalesce(new.next_try, new.created_at) at time zone 'Asia/Kolkata', 'DD Mon HH24:MI') || ' IST'
           else coalesce(new.error, '') end);
  end if;
  return null;
end $$;
create trigger wa_log_queue after insert or update of status on public.message_queue for each row execute function public.wa_log_queue();

-- ── 6. Rule checks and queueing ─────────────────────────────────────────────
-- Why a v3 rule must not message this person now (null = go ahead). Used when queueing and again just before
-- sending. p_queue excludes the message itself from the max-sends and gap counts.
create function public.wa_rule_block(p_rule public.automation_rules, p_student uuid, p_lead uuid, p_module smallint,
  p_phone text, p_queue uuid default null) returns text
language plpgsql stable security definer set search_path = '' as $$
begin
  if p_rule.mode = 'off' or p_rule.archived_at is not null then return 'Rule is off'; end if;
  if p_student is not null and exists (select 1 from public.profiles p where p.id = p_student and (p.is_test or p.duplicate_of is not null)) then
    return 'Test or duplicate account'; end if;
  if public.automation_dnc(p_phone) then return 'Opted out'; end if;
  if p_rule.purpose = 'conversion' and public.wa_paid(p_student, p_lead) then return 'Already paid'; end if;
  if not public.wa_in_audience(p_rule.segment_id, p_student, p_lead) then return 'Not in the audience'; end if;
  if not public.wa_eval(p_rule.cond_tree, p_student, p_lead, p_module) then return 'Conditions not met'; end if;
  if p_rule.stop_tree <> '{}'::jsonb and public.wa_eval(p_rule.stop_tree, p_student, p_lead, p_module) then return 'Stop condition met'; end if;
  if p_rule.max_sends is not null and (select count(*) from public.message_queue q where q.rule_key = p_rule.key and q.phone = p_phone
      and q.id is distinct from p_queue and not q.test_send and q.status in ('queued', 'sending', 'sent')) >= p_rule.max_sends then
    return 'Maximum sends reached (' || p_rule.max_sends || ')'; end if;
  if p_rule.min_gap_minutes > 0 and exists (select 1 from public.message_queue q where q.rule_key = p_rule.key and q.phone = p_phone
      and q.id is distinct from p_queue and not q.test_send and q.status in ('sending', 'sent')
      and q.dispatch_at > now() - make_interval(mins => p_rule.min_gap_minutes)) then
    return 'Too soon after the last send'; end if;
  return null;
end $$;

-- Next preferred send time at or after p_due (IST), or p_due itself when the rule has none.
create function public.wa_next_slot(p_due timestamptz, p_at time) returns timestamptz
language sql stable set search_path = '' as $$
  select case when p_at is null then p_due else (select min(s) from (values
    ((((p_due at time zone 'Asia/Kolkata')::date) + p_at) at time zone 'Asia/Kolkata'),
    ((((p_due at time zone 'Asia/Kolkata')::date + 1) + p_at) at time zone 'Asia/Kolkata')) x(s) where s >= p_due) end
$$;

-- Queues one occurrence for one person (each recipient separately). p_occ identifies the occurrence for
-- recurring / time-based rules. Returns the number of messages queued.
create function public.wa_v3_enqueue(p_rule public.automation_rules, p_event bigint, p_student uuid, p_lead uuid,
  p_module smallint, p_due timestamptz, p_occ text, p_phone text default null, p_values jsonb default '[]')
returns int language plpgsql security definer set search_path = '' as $$
declare rcp record; who text := coalesce(p_student::text, p_lead::text, p_phone); dd text; why text; tk text; t public.wa_templates;
  w record; params jsonb; n int := 0; due timestamptz := public.wa_next_slot(p_due, p_rule.at_time);
begin
  for rcp in select * from public.wa_recipients(p_rule, p_student, p_lead, p_phone) loop
    dd := left(case p_rule.frequency
      when 'once_per_person' then 'v3:' || who
      when 'once_per_module' then 'v3:' || who || ':m' || coalesce(p_module::text, '-')
      when 'once_per_event' then 'v3:' || coalesce('e' || p_event, p_occ) || ':' || who
      else 'v3:' || who || ':' || coalesce('e' || p_event, p_occ) end || ':' || rcp.role, 120);
    if exists (select 1 from public.message_queue q where q.rule_key = p_rule.key and q.dedupe = dd) then continue; end if;
    why := public.wa_rule_block(p_rule, p_student, p_lead, p_module, rcp.phone);
    tk := public.wa_template_for(p_rule.template_key, rcp.lang);
    if why is null and tk is null then why := 'No ' || case rcp.lang when 'kn' then 'Kannada' else 'English' end || ' version of this template'; end if;
    if why is not null then
      -- Logged once per event (time-based rules re-check every run, so only event rules log a miss).
      if p_event is not null then perform public.wa_decide(p_rule.key, null, p_event, p_student, p_lead, rcp.phone, 'skipped', why); end if;
      continue;
    end if;
    select * into t from public.wa_templates where key = tk;
    params := public.wa_render_params(t, p_rule.send_values, coalesce(p_values, '[]'), p_lead, p_student, public.wa_chapter_of(p_module));
    select * into w from public.wa_person(p_lead, p_student);
    insert into public.message_queue (rule_key, template_key, dedupe, phone, name, params, lead_id, student_id, status, due_at, next_try,
      media_url, tags, attributes, event_id, module, recipient_role)
    values (p_rule.key, tk, dd, rcp.phone, left(rcp.name, 80), coalesce(params, '[]'), coalesce(p_lead, w.lead_id), p_student, 'queued', due,
      case when due > now() then due end, coalesce(p_rule.media_url, t.media_url),
      array_remove(array[nullif(w.school, ''), w.stage, 'lms'], null),
      coalesce(jsonb_strip_nulls(jsonb_build_object('student', nullif(w.student_name, ''), 'school', nullif(w.school, ''), 'grade', w.grade, 'stage', w.stage)), '{}'),
      p_event, p_module, rcp.role)
    on conflict do nothing;
    if found then n := n + 1; end if;
  end loop;
  return n;
end $$;

-- Per-rule progress through the event log, and the last time-based occurrence handled.
create table public.wa_rule_state (
  rule_key text primary key references public.automation_rules (key) on delete cascade,
  last_event bigint not null default 0,
  last_occ text,
  last_run timestamptz
);
alter table public.wa_rule_state enable row level security;
create policy "admins read rule state" on public.wa_rule_state for select to authenticated using ((select public.is_admin()));

-- Hourly and daily sweeps: events with no row to trigger on (unlocks, points, rank, streak), log retention.
create function public.wa_sweep(p_daily boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare today text := to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD'); s record; c record;
begin
  for s in select ca.student_id from public.course_access ca join public.profiles p on p.id = ca.student_id
           where ca.course_id = 'ai-for-students' and not p.is_test and p.duplicate_of is null loop
    for c in select ch.id, ch.position::smallint as m, public.chapter_release_for(ch.id, s.student_id) as at
             from public.chapters ch where ch.course_id = 'ai-for-students' and ch.position between 0 and 5 loop
      if c.at <= now() then perform public.wa_event('module_unlocked', s.student_id || ':' || c.m, s.student_id, null, c.m, null, c.at); end if;
    end loop;
  end loop;
  if not p_daily then return; end if;
  -- One reading a day of points, rank and streak; a rule fires when the reading crosses its threshold.
  for s in select p.id from public.profiles p where p.role = 'student' and not p.is_test and p.duplicate_of is null
           and exists (select 1 from public.automation_rules r where r.engine = 'v3' and r.mode <> 'off' and r.archived_at is null
                       and r.event_kind in ('points_reached', 'rank_reached', 'streak_reached')) loop
    perform public.wa_event('points_reached', s.id || ':' || today, s.id, null, null, (public.student_xp(s.id) ->> 'total')::int);
    perform public.wa_event('streak_reached', s.id || ':' || today, s.id, null, null, public.wa_streak_weeks(s.id));
    if nullif(public.wa_student_field('school_rank', s.id, null), '') is not null then
      perform public.wa_event('rank_reached', s.id || ':' || today, s.id, null, null, public.wa_student_field('school_rank', s.id, null)::int);
    end if;
  end loop;
  delete from public.wa_decisions where at < now() - interval '90 days';
end $$;

-- Main loop, every minute (through automation_custom_tick). Event rules read new events since their cursor;
-- time rules fan out to their audience once per occurrence; inactivity rules once per quiet spell.
create function public.wa_v3_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare cfg public.wa_settings; r public.automation_rules; st public.wa_rule_state; e public.wa_events; k public.wa_event_kinds;
  n int := 0; top bigint; who record; due timestamptz; occ text; today date := (now() at time zone 'Asia/Kolkata')::date;
  v_mode text; slot timestamptz; quiet timestamptz;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('wa_v3_tick', 0)) then return 0; end if;
  select * into cfg from public.wa_settings for update;
  if cfg.last_hourly is null or cfg.last_hourly < now() - interval '1 hour' then
    perform public.wa_sweep(cfg.last_sweep is distinct from today);
    update public.wa_settings set last_hourly = now(), last_sweep = today;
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
      for e in select * from public.wa_events where kind = r.event_kind and id > st.last_event and id <= top order by id loop
        if k.param = 'pct' and coalesce(e.value, 0) <> coalesce((r.event_params ->> 'pct')::numeric, 0) then continue; end if;
        if k.param = 'min' and coalesce(e.value, -1) < coalesce((r.event_params ->> 'value')::numeric, 0) then continue; end if;
        if k.param = 'max' and coalesce(e.value, 1e9) > coalesce((r.event_params ->> 'value')::numeric, 1e9) then continue; end if;
        if r.event_params ->> 'module' ~ '^[0-5]$' and e.module is distinct from (r.event_params ->> 'module')::smallint then continue; end if;
        due := e.occurred_at + case when v_mode = 'before' then -1 else 1 end * make_interval(mins => coalesce((r.timing ->> 'minutes')::int, 0));
        if due < now() - interval '3 days' then continue; end if;   -- never send something days late
        if k.scope = 'person' then
          n := n + public.wa_v3_enqueue(r, e.id, e.student_id, e.lead_id, e.module, due, null, e.phone);
        else
          for who in select * from public.wa_universe() u where k.scope = 'everyone' or u.school_id = e.school_id loop
            n := n + public.wa_v3_enqueue(r, e.id, who.student_id, who.lead_id, e.module, due, null);
          end loop;
        end if;
      end loop;
      update public.wa_rule_state set last_event = greatest(st.last_event, top), last_run = now() where rule_key = r.key;
    elsif v_mode in ('once', 'daily', 'weekly', 'monthly', 'check') then
      slot := case when v_mode = 'once' then (r.timing ->> 'at')::timestamptz
                   else (today + coalesce(r.at_time, '09:00')) at time zone 'Asia/Kolkata' end;
      occ := case when v_mode = 'once' then 'once' else to_char(today, 'YYYYMMDD') end;
      if slot is null or slot > now() or st.last_occ is not distinct from occ or (v_mode = 'once' and slot < now() - interval '1 day')
         or (v_mode = 'weekly' and not extract(isodow from today)::smallint = any (coalesce(r.days, array[1]::smallint[])))
         or (v_mode = 'monthly' and extract(day from today) <> coalesce((r.timing ->> 'day')::int, 1)) then
        continue;
      end if;
      for who in select * from public.wa_universe() loop
        n := n + public.wa_v3_enqueue(r, null, who.student_id, who.lead_id, null, now(), occ);
      end loop;
      update public.wa_rule_state set last_occ = occ, last_run = now() where rule_key = r.key;
    elsif v_mode = 'inactivity' then
      if st.last_run > now() - interval '1 hour' then continue; end if;
      for who in select * from public.wa_universe() u where u.student_id is not null loop
        quiet := case r.timing ->> 'what'
          when 'login' then (select max(s.started_at) from public.activity_sessions s where s.user_id = who.student_id)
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
end $$;

-- The existing sender calls automation_custom_tick every minute; v3 rides along (no app change needed).
alter function public.automation_custom_tick() rename to automation_custom_tick_v3;
create function public.automation_custom_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  n := public.automation_custom_tick_v3();
  begin
    n := n + public.wa_v3_tick();
  exception when others then
    raise warning 'wa_v3_tick failed: %', sqlerrm;   -- v3 must never stop the existing rules from sending
  end;
  return n;
end $$;

-- ── 7. Send-time checks for every message ───────────────────────────────────
-- India time now (a function so tests can pin the clock, like wa_ist_hour).
create function public.wa_ist_now() returns timestamp language sql stable set search_path = '' as $$
  select (now() at time zone 'Asia/Kolkata')::timestamp
$$;

-- Delays a message: back to the queue, due again at p_at (the rule's own expiry counts from then).
create function public.wa_delay(p_id uuid, p_at timestamptz, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare q public.message_queue;
begin
  update public.message_queue set status = 'queued', next_try = p_at, due_at = p_at, attempts = greatest(0, attempts - 1), error = null
  where id = p_id returning * into q;
  perform public.wa_decide(q.rule_key, q.id, q.event_id, q.student_id, q.lead_id, q.phone, 'delayed',
    p_reason || ': moved to ' || to_char(p_at at time zone 'Asia/Kolkata', 'DD Mon HH24:MI') || ' IST');
end $$;

alter function public.wa_dispatch(uuid) rename to wa_dispatch_v2;
create function public.wa_dispatch(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare q public.message_queue; cfg public.wa_settings; r public.automation_rules; t public.wa_templates; why text;
  ist timestamp := public.wa_ist_now(); day0 timestamptz := date_trunc('day', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata'; s_from time; s_to time; used int; cap int; nxt timestamptz;
begin
  select * into q from public.message_queue where id = p_id and status = 'sending';
  if not found then return null; end if;
  select * into cfg from public.wa_settings;
  select * into r from public.automation_rules where key = q.rule_key;
  select * into t from public.wa_templates where key = coalesce(q.template_key, r.template_key);
  if q.test_send then return public.wa_dispatch_v2(p_id); end if;
  perform pg_advisory_xact_lock(hashtextextended(q.phone, 0));
  -- v3: everything re-checked right before sending (also in test mode, so a test shows the real decision).
  if r.engine = 'v3' then
    why := public.wa_rule_block(r, q.student_id, q.lead_id, q.module, q.phone, q.id);
    if why is null and q.event_id is not null and exists (select 1 from public.wa_events e join public.schools s on s.id = e.school_id
        where e.id = q.event_id and e.kind = 'offer_expiry' and s.offer_ends_at is distinct from e.occurred_at) then why := 'Offer date changed'; end if;
    if why is not null then
      update public.message_queue set status = 'skipped', error = left('Cancelled: ' || why, 300) where id = p_id;
      return null;
    end if;
  end if;
  if cfg.test_mode or coalesce(r.test_only, false) then return public.wa_dispatch_v2(p_id); end if;
  -- School hours: never to a student's own number while school is on (per-school hours override the default).
  if q.recipient_role = 'student' then
    select coalesce(s.school_from, cfg.school_from), coalesce(s.school_to, cfg.school_to) into s_from, s_to
      from public.profiles p left join public.schools s on s.id = p.school_id where p.id = q.student_id;
    s_from := coalesce(s_from, cfg.school_from); s_to := coalesce(s_to, cfg.school_to);
    if extract(isodow from ist)::smallint = any (cfg.school_days) and ist::time >= s_from and ist::time < s_to then
      perform public.wa_delay(p_id, (ist::date + s_to) at time zone 'Asia/Kolkata', 'School hours');
      return null;
    end if;
  end if;
  -- Daily caps per number, each message counted: marketing and utility separately (D6: over the cap → next day).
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

-- ── 8. Saving v3 rules: shape checks, new rules Off, mode keeps enabled/test_only in step ──
create function public.wa_v3_rule_guard() returns trigger language plpgsql security definer set search_path = '' as $$
declare err text; k public.wa_event_kinds; tm text;
begin
  if tg_op = 'UPDATE' and new.engine is distinct from old.engine then raise exception 'A rule cannot change engine'; end if;
  if new.engine <> 'v3' then
    if tg_op = 'UPDATE' and (new.enabled is distinct from old.enabled or new.test_only is distinct from old.test_only) then
      new.mode := case when not new.enabled then 'off' when new.test_only then 'test' else 'on' end;
    end if;
    return new;
  end if;
  if tg_op = 'INSERT' then new.mode := 'off'; end if;            -- every new automation rule starts Off
  if new.archived_at is not null then new.mode := 'off'; end if;
  new.custom := false;                                          -- keeps the old engine's queries away
  new.enabled := new.mode <> 'off';
  new.test_only := new.mode = 'test';
  if new.enabled and (tg_op = 'INSERT' or not old.enabled) then new.enabled_at := now(); end if;
  if new.mode <> 'off' and new.template_key is null then raise exception 'Choose a template before switching the rule on'; end if;
  tm := coalesce(new.timing ->> 'mode', case when new.event_kind is not null then 'after' end);
  if tm is null or tm not in ('after', 'before', 'once', 'daily', 'weekly', 'monthly', 'check', 'inactivity') then raise exception 'Choose when the rule runs'; end if;
  if tm in ('after', 'before') then
    select * into k from public.wa_event_kinds where kind = new.event_kind;
    if k.kind is null then raise exception 'Unknown event'; end if;
    if not k.available and new.mode <> 'off' then raise exception '% is not available yet', k.label; end if;
    if tm = 'before' and k.kind not in ('offer_expiry', 'doubt_session') then raise exception 'Only scheduled events can have "before" timing'; end if;
    if k.param = 'pct' and coalesce(new.event_params ->> 'pct', '') !~ '^(10|20|30|40|50|60|70|80|90|100)$' then
      raise exception 'Choose a percentage in steps of 10'; end if;
    if k.param in ('min', 'max') and coalesce(new.event_params ->> 'value', '') !~ '^[0-9]{1,6}$' then raise exception 'Enter the number to reach'; end if;
  else
    new.event_kind := null;
  end if;
  if coalesce(new.timing ->> 'minutes', '0') !~ '^[0-9]{1,6}$' then raise exception 'Delay must be whole minutes'; end if;
  if tm = 'once' and (new.timing ->> 'at') is null then raise exception 'Choose the date and time'; end if;
  if tm = 'inactivity' and coalesce(new.timing ->> 'what', '') not in ('login', 'learning', 'video') then raise exception 'Choose login, learning or video'; end if;
  if tm = 'monthly' and coalesce(new.timing ->> 'day', '') !~ '^([1-9]|1[0-9]|2[0-8])$' then raise exception 'Choose a day from 1 to 28'; end if;
  err := coalesce(public.wa_tree_error(new.cond_tree), public.wa_tree_error(new.stop_tree));
  if err is not null then raise exception '%', err; end if;
  new.updated_at := now();
  return new;
end $$;
create trigger wa_v3_rule_guard before insert or update on public.automation_rules for each row execute function public.wa_v3_rule_guard();

-- ── 9. Permissions: internal only (Studio RPCs come in part C2) ─────────────
revoke all on function public.wa_event(text, text, uuid, uuid, smallint, numeric, timestamptz, uuid, text, jsonb),
  public.wa_module_of(uuid), public.wa_chapter_of(smallint), public.wa_check_module_done(uuid, uuid),
  public.wa_on_profile(), public.wa_on_session(), public.wa_on_access(), public.wa_on_purchase(), public.wa_on_progress(),
  public.wa_on_quiz(), public.wa_on_assignment(), public.wa_on_certificate(), public.wa_on_lead(), public.wa_on_content(),
  public.wa_on_school(), public.wa_record_optout(text, text), public.wa_cancel_conversion(uuid, text), public.wa_paid(uuid, uuid),
  public.wa_since(timestamptz, text), public.wa_field_value(text, uuid, uuid, smallint, jsonb), public.wa_student_phone(uuid),
  public.wa_cmp(jsonb, text, jsonb), public.wa_eval(jsonb, uuid, uuid, smallint), public.wa_tree_error(jsonb, int),
  public.wa_universe(), public.wa_in_audience(uuid, uuid, uuid), public.wa_recipients(public.automation_rules, uuid, uuid, text),
  public.wa_template_for(text, text), public.wa_decide(text, uuid, bigint, uuid, uuid, text, text, text), public.wa_log_queue(),
  public.wa_rule_block(public.automation_rules, uuid, uuid, smallint, text, uuid), public.wa_next_slot(timestamptz, time),
  public.wa_v3_enqueue(public.automation_rules, bigint, uuid, uuid, smallint, timestamptz, text, text, jsonb),
  public.wa_sweep(boolean), public.wa_v3_tick(), public.automation_custom_tick_v3(), public.wa_delay(uuid, timestamptz, text),
  public.wa_dispatch_v2(uuid), public.wa_v3_rule_guard(), public.wa_ist_now()
  from public, anon, authenticated;
revoke all on function public.automation_custom_tick(), public.wa_dispatch(uuid) from public, anon, authenticated;
grant execute on function public.automation_custom_tick(), public.wa_dispatch(uuid) to service_role;
