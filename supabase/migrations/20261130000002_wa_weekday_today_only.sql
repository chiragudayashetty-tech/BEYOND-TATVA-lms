-- Weekly module checks: only today's message is ever created. A missed day is skipped rather than sent late
-- together with today's (two reminders at once after a sender outage).
create or replace function public.custom_targets(r public.automation_rules)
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
    cross join generate_series(day_ist, day_ist, interval '1 day') d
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
revoke all on function public.custom_targets(public.automation_rules) from public, anon, authenticated;

-- A message handed to AiSensy whose result was never saved (crash or timeout) must not be sent again
-- 10 minutes later: mark it skipped with a clear reason instead of re-claiming it.
create or replace function public.automation_claim(p_limit int default 50)
returns table (id uuid, rule_key text, campaign text, phone text, name text, params jsonb, media_url text, tags text[], attributes jsonb)
language plpgsql security definer set search_path = '' as $$
begin
  update public.message_queue q set status = 'skipped', error = 'Expired'
  where q.status in ('queued', 'sending') and coalesce(q.due_at,q.created_at) < now() - make_interval(hours=>coalesce((select expiry_hours from public.automation_rules where key=q.rule_key),24));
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
$$;
