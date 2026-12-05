-- In test mode a rule card showed nothing (0 waiting, empty why-log) because every count and the why-log left
-- test sends out. Test sends are now logged (reason starts "Test: ") and counted separately; real counts are unchanged.

create or replace function public.wa_log_queue() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and new.status is not distinct from old.status then return null; end if;
  if new.status in ('sent', 'failed', 'skipped') or tg_op = 'INSERT' then
    perform public.wa_decide(new.rule_key, new.id, new.event_id, new.student_id, new.lead_id, new.phone,
      case when new.status = 'sent' then 'sent' when new.status = 'failed' then 'failed'
           when new.status = 'skipped' and coalesce(new.error, '') like 'Cancelled:%' then 'cancelled'
           when new.status = 'skipped' then 'skipped' else 'queued' end,
      case when new.test_send then 'Test: ' else '' end ||
      case when new.status = 'sent' then 'Sent' || case when new.test_send then ' to your test number' else '' end
           when new.status = 'queued' then 'Queued for ' || to_char(coalesce(new.next_try, new.created_at) at time zone 'Asia/Kolkata', 'DD Mon HH24:MI') || ' IST'
           else coalesce(new.error, '') end);
  end if;
  return null;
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
      'test_queued', (select count(*) from public.message_queue q where q.rule_key = r.key and q.status in ('queued', 'sending') and q.test_send),
      'test_sent_7d', (select count(*) from public.message_queue q where q.rule_key = r.key and q.status = 'sent' and q.test_send and q.sent_at > now() - interval '7 days'),
      'sent_today', (select count(*) from public.wa_decisions d where d.rule_key = r.key and d.at >= day0 and d.outcome = 'sent' and d.reason not like 'Test:%'),
      'skipped_today', (select count(*) from public.wa_decisions d where d.rule_key = r.key and d.at >= day0 and d.outcome in ('skipped', 'cancelled') and d.reason not like 'Test:%'))
    order by r.archived_at nulls first, r.priority desc, r.title), '[]')
    from public.automation_rules r where r.engine = 'v3' and (p_archived or r.archived_at is null));
end $$;

-- Log test messages already waiting (queued before this change).
insert into public.wa_decisions (rule_key, queue_id, event_id, student_id, lead_id, phone, outcome, reason)
select q.rule_key, q.id, q.event_id, q.student_id, q.lead_id, q.phone, 'queued',
  'Test: Queued for ' || to_char(coalesce(q.next_try, q.created_at) at time zone 'Asia/Kolkata', 'DD Mon HH24:MI') || ' IST'
from public.message_queue q
where q.test_send and q.status = 'queued' and q.rule_key like 'v3_%'
  and not exists (select 1 from public.wa_decisions d where d.queue_id = q.id);
