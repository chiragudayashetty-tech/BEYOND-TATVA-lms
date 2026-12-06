-- Fix (Chirag, 2026-12-06): "Days since first login", "Days since last login" and the "no login for X days" timing
-- read activity_sessions, which is never filled (students sign in by OTP). They now read the real sign-in record:
-- last = auth.users.last_sign_in_at (or a later login event), first = the earliest login event (or the last sign-in).
create or replace function public.wa_login_at(p_student uuid, p_first boolean) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select case when p_first then
    coalesce((select min(e.occurred_at) from public.wa_events e where e.student_id = p_student and e.kind in ('login_first', 'login')),
             (select u.last_sign_in_at from auth.users u where u.id = p_student))
  else
    nullif(greatest((select u.last_sign_in_at from auth.users u where u.id = p_student),
             (select max(e.occurred_at) from public.wa_events e where e.student_id = p_student and e.kind in ('login_first', 'login')),
             '-infinity'::timestamptz), '-infinity'::timestamptz)
  end
$$;
revoke all on function public.wa_login_at(uuid, boolean) from public, anon, authenticated;

do $$
declare d text;
begin
  d := pg_get_functiondef('public.wa_field_value'::regproc);
  if position('(select min(s.started_at) from public.activity_sessions s where s.user_id = p.id)' in d) = 0
     or position('(select max(s.started_at) from public.activity_sessions s where s.user_id = p.id)' in d) = 0 then
    raise exception 'wa_field_value: pattern not found'; end if;
  d := replace(d, '(select min(s.started_at) from public.activity_sessions s where s.user_id = p.id)', 'public.wa_login_at(p.id, true)');
  execute replace(d, '(select max(s.started_at) from public.activity_sessions s where s.user_id = p.id)', 'public.wa_login_at(p.id, false)');

  d := pg_get_functiondef('public.wa_v3_tick'::regproc);
  if position('(select max(s.started_at) from public.activity_sessions s where s.user_id = who.student_id)' in d) = 0 then
    raise exception 'wa_v3_tick: pattern not found'; end if;
  execute replace(d, '(select max(s.started_at) from public.activity_sessions s where s.user_id = who.student_id)',
                     'public.wa_login_at(who.student_id, false)');
end $$;
