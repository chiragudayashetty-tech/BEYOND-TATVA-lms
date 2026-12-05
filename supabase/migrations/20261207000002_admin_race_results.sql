-- Race results for admins (Chirag 2026-12-05: "show the race results to live in admin").
-- Students only see the top-3 class names; admins see every class with counts, live while the race runs.
-- Same rules as school_race(): only race classes, no test or duplicate accounts, Module 0 lessons
-- completed and paid access granted inside the race window.

create or replace function public.admin_race_results()
returns table (school_id uuid, class text, students bigint, watched bigint, enrolled bigint)
language sql stable security definer set search_path = '' as $$
  select r.school_id,
         'Class ' || p.grade || case when r.by_section then coalesce(' ' || p.section, '') else '' end,
         count(*),
         count(*) filter (where exists (
           select 1 from public.lesson_progress lp
           join public.lessons l on l.id = lp.lesson_id
           join public.chapters c on c.id = l.chapter_id and c.position = 0
           where lp.student_id = p.id and lp.completed_at >= r.starts_at and lp.completed_at < r.ends_at)),
         count(*) filter (where exists (
           select 1 from public.course_access a
           where a.student_id = p.id and a.granted_at >= r.starts_at and a.granted_at < r.ends_at
             and not coalesce(a.unlock_all, false)))
  from public.school_races r
  join public.profiles p on p.school_id = r.school_id and p.role = 'student' and p.grade is not null
    and (r.grades is null or p.grade = any(r.grades)) and not p.is_test and p.duplicate_of is null
  where public.is_admin()
  group by r.school_id, 2
  order by r.school_id, 4 desc, 5 desc, 2;
$$;
revoke execute on function public.admin_race_results() from public, anon;
grant execute on function public.admin_race_results() to authenticated;
