-- WhatsApp v3: funnel map for the Studio "Funnel" tab.
-- wa_v3_funnel() returns the student journey as stages, each with how many people reached it and the
-- (non-archived) v3 rules that act at that stage, so the UI can draw people → messages at a glance.
-- Counts are totals of real people (test and duplicate accounts left out), no names or numbers.

create function public.wa_v3_stage_of(p_kind text) returns text language sql immutable set search_path = '' as $$
  select case
    when p_kind in ('workshop_completed', 'callback_requested', 'offer_expiry') then 'lead'
    when p_kind in ('account_created', 'login_first', 'login', 'enrolled') then 'account'
    when p_kind in ('module_unlocked', 'module_started', 'video_progress', 'video_completed', 'quiz_passed', 'quiz_failed',
                    'assignment_submitted', 'assignment_reviewed', 'module_completed', 'modules_completed',
                    'points_reached', 'rank_reached', 'streak_reached') then 'learning'
    when p_kind in ('payment_initiated', 'payment_failed', 'payment_abandoned') then 'payment'
    when p_kind in ('payment_success', 'paid_access') then 'paid'
    when p_kind in ('course_completed', 'certificate_issued') then 'completed'
    else 'other' end
$$;

create function public.wa_v3_funnel() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare n_people int; n_acc int; n_learn int; n_pay int; n_paid int; n_done int; rules jsonb;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  select count(*) into n_people from public.wa_universe();
  select count(*) into n_acc from public.profiles p where p.role = 'student' and not p.is_test and p.duplicate_of is null;
  select count(distinct lp.student_id) into n_learn from public.lesson_progress lp
    join public.profiles p on p.id = lp.student_id and p.role = 'student' and not p.is_test and p.duplicate_of is null;
  select count(distinct coalesce(a.student_id::text, a.phone, a.order_id)) into n_pay from public.payment_attempts a;
  select count(distinct coalesce(b.claimed_by::text, b.phone)) into n_paid from public.purchases b where b.status in ('pending', 'claimed');
  select count(distinct e.student_id) into n_done from public.wa_events e where e.kind = 'course_completed';
  select coalesce(jsonb_object_agg(stage, list), '{}') into rules from (
    select public.wa_v3_stage_of(r.event_kind) stage, jsonb_agg(jsonb_build_object(
        'key', r.key, 'title', r.title, 'mode', r.mode, 'event_kind', r.event_kind, 'event_label', k.label,
        'timing', r.timing, 'recipient', r.recipient, 'purpose', r.purpose, 'template_key', r.template_key,
        'sent_7d', (select count(*) from public.message_queue q where q.rule_key = r.key and q.status = 'sent' and not q.test_send and q.sent_at > now() - interval '7 days'))
      order by (r.timing ->> 'minutes')::int nulls last, r.priority desc, r.title) list
    from public.automation_rules r left join public.wa_event_kinds k on k.kind = r.event_kind
    where r.engine = 'v3' and r.archived_at is null group by 1) s;
  return jsonb_build_object('stages', jsonb_build_array(
      jsonb_build_object('key', 'lead', 'label', 'Leads and students', 'people', n_people, 'rules', coalesce(rules -> 'lead', '[]')),
      jsonb_build_object('key', 'account', 'label', 'Created an account', 'people', n_acc, 'rules', coalesce(rules -> 'account', '[]')),
      jsonb_build_object('key', 'learning', 'label', 'Started learning', 'people', n_learn, 'rules', coalesce(rules -> 'learning', '[]')),
      jsonb_build_object('key', 'payment', 'label', 'Started a payment', 'people', n_pay, 'rules', coalesce(rules -> 'payment', '[]')),
      jsonb_build_object('key', 'paid', 'label', 'Paid', 'people', n_paid, 'rules', coalesce(rules -> 'paid', '[]')),
      jsonb_build_object('key', 'completed', 'label', 'Finished the course', 'people', n_done, 'rules', coalesce(rules -> 'completed', '[]'))),
    'other', coalesce(rules -> 'other', '[]'));
end $$;

revoke all on function public.wa_v3_stage_of(text) from public, anon, authenticated;
revoke all on function public.wa_v3_funnel() from public, anon;
grant execute on function public.wa_v3_funnel() to authenticated;
