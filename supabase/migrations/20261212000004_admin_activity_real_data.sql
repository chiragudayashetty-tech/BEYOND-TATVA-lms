-- Fix (Chirag "fix all bugs", 2026-12-06): activity_sessions is never written (nothing in the app records screen time),
-- so Studio → Today showed 0 active students and the dashboard showed 0 watch minutes. They now use real data:
--   Today "active" = students who watched a video or tried a quiz since p_since; last seen = latest sign-in or video.
--   Dashboard "watch_minutes_7d" = video time on lessons watched in the last 7 days (lesson_progress.seconds_watched).
do $$
declare d text;
begin
  d := pg_get_functiondef('public.admin_today_activity(timestamptz)'::regprocedure);
  if position('act as (select distinct s.user_id from public.activity_sessions s join st on st.id = s.user_id where s.last_seen_at >= p_since)' in d) = 0
     or position('(select max(s.last_seen_at) from public.activity_sessions s where s.user_id = st.id)' in d) = 0 then
    raise exception 'admin_today_activity: pattern not found'; end if;
  d := replace(d, 'act as (select distinct s.user_id from public.activity_sessions s join st on st.id = s.user_id where s.last_seen_at >= p_since)',
                  'act as (select student_id as user_id from lp union select student_id from qa)');
  execute replace(d, '(select max(s.last_seen_at) from public.activity_sessions s where s.user_id = st.id)',
                     '(select max(x.updated_at) from public.lesson_progress x where x.student_id = st.id)');

  d := pg_get_functiondef('public.admin_stats'::regproc);
  if position($q$(select coalesce(sum(seconds), 0) / 60 from public.activity_sessions where started_at > now() - interval '7 days')$q$ in d) = 0 then
    raise exception 'admin_stats: pattern not found'; end if;
  execute replace(d, $q$(select coalesce(sum(seconds), 0) / 60 from public.activity_sessions where started_at > now() - interval '7 days')$q$,
                     $q$(select coalesce(sum(seconds_watched), 0) / 60 from public.lesson_progress where updated_at > now() - interval '7 days')$q$);
end $$;
