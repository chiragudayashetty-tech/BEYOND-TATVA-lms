-- Recurring rules: catch up a day that was missed completely.
-- The rule's time is the earliest start, not an exact time: if the engine did not run at all on the rule's day
-- (e.g. server down), the message goes out the next day instead of being dropped. One day back at most, and never
-- for a day before the rule was switched on. Builds on 20261212000008 (due = the slot).
create or replace function public.wa_v3_tick()
 returns integer
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare cfg public.wa_settings; r public.automation_rules; st public.wa_rule_state; e public.wa_events; k public.wa_event_kinds;
  n int := 0; top bigint; who record; due timestamptz; occ text; today date := (now() at time zone 'Asia/Kolkata')::date;
  v_mode text; slot timestamptz; quiet timestamptz; d date;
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
      for e in select * from public.wa_events where kind = r.event_kind and id > st.last_event and id <= top order by id loop
        if k.param = 'pct' and coalesce(e.value, 0) <> coalesce((r.event_params ->> 'pct')::numeric, 0) then continue; end if;
        if k.param = 'min' and coalesce(e.value, -1) < coalesce((r.event_params ->> 'value')::numeric, 0) then continue; end if;
        if k.param = 'max' and coalesce(e.value, 1e9) > coalesce((r.event_params ->> 'value')::numeric, 1e9) then continue; end if;
        if r.event_params ->> 'module' ~ '^[0-5]$' and e.module is distinct from (r.event_params ->> 'module')::smallint then continue; end if;
        due := e.occurred_at + case when v_mode = 'before' then -1 else 1 end * make_interval(mins => coalesce((r.timing ->> 'minutes')::int, 0));
        if due < now() - interval '3 days' then continue; end if;   -- never send something days late
        if v_mode = 'before' and due < now() - interval '1 hour' then continue; end if;   -- a reminder after its moment is useless
        if k.scope = 'person' then
          n := n + public.wa_v3_enqueue(r, e.id, coalesce(e.student_id, case when e.kind = 'payment_success' then
            (select pu.claimed_by from public.purchases pu where pu.id::text = e.ref) end), e.lead_id, e.module, due, null, e.phone);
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
        -- due = the slot itself (not now()), else wa_next_slot pushes it to the next day's slot.
        n := n + public.wa_v3_enqueue(r, null, who.student_id, who.lead_id, null, slot, occ);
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

revoke all on function public.wa_v3_tick() from public, anon, authenticated;
