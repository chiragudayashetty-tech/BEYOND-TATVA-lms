-- Studio → Analytics → Leaderboard (Chirag 2026-12-10): the leaderboard in detail for admins.
-- admin_leaderboard(p_school, p_include_all) returns every student with their real name, school, grade,
-- AI points split by source, and the two ranks students see ("My school" and "Overall").
--   • Ranks follow public.leaderboard(): enrolled, real (not test, not duplicate) students with XP > 0 who did not
--     hide themselves. Anyone off the board (hidden, not enrolled, test, 0 XP) gets null ranks and an off_board reason.
--   • p_school null = all schools. p_include_all false = only students on the board or hidden from it (enrolled, real, XP > 0).
--   • Admins only (public.is_admin()). Duplicate logins are always left out.
create or replace function public.admin_leaderboard(p_school uuid default null, p_include_all boolean default false)
returns table (
  student_id uuid, full_name text, display_name text, school_id uuid, school text, grade smallint, section text,
  checks int, quizzes int, modules int, assignments int, xp int,
  school_rank bigint, overall_rank bigint, hidden boolean, enrolled boolean, is_test boolean, off_board text
)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  return query
  with base as (
    select p.id, p.full_name as fname, p.school_id as sid, sc.name as sname, p.grade as g, p.section as sec,
           p.leaderboard_hidden as hid, p.is_test as tst,
           exists (select 1 from public.course_access ca where ca.student_id = p.id) as enr,
           public.student_xp(p.id) as x
    from public.profiles p
    left join public.schools sc on sc.id = p.school_id
    where p.role = 'student' and p.duplicate_of is null
  ), scored as (
    select b.*, (b.x ->> 'total')::int as pts,
           case when b.tst then 'Test account'
                when not b.enr then 'Not enrolled'
                when (b.x ->> 'total')::int <= 0 then 'No AI points yet'
                when b.hid then 'Hidden by student' end as reason
    from base b
  ), ranked as (
    select s.*,
           case when s.reason is null then rank() over (partition by (s.reason is null), s.sid order by s.pts desc) end as srank,
           case when s.reason is null then rank() over (partition by (s.reason is null) order by s.pts desc) end as orank
    from scored s
  )
  select r.id, r.fname,
         initcap(split_part(trim(r.fname), ' ', 1))
           || coalesce(' ' || upper(left(nullif(split_part(trim(r.fname), ' ', 2), ''), 1)) || '.', ''),
         r.sid, r.sname, r.g, r.sec,
         (r.x ->> 'checks')::int, (r.x ->> 'quizzes')::int, (r.x ->> 'modules')::int, (r.x ->> 'assignments')::int, r.pts,
         case when r.sid is null then null else r.srank end, r.orank, r.hid, r.enr, r.tst, r.reason
  from ranked r
  where (p_school is null or r.sid = p_school)
    and (p_include_all or (r.enr and not r.tst and r.pts > 0))
  order by r.orank nulls last, r.pts desc, r.fname;
end;
$$;
revoke execute on function public.admin_leaderboard(uuid, boolean) from public, anon;
grant execute on function public.admin_leaderboard(uuid, boolean) to authenticated;
