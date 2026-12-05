-- Pick the classes in a school race (Chirag 2026-12-05: "even 10th grade is there, I get to set the classes").
-- school_races.grades: the classes taking part (null = all, as before). Other classes are not counted, and
-- their students don't see the race card. admin_start_race takes p_grades; admin_races returns grades.

alter table public.school_races add column if not exists grades smallint[]
  check (grades is null or (cardinality(grades) > 0 and grades <@ '{8,9,10}'::smallint[]));

drop function if exists public.admin_races();
create function public.admin_races()
returns table (school_id uuid, school text, starts_at timestamptz, ends_at timestamptz, status text, grades smallint[])
language sql stable security definer set search_path = '' as $$
  select r.school_id, s.name, r.starts_at, r.ends_at,
         case when now() < r.starts_at then 'upcoming' when now() < r.ends_at then 'live' else 'ended' end, r.grades
  from public.school_races r join public.schools s on s.id = r.school_id
  where public.is_admin()
  order by r.ends_at desc;
$$;
revoke execute on function public.admin_races() from public, anon;
grant execute on function public.admin_races() to authenticated;

drop function if exists public.admin_start_race(uuid, timestamptz, int);
create function public.admin_start_race(p_school uuid, p_starts timestamptz, p_hours int, p_grades smallint[] default null)
returns void language plpgsql security definer set search_path = '' as $$
declare v_grades smallint[];
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = 'insufficient_privilege'; end if;
  if p_school is null or not exists (select 1 from public.schools where id = p_school) then raise exception 'Pick a school'; end if;
  if p_hours is null or p_hours < 1 or p_hours > 336 then raise exception 'A race lasts 1 hour to 14 days'; end if;
  select array_agg(distinct g order by g) into v_grades from unnest(p_grades) g where g is not null;
  if v_grades is not null and not v_grades <@ '{8,9,10}'::smallint[] then raise exception 'Classes are 8, 9 and 10'; end if;
  if p_grades is not null and v_grades is null then raise exception 'Pick at least one class'; end if;
  if v_grades = '{8,9,10}'::smallint[] then v_grades := null; end if; -- all classes
  insert into public.school_races (school_id, starts_at, ends_at, grades)
  values (p_school, coalesce(p_starts, now()), coalesce(p_starts, now()) + make_interval(hours => p_hours), v_grades)
  on conflict (school_id) do update set starts_at = excluded.starts_at, ends_at = excluded.ends_at, grades = excluded.grades;
end;
$$;
revoke execute on function public.admin_start_race(uuid, timestamptz, int, smallint[]) from public, anon;
grant execute on function public.admin_start_race(uuid, timestamptz, int, smallint[]) to authenticated;

create or replace function public.school_race() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v public.profiles; r public.school_races; v_watched text[]; v_enrolled text[]; v_school text;
begin
  select * into v from public.profiles where id = (select auth.uid());
  if v.school_id is null then return null; end if;
  select * into r from public.school_races where school_id = v.school_id and now() >= starts_at and now() < ends_at + interval '3 days';
  if not found then return null; end if;
  -- Only the classes in the race see it (null = every class).
  if r.grades is not null and (v.grade is null or not v.grade = any(r.grades)) then return null; end if;
  select name into v_school from public.schools where id = r.school_id;

  select coalesce(array_agg(k order by n desc, t, k), '{}') into v_watched from (
    select 'Class ' || p.grade || case when r.by_section then coalesce(' ' || p.section, '') else '' end k, count(distinct p.id) n, max(lp.completed_at) t
    from public.profiles p
    join public.lesson_progress lp on lp.student_id = p.id and lp.completed_at >= r.starts_at and lp.completed_at < r.ends_at
    join public.lessons l on l.id = lp.lesson_id
    join public.chapters c on c.id = l.chapter_id and c.position = 0
    where p.school_id = r.school_id and p.role = 'student' and p.grade is not null and (r.grades is null or p.grade = any(r.grades)) and not p.is_test and p.duplicate_of is null
    group by 1 order by n desc, t, k limit 3) x;

  select coalesce(array_agg(k order by n desc, t, k), '{}') into v_enrolled from (
    select 'Class ' || p.grade || case when r.by_section then coalesce(' ' || p.section, '') else '' end k, count(distinct p.id) n, max(a.granted_at) t
    from public.profiles p
    join public.course_access a on a.student_id = p.id and a.granted_at >= r.starts_at and a.granted_at < r.ends_at
      and not coalesce(a.unlock_all, false)
    where p.school_id = r.school_id and p.role = 'student' and p.grade is not null and (r.grades is null or p.grade = any(r.grades)) and not p.is_test and p.duplicate_of is null
    group by 1 order by n desc, t, k limit 3) x;

  return jsonb_build_object('ends_at', r.ends_at, 'ended', now() >= r.ends_at, 'school', v_school,
    'watched', v_watched[1], 'enrolled', v_enrolled[1],
    'watched_top', to_jsonb(v_watched), 'enrolled_top', to_jsonb(v_enrolled),
    'my_class', case when v.grade is not null then 'Class ' || v.grade || case when r.by_section then coalesce(' ' || v.section, '') else '' end end,
    'by_section', r.by_section, 'section', case when r.by_section then v.section end,
    'student', v.role = 'student' and r.by_section);
end;
$$;
revoke execute on function public.school_race() from public, anon;
grant execute on function public.school_race() to authenticated;
