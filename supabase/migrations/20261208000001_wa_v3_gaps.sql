-- WhatsApp v3 Studio gaps found while building the UI (X2–X5):
--   1. wa_v3_preview also returns the message filled in for the first match ("message").
--   2. admin_wa_v3_settings can change the weekly backstop (weekly_cap, 1–20).
--   3. wa_v3_rules adds today's counts (India time) from the why-log: sent_today, skipped_today.

create or replace function public.wa_v3_preview(p_key text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare res jsonb; r public.automation_rules; who record; t public.wa_templates; params jsonb; txt text;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  select * into r from public.automation_rules where key = p_key and engine = 'v3';
  if r.key is null then raise exception 'Unknown rule'; end if;
  select * into who from public.wa_v3_check(p_key) where reason is null order by name limit 1;
  if who.template_key is not null then
    select * into t from public.wa_templates where key = who.template_key;
    params := coalesce(public.wa_render_params(t, r.send_values, '[]', who.lead_id, who.student_id,
      public.wa_chapter_of(case when r.event_params ->> 'module' ~ '^[0-5]$' then (r.event_params ->> 'module')::smallint end)), '[]');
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
end $$;

create or replace function public.admin_wa_v3_settings(p jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  if p ? 'weekly_cap' and coalesce((p ->> 'weekly_cap')::int, 0) not between 1 and 20 then
    raise exception 'Weekly limit must be between 1 and 20';
  end if;
  update public.wa_settings set
    marketing_cap = coalesce((p ->> 'marketing_cap')::smallint, marketing_cap),
    utility_cap = coalesce((p ->> 'utility_cap')::smallint, utility_cap),
    weekly_cap = coalesce((p ->> 'weekly_cap')::smallint, weekly_cap),
    school_from = coalesce((p ->> 'school_from')::time, school_from),
    school_to = coalesce((p ->> 'school_to')::time, school_to),
    school_days = coalesce((select array_agg(x::smallint) from jsonb_array_elements_text(p -> 'school_days') x), school_days),
    workshop_status = coalesce(nullif(p ->> 'workshop_status', ''), workshop_status),
    callback_status = coalesce(nullif(p ->> 'callback_status', ''), callback_status);
end $$;

create or replace function public.wa_v3_rules(p_archived boolean default false) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare day0 timestamptz := date_trunc('day', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata';
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(r) || jsonb_build_object(
      'sent_7d', (select count(*) from public.message_queue q where q.rule_key = r.key and q.status = 'sent' and not q.test_send and q.sent_at > now() - interval '7 days'),
      'queued', (select count(*) from public.message_queue q where q.rule_key = r.key and q.status = 'queued' and not q.test_send),
      'last_sent', (select max(q.sent_at) from public.message_queue q where q.rule_key = r.key and q.status = 'sent' and not q.test_send),
      'sent_today', (select count(*) from public.wa_decisions d where d.rule_key = r.key and d.at >= day0 and d.outcome = 'sent'),
      'skipped_today', (select count(*) from public.wa_decisions d where d.rule_key = r.key and d.at >= day0 and d.outcome in ('skipped', 'cancelled')))
    order by r.archived_at nulls first, r.priority desc, r.title), '[]')
    from public.automation_rules r where r.engine = 'v3' and (p_archived or r.archived_at is null));
end $$;
