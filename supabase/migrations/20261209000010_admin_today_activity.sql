-- Studio → Today: what students actually did since p_since (the start of today, IST). Test accounts left out.
--   signups: new student accounts · sign_ins: students who signed in · active: students with screen time
--   modules: per module, students who watched, minutes, lessons finished · quizzes: per quiz, tries, passes, students
--   paid: payments recorded · people: the latest 30 students who did something, with what they did
create or replace function public.admin_today_activity(p_since timestamptz)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  with st as (select id, full_name, grade from public.profiles where role = 'student' and not coalesce(is_test, false)),
  lp as (
    select lp.student_id, lp.lesson_id, lp.seconds_watched, lp.completed_at, l.chapter_id, ch.title, ch.position
    from public.lesson_progress lp join st on st.id = lp.student_id
    join public.lessons l on l.id = lp.lesson_id join public.chapters ch on ch.id = l.chapter_id
    where lp.updated_at >= p_since),
  qa as (
    select a.student_id, a.passed, a.score, a.total, q.title, ch.position
    from public.quiz_attempts a join st on st.id = a.student_id
    join public.quizzes q on q.id = a.quiz_id join public.chapters ch on ch.id = q.chapter_id
    where a.created_at >= p_since),
  ins as (select u.id from auth.users u join st on st.id = u.id where u.last_sign_in_at >= p_since),
  act as (select distinct s.user_id from public.activity_sessions s join st on st.id = s.user_id where s.last_seen_at >= p_since),
  who as (
    select st.id, st.full_name, st.grade,
      exists (select 1 from public.profiles p where p.id = st.id and p.created_at >= p_since) as new,
      st.id in (select id from ins) as signed_in,
      (select string_agg(distinct x.title, ', ') from lp x where x.student_id = st.id) as watched,
      (select count(*) from lp x where x.student_id = st.id and x.completed_at >= p_since) as finished,
      (select string_agg(x.title || case when x.passed then ' ✓' else ' ✗' end, ', ') from qa x where x.student_id = st.id) as quizzes,
      greatest((select max(s.last_seen_at) from public.activity_sessions s where s.user_id = st.id),
               (select max(u.last_sign_in_at) from auth.users u where u.id = st.id)) as last_at
    from st
    where st.id in (select student_id from lp union select student_id from qa union select id from ins union select user_id from act)
       or exists (select 1 from public.profiles p where p.id = st.id and p.created_at >= p_since))
  select jsonb_build_object(
    'signups', (select count(*) from public.profiles p join st on st.id = p.id where p.created_at >= p_since),
    'sign_ins', (select count(*) from ins),
    'active', (select count(*) from act),
    'paid', (select count(*) from public.purchases where created_at >= p_since and status in ('pending', 'claimed')),
    'modules', coalesce((select jsonb_agg(m order by m.position) from (
        select title, position, count(distinct student_id) as students, (sum(seconds_watched) / 60)::int as minutes,
               count(*) filter (where completed_at >= p_since) as finished
        from lp group by chapter_id, title, position) m), '[]'),
    'quizzes', coalesce((select jsonb_agg(q order by q.position) from (
        select title, position, count(*) as tries, count(*) filter (where passed) as passed, count(distinct student_id) as students
        from qa group by title, position) q), '[]'),
    'people', coalesce((select jsonb_agg(w) from (select * from who order by last_at desc nulls last limit 30) w), '[]')
  ) into v;
  return v;
end;
$$;
revoke execute on function public.admin_today_activity(timestamptz) from public, anon;
grant execute on function public.admin_today_activity(timestamptz) to authenticated;
