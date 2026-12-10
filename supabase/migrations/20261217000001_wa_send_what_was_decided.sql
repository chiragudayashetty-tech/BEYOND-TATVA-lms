-- WhatsApp audit fixes (2026-12-10 audit, items 1, 4, 6 and 7).
--
-- 1. Final outbound payload. wa_dispatch can switch a queued report to its sibling (0% → 95%) and re-fills price,
--    progress and payment values just before sending, but it returned only {phone, test}: the sender then sent the
--    campaign, values and media it had claimed earlier. wa_dispatch now also returns the final campaign, values,
--    media and template of the row, read after every decision, so what goes to AiSensy is what the database decided.
-- 4. Audience preview = audience at send time. The Studio count (wa_audience_sample / wa_audience_count) used the
--    old matcher (custom_targets); v3 rules decide with wa_in_audience. The preview now uses the v3 path
--    (wa_universe → wa_in_audience → wa_recipients), so draft preview, saved audience and rule evaluation agree.
-- 6. Forecast: wa_upcoming listed only the next time of each rule; it now lists every time in the window
--    (a daily 9 am rule seen at 8 am shows today and tomorrow).
-- 7. Queue visibility: the queued list was the 200 oldest rows, so an overdue backlog hid messages due soon. Overdue
--    and upcoming rows are now capped separately (100 each) and the totals + a "truncated" flag are returned.

-- ── 1. wa_dispatch returns what will be sent ──
alter function public.wa_dispatch(uuid) rename to wa_dispatch_decide;
revoke all on function public.wa_dispatch_decide(uuid) from public, anon, authenticated;

create function public.wa_dispatch(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare res jsonb; q public.message_queue;
begin
  res := public.wa_dispatch_decide(p_id);
  if res is null or res ->> 'phone' is null then return res; end if;
  select * into q from public.message_queue where id = p_id;
  return res || jsonb_build_object(
    'rule_key', q.rule_key,
    'template_key', q.template_key,
    'campaign', coalesce((select t.campaign from public.wa_templates t where t.key = q.template_key),
                         (select t.campaign from public.automation_rules r join public.wa_templates t on t.key = r.template_key where r.key = q.rule_key),
                         (select r.campaign from public.automation_rules r where r.key = q.rule_key)),
    'params', coalesce(q.params, '[]'::jsonb),
    'media_url', q.media_url);
end $$;
revoke all on function public.wa_dispatch(uuid) from public, anon, authenticated;
grant execute on function public.wa_dispatch(uuid) to service_role;

-- ── 4. Audience preview with the send-time matcher ──
-- Same answer shape as before ({count, sample}) plus students/leads, counted per WhatsApp number like a send.
create or replace function public.wa_audience_people(p_segment uuid)
returns table (phone text, name text, student_id uuid, lead_id uuid)
language plpgsql stable security definer set search_path = '' as $$
declare seg public.wa_segments; r public.automation_rules;
begin
  select * into strict seg from public.wa_segments where id = p_segment;
  r.key := 'audience_preview'; r.engine := 'v3'; r.recipient := seg.recipient; r.segment_id := seg.id;
  return query
    select distinct on (rc.phone) rc.phone, split_part(coalesce(rc.name, ''), ' ', 1), u.student_id, u.lead_id
    from public.wa_universe() u
    cross join lateral public.wa_recipients(r, u.student_id, u.lead_id) rc
    where public.wa_in_audience(seg.id, u.student_id, u.lead_id)
      and rc.phone is not null and not public.automation_dnc(rc.phone)
    order by rc.phone, u.student_id nulls last;
end $$;
revoke all on function public.wa_audience_people(uuid) from public, anon, authenticated;

create or replace function public.wa_audience_sample(p_segment uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  select jsonb_build_object('count', count(*),
      'students', count(distinct x.student_id), 'leads', count(*) filter (where x.student_id is null),
      'sample', (select jsonb_agg(s.name) from (select y.name from public.wa_audience_people(p_segment) y order by y.name limit 5) s))
    into result from public.wa_audience_people(p_segment) x;
  return result;
end $$;
revoke all on function public.wa_audience_sample(uuid) from public, anon;
grant execute on function public.wa_audience_sample(uuid) to authenticated;

-- ── 6 + 7. Forecast every time in the window; queue list that cannot hide upcoming sends ──
create or replace function public.wa_upcoming(p_hours int default 12) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare h int := least(greatest(coalesce(p_hours, 12), 1), 48); until timestamptz; r record; st public.wa_rule_state;
  v_mode text; d date; slot timestamptz; slots timestamptz[]; sched jsonb := '[]'; n int;
  today date := (now() at time zone 'Asia/Kolkata')::date; cap constant int := 100;
  n_over int; n_next int;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  until := now() + make_interval(hours => h);
  for r in select * from public.automation_rules where engine = 'v3' and mode <> 'off' and archived_at is null and template_key is not null
           and coalesce(timing ->> 'mode', '') in ('once', 'daily', 'weekly', 'monthly') loop
    v_mode := r.timing ->> 'mode';
    select * into st from public.wa_rule_state where rule_key = r.key;
    slots := '{}';
    if v_mode = 'once' then
      slot := (r.timing ->> 'at')::timestamptz;
      if st.last_occ is distinct from 'once' and slot is not null then slots := array[slot]; end if;
    else
      for i in 0..3 loop   -- 48 h can touch 3 India-time dates; one extra day is harmless
        d := today + i;
        if v_mode = 'weekly' and not extract(isodow from d)::smallint = any (coalesce(r.days, array[1]::smallint[])) then continue; end if;
        if v_mode = 'monthly' and extract(day from d) <> coalesce((r.timing ->> 'day')::int, 1) then continue; end if;
        if st.last_occ = to_char(d, 'YYYYMMDD') then continue; end if;   -- already ran for that date
        slots := slots || ((d + coalesce(r.at_time, '09:00')) at time zone 'Asia/Kolkata');
      end loop;
    end if;
    n := null;
    foreach slot in array slots loop
      if slot > until or slot < now() - interval '5 minutes' then continue; end if;
      if n is null then select count(*) into n from public.wa_v3_check(r.key) c where c.reason is null; end if;
      sched := sched || jsonb_build_object('rule_key', r.key, 'rule', r.title, 'at', slot, 'mode', v_mode, 'people', n, 'forecast', true,
        'template', (select w.title from public.wa_templates w where w.key = r.template_key),
        'category', (select w.category from public.wa_templates w where w.key = r.template_key), 'recipient', r.recipient);
    end loop;
  end loop;

  select count(*) filter (where coalesce(x.next_try, x.due_at, x.created_at) < now()),
         count(*) filter (where coalesce(x.next_try, x.due_at, x.created_at) >= now())
    into n_over, n_next
    from public.message_queue x where x.status in ('queued', 'sending') and coalesce(x.next_try, x.due_at, x.created_at) <= until;

  return jsonb_build_object('hours', h, 'until', until,
    'scheduled', (select coalesce(jsonb_agg(x order by x ->> 'at'), '[]') from jsonb_array_elements(sched) x),
    'overdue_total', n_over, 'upcoming_total', n_next,
    'truncated', n_over > cap or n_next > cap, 'shown_per_group', cap,
    'queued', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'rule_key', q.rule_key, 'rule', ar.title,
        'at', q.at, 'overdue', q.at < now(), 'name', split_part(coalesce(q.name, ''), ' ', 1), 'phone', public.wa_mask(q.phone),
        'template', w.title, 'category', w.category, 'test', q.test_send,
        'reason', (select dd.reason from public.wa_decisions dd where dd.queue_id = q.id and dd.outcome = 'delayed' order by dd.id desc limit 1))
        order by q.at), '[]')
      from (
        (select x.*, coalesce(x.next_try, x.due_at, x.created_at) as at from public.message_queue x
          where x.status in ('queued', 'sending') and coalesce(x.next_try, x.due_at, x.created_at) < now()
          order by coalesce(x.next_try, x.due_at, x.created_at) limit cap)
        union all
        (select x.*, coalesce(x.next_try, x.due_at, x.created_at) as at from public.message_queue x
          where x.status in ('queued', 'sending') and coalesce(x.next_try, x.due_at, x.created_at) >= now()
            and coalesce(x.next_try, x.due_at, x.created_at) <= until
          order by coalesce(x.next_try, x.due_at, x.created_at) limit cap)
      ) q
      left join public.automation_rules ar on ar.key = q.rule_key
      left join lateral (select t.title, t.category from public.wa_templates t where t.key = q.template_key limit 1) w on true));
end $$;
revoke all on function public.wa_upcoming(int) from public, anon;
grant execute on function public.wa_upcoming(int) to authenticated;
