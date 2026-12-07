-- Daily / weekly / monthly / once / check rules sent a day late.
-- wa_v3_tick fires such a rule at its slot (e.g. 09:00 IST) and queued each message with due = now(), a split
-- second after 09:00. wa_v3_enqueue then asks wa_next_slot for the first 09:00 at or after that moment, which is
-- tomorrow's. Seen live 2026-12-07: three weekly 09:00 parent rules queued for 08 Dec 09:00.
-- Fix: queue with the rule's own slot as the due time, so wa_next_slot resolves to today and the next sender run
-- sends it. A late catch-up run the same day (engine down at 09:00) now sends that day instead of the next.
create or replace function public.wa_v3_tick()
 returns integer
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare cfg public.wa_settings; r public.automation_rules; st public.wa_rule_state; e public.wa_events; k public.wa_event_kinds;
  n int := 0; top bigint; who record; due timestamptz; occ text; today date := (now() at time zone 'Asia/Kolkata')::date;
  v_mode text; slot timestamptz; quiet timestamptz;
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
