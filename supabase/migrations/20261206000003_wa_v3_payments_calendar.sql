-- WhatsApp automation v3, part C3 (plan "migration B"): payment attempts and the Studio calendar.
--   1. payment_attempts: one row per Razorpay order (started / paid / failed / abandoned), written by the payment
--      routes through wa_payment_attempt() (service role). Records only; price, verification and unlocking are unchanged.
--      Events: payment_initiated, payment_failed, payment_abandoned (still "started" after wa_settings.abandon_minutes).
--   2. wa_calendar: doubt sessions, offers, content releases, custom dates. Each saved entry is an event that rules can
--      use with "X before" or "X after" timing. Moving or deleting an entry cancels messages queued for the old date.
--   3. School-wide events (doubt session or custom date for one school) reach only that school's people.

-- ── 1. Payment attempts ─────────────────────────────────────────────────────
alter table public.wa_settings add column abandon_minutes int not null default 60 check (abandon_minutes between 10 and 10080);

create table public.payment_attempts (
  order_id text primary key check (order_id ~ '^order_[A-Za-z0-9]{6,40}$'),
  student_id uuid references public.profiles (id) on delete set null,
  phone text check (phone ~ '^\+91[6-9][0-9]{9}$'),
  amount_paise int check (amount_paise > 0),
  coupon text check (char_length(coupon) <= 20),
  via text not null default 'checkout' check (via in ('checkout', 'guest')),
  status text not null default 'initiated' check (status in ('initiated', 'paid', 'failed', 'abandoned')),
  reason text check (char_length(reason) <= 200),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.payment_attempts enable row level security;
create policy "admins read payment attempts" on public.payment_attempts for select to authenticated using ((select public.is_admin()));
create index payment_attempts_student_idx on public.payment_attempts (student_id);
create index payment_attempts_open_idx on public.payment_attempts (created_at) where status = 'initiated';

-- Records a payment step. Paid is final; failed can still become paid (a retry on the same order). Never raises:
-- tracking must not break a payment.
create function public.wa_payment_attempt(p_order text, p_status text, p_student uuid default null, p_phone text default null,
  p_amount int default null, p_coupon text default null, p_via text default 'checkout', p_reason text default null)
returns text language plpgsql security definer set search_path = '' as $$
declare a public.payment_attempts; v_phone text := public.automation_phone(p_phone); lead uuid;
begin
  if p_status not in ('initiated', 'paid', 'failed') then return 'bad status'; end if;
  insert into public.payment_attempts (order_id, student_id, phone, amount_paise, coupon, via, status, reason)
  values (p_order, p_student, v_phone, p_amount, nullif(p_coupon, ''), coalesce(p_via, 'checkout'), p_status, left(p_reason, 200))
  on conflict (order_id) do update set
    status = case when public.payment_attempts.status = 'paid' then 'paid'
                  when excluded.status = 'initiated' then public.payment_attempts.status else excluded.status end,
    student_id = coalesce(public.payment_attempts.student_id, excluded.student_id),
    phone = coalesce(public.payment_attempts.phone, excluded.phone),
    amount_paise = coalesce(public.payment_attempts.amount_paise, excluded.amount_paise),
    reason = coalesce(excluded.reason, public.payment_attempts.reason),
    updated_at = now()
  returning * into a;
  select l.id into lead from public.leads l where a.phone is not null and l.phone = a.phone order by l.created_at limit 1;
  if a.status = 'initiated' and p_status = 'initiated' then
    perform public.wa_event('payment_initiated', a.order_id, a.student_id, lead, null, a.amount_paise / 100.0, a.created_at, null, a.phone);
  elsif a.status = 'failed' then
    perform public.wa_event('payment_failed', a.order_id, a.student_id, lead, null, a.amount_paise / 100.0, now(), null, a.phone,
      jsonb_build_object('reason', left(coalesce(a.reason, ''), 100)));
  elsif a.status = 'paid' then
    perform public.wa_cancel_conversion(a.student_id, a.phone);
  end if;
  return a.status;
exception when others then
  raise warning 'wa_payment_attempt % skipped: %', p_order, sqlerrm;
  return 'error';
end $$;

-- Started but not paid for abandon_minutes, and the family has not paid another way since: abandoned (once).
create function public.wa_payment_abandon_sweep() returns int
language plpgsql security definer set search_path = '' as $$
declare a public.payment_attempts; n int := 0; lead uuid; mins int := (select abandon_minutes from public.wa_settings limit 1);
begin
  for a in select * from public.payment_attempts where status = 'initiated' and created_at < now() - make_interval(mins => coalesce(mins, 60))
           for update skip locked loop
    update public.payment_attempts set status = 'abandoned', updated_at = now() where order_id = a.order_id;
    select l.id into lead from public.leads l where a.phone is not null and l.phone = a.phone order by l.created_at limit 1;
    if public.wa_paid(a.student_id, lead)
       or exists (select 1 from public.payment_attempts b where b.status = 'paid' and b.created_at > a.created_at
                  and (b.student_id = a.student_id or b.phone = a.phone))
       or exists (select 1 from public.purchases b where b.status in ('pending', 'claimed') and b.phone = a.phone and b.created_at > a.created_at) then
      continue;
    end if;
    perform public.wa_event('payment_abandoned', a.order_id, a.student_id, lead, null, a.amount_paise / 100.0, now(), null, a.phone);
    n := n + 1;
  end loop;
  return n;
end $$;

-- ── 2. Calendar ─────────────────────────────────────────────────────────────
insert into public.wa_event_kinds (kind, label, scope, has_module, param, available, position) values
  ('calendar_event', 'Custom date (calendar)', 'everyone', false, null, true, 32);
update public.wa_event_kinds set available = true where kind in ('payment_initiated', 'payment_failed', 'payment_abandoned', 'doubt_session');

create table public.wa_calendar (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('doubt_session', 'offer', 'content_release', 'custom')),
  title text not null check (char_length(title) between 1 and 100),
  starts_at timestamptz not null,
  ends_at timestamptz check (ends_at is null or ends_at >= starts_at),
  school_id uuid references public.schools (id) on delete cascade,
  batch smallint check (batch between 1 and 999),
  course_id text not null default 'ai-for-students',
  notes text not null default '' check (char_length(notes) <= 500),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (kind <> 'offer' or school_id is not null)
);
alter table public.wa_calendar enable row level security;
create policy "admins read calendar" on public.wa_calendar for select to authenticated using ((select public.is_admin()));
create index wa_calendar_starts_idx on public.wa_calendar (starts_at);
create index wa_calendar_school_idx on public.wa_calendar (school_id);

-- A calendar entry becomes one event per date. An offer sets the school's offer end (which fires offer_expiry).
-- A moved or deleted entry cancels messages still queued for its old date.
create function public.wa_on_calendar() returns trigger language plpgsql security definer set search_path = '' as $$
declare k text;
begin
  if tg_op in ('UPDATE', 'DELETE') and (tg_op = 'DELETE' or new.starts_at is distinct from old.starts_at or new.school_id is distinct from old.school_id) then
    update public.message_queue q set status = 'skipped', error = 'Cancelled: calendar date changed or removed'
    from public.wa_events e where e.id = q.event_id and q.status = 'queued' and e.payload ->> 'calendar' = old.id::text;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if new.kind = 'offer' then
    update public.schools set offer_ends_at = new.starts_at where id = new.school_id and offer_ends_at is distinct from new.starts_at;
    return new;
  end if;
  k := case new.kind when 'doubt_session' then 'doubt_session' when 'content_release' then 'content_released' else 'calendar_event' end;
  perform public.wa_event(k, 'cal:' || new.id || ':' || extract(epoch from new.starts_at)::bigint || ':' || coalesce(new.school_id::text, 'all'),
    null, null, null, null, new.starts_at, new.school_id, null,
    jsonb_build_object('calendar', new.id, 'title', left(new.title, 100), 'batch', new.batch));
  return new;
end $$;
create trigger wa_on_calendar after insert or update of starts_at, school_id, kind or delete on public.wa_calendar
  for each row execute function public.wa_on_calendar();

-- ── 3. Tick: school-scoped calendar events, "before" never sent late, abandoned sweep ──
create or replace function public.wa_v3_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare cfg public.wa_settings; r public.automation_rules; st public.wa_rule_state; e public.wa_events; k public.wa_event_kinds;
  n int := 0; top bigint; who record; due timestamptz; occ text; today date := (now() at time zone 'Asia/Kolkata')::date;
  v_mode text; slot timestamptz; quiet timestamptz;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('wa_v3_tick', 0)) then return 0; end if;
  select * into cfg from public.wa_settings for update;
  perform public.wa_payment_abandon_sweep();   -- cheap (indexed on open attempts), every minute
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
        if v_mode = 'before' and due < now() - interval '1 hour' then continue; end if;   -- a reminder after its moment is useless
        if k.scope = 'person' then
          n := n + public.wa_v3_enqueue(r, e.id, e.student_id, e.lead_id, e.module, due, null, e.phone);
        else
          for who in select * from public.wa_universe() u
                     where (e.school_id is null and k.scope = 'everyone') or u.school_id = e.school_id loop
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

-- "Before" timing: any scheduled event (calendar entries and offer ends).
create or replace function public.wa_v3_rule_guard() returns trigger language plpgsql security definer set search_path = '' as $$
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
    if tm = 'before' and k.kind not in ('offer_expiry', 'doubt_session', 'calendar_event', 'content_released') then
      raise exception 'Only scheduled events can have "before" timing'; end if;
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

-- ── 4. Studio RPCs (calendar page, X6) ──────────────────────────────────────
create function public.admin_wa_calendar_save(p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_id uuid := nullif(p ->> 'id', '')::uuid;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  if char_length(trim(coalesce(p ->> 'title', ''))) not between 1 and 100 then raise exception 'Give the entry a title (up to 100 letters)'; end if;
  if nullif(p ->> 'starts_at', '') is null then raise exception 'Choose the date and time'; end if;
  if coalesce(p ->> 'kind', '') not in ('doubt_session', 'offer', 'content_release', 'custom') then raise exception 'Choose what kind of date this is'; end if;
  if p ->> 'kind' = 'offer' and nullif(p ->> 'school_id', '') is null then raise exception 'An offer belongs to a school: choose one'; end if;
  if v_id is null then
    insert into public.wa_calendar (kind, title, starts_at, ends_at, school_id, batch, notes)
    values (p ->> 'kind', trim(p ->> 'title'), (p ->> 'starts_at')::timestamptz, nullif(p ->> 'ends_at', '')::timestamptz,
      nullif(p ->> 'school_id', '')::uuid, nullif(p ->> 'batch', '')::smallint, left(coalesce(p ->> 'notes', ''), 500))
    returning id into v_id;
  else
    update public.wa_calendar set kind = p ->> 'kind', title = trim(p ->> 'title'), starts_at = (p ->> 'starts_at')::timestamptz,
      ends_at = nullif(p ->> 'ends_at', '')::timestamptz, school_id = nullif(p ->> 'school_id', '')::uuid,
      batch = nullif(p ->> 'batch', '')::smallint, notes = left(coalesce(p ->> 'notes', ''), 500), updated_at = now()
    where id = v_id;
    if not found then raise exception 'Unknown calendar entry'; end if;
  end if;
  return v_id;
end $$;

create function public.admin_wa_calendar_delete(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  delete from public.wa_calendar where id = p_id;
  if not found then raise exception 'Unknown calendar entry'; end if;
end $$;

-- Entries between two dates, with how many messages are queued / sent for each.
create function public.wa_calendar_list(p_from timestamptz default now() - interval '7 days', p_to timestamptz default now() + interval '60 days')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(c) || jsonb_build_object(
      'school', (select s.name from public.schools s where s.id = c.school_id),
      'queued', (select count(*) from public.message_queue q join public.wa_events e on e.id = q.event_id
                 where e.payload ->> 'calendar' = c.id::text and q.status = 'queued' and not q.test_send),
      'sent', (select count(*) from public.message_queue q join public.wa_events e on e.id = q.event_id
               where e.payload ->> 'calendar' = c.id::text and q.status = 'sent' and not q.test_send))
    order by c.starts_at), '[]')
    from public.wa_calendar c where c.starts_at between p_from and p_to);
end $$;

-- Payment attempts for the Studio (masked numbers).
create function public.wa_payment_attempts(p_status text default null, p_limit int default 100) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('order_id', a.order_id, 'status', a.status, 'via', a.via, 'amount_inr', a.amount_paise / 100.0,
      'coupon', a.coupon, 'reason', a.reason, 'phone', public.wa_mask(a.phone), 'student_id', a.student_id,
      'name', split_part(p.full_name, ' ', 1), 'created_at', a.created_at, 'updated_at', a.updated_at) order by a.created_at desc), '[]')
    from (select * from public.payment_attempts x where p_status is null or x.status = p_status
          order by x.created_at desc limit least(greatest(coalesce(p_limit, 100), 1), 500)) a
    left join public.profiles p on p.id = a.student_id);
end $$;

revoke all on function public.wa_payment_attempt(text, text, uuid, text, int, text, text, text), public.wa_payment_abandon_sweep(),
  public.wa_on_calendar() from public, anon, authenticated;
grant execute on function public.wa_payment_attempt(text, text, uuid, text, int, text, text, text) to service_role;
revoke all on function public.admin_wa_calendar_save(jsonb), public.admin_wa_calendar_delete(uuid),
  public.wa_calendar_list(timestamptz, timestamptz), public.wa_payment_attempts(text, int) from public, anon;
grant execute on function public.admin_wa_calendar_save(jsonb), public.admin_wa_calendar_delete(uuid),
  public.wa_calendar_list(timestamptz, timestamptz), public.wa_payment_attempts(text, int) to authenticated;
