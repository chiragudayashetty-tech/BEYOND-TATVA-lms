-- "What goes out next" (Chirag, 2026-12-06): wa_upcoming(p_hours) lists, for the next p_hours (1–48, default 12):
--   queued: messages already waiting, with their send time and the latest delay reason;
--   scheduled: once / daily / weekly / monthly rules due in the window, with how many people would get them now.
-- Event rules (payment, login…) can't be predicted; they appear under queued once their event happens. Admins only.
create or replace function public.wa_upcoming(p_hours int default 12) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare h int := least(greatest(coalesce(p_hours, 12), 1), 48); until timestamptz; r record; st public.wa_rule_state;
  v_mode text; d date; slot timestamptz; sched jsonb := '[]'; n int; today date := (now() at time zone 'Asia/Kolkata')::date;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  until := now() + make_interval(hours => h);
  for r in select * from public.automation_rules where engine = 'v3' and mode <> 'off' and archived_at is null and template_key is not null
           and coalesce(timing ->> 'mode', '') in ('once', 'daily', 'weekly', 'monthly') loop
    v_mode := r.timing ->> 'mode';
    select * into st from public.wa_rule_state where rule_key = r.key;
    slot := null;
    if v_mode = 'once' then
      slot := (r.timing ->> 'at')::timestamptz;
      if st.last_occ = 'once' then slot := null; end if;
    else
      for i in 0..2 loop
        d := today + i;
        if v_mode = 'weekly' and not extract(isodow from d)::smallint = any (coalesce(r.days, array[1]::smallint[])) then continue; end if;
        if v_mode = 'monthly' and extract(day from d) <> coalesce((r.timing ->> 'day')::int, 1) then continue; end if;
        if st.last_occ = to_char(d, 'YYYYMMDD') then continue; end if;
        slot := (d + coalesce(r.at_time, '09:00')) at time zone 'Asia/Kolkata';
        if slot >= now() - interval '5 minutes' then exit; end if;
        slot := null;
      end loop;
    end if;
    if slot is null or slot > until or slot < now() - interval '5 minutes' then continue; end if;
    select count(*) into n from public.wa_v3_check(r.key) c where c.reason is null;
    sched := sched || jsonb_build_object('rule_key', r.key, 'rule', r.title, 'at', slot, 'mode', v_mode, 'people', n,
      'template', (select w.title from public.wa_templates w where w.key = r.template_key),
      'category', (select w.category from public.wa_templates w where w.key = r.template_key), 'recipient', r.recipient);
  end loop;
  return jsonb_build_object('hours', h, 'until', until,
    'scheduled', (select coalesce(jsonb_agg(x order by x ->> 'at'), '[]') from jsonb_array_elements(sched) x),
    'queued', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'rule_key', q.rule_key, 'rule', ar.title,
        'at', coalesce(q.next_try, q.due_at, q.created_at), 'name', split_part(coalesce(q.name, ''), ' ', 1), 'phone', public.wa_mask(q.phone),
        'template', w.title, 'category', w.category, 'test', q.test_send,
        'reason', (select dd.reason from public.wa_decisions dd where dd.queue_id = q.id and dd.outcome = 'delayed' order by dd.id desc limit 1))
        order by coalesce(q.next_try, q.due_at, q.created_at)), '[]')
      from (select * from public.message_queue x where x.status in ('queued', 'sending')
            and coalesce(x.next_try, x.due_at, x.created_at) <= until order by coalesce(x.next_try, x.due_at, x.created_at) limit 200) q
      left join public.automation_rules ar on ar.key = q.rule_key
      left join lateral (select t.title, t.category from public.wa_templates t where t.key = q.template_key limit 1) w on true));
end $$;
revoke all on function public.wa_upcoming(int) from public, anon;
grant execute on function public.wa_upcoming(int) to authenticated;
