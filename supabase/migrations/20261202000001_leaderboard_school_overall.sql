-- Leaderboard v2 (Chirag 2026-12-02): two boards, "My school" and "Overall", and only enrolled students take part.
--   • my_enrollment_status(): { enrolled } for the signed-in user (any course_access row = enrolled).
--   • leaderboard(p_scope 'school' | 'overall'): ranked rows { rank, display_name, school_name, xp, is_me }.
--     Only enrolled, real (not test, not duplicate) students with XP > 0. Hidden students are left out for others;
--     a hidden student still sees their own row. First name + last initial only. Top 200.
--     A student who is not enrolled gets no rows (the page shows the locked card).
-- xp_leaderboard() stays for the home and profile cards.

create or replace function public.my_enrollment_status() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('enrolled', exists (select 1 from public.course_access where student_id = (select auth.uid())));
$$;
revoke execute on function public.my_enrollment_status() from public, anon;
grant execute on function public.my_enrollment_status() to authenticated;

create or replace function public.leaderboard(p_scope text default 'overall')
returns table (rank bigint, display_name text, school_name text, xp int, is_me boolean)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_school uuid;
  v_by_school boolean := coalesce(p_scope, 'overall') = 'school';
begin
  if v_uid is null then raise exception 'Not signed in'; end if;
  if not exists (select 1 from public.course_access where student_id = v_uid) then return; end if;
  select p.school_id into v_school from public.profiles p where p.id = v_uid;
  if v_by_school and v_school is null then return; end if;

  return query
  with players as (
    select p.id, p.leaderboard_hidden as hidden, sc.name as school,
           initcap(split_part(trim(p.full_name), ' ', 1))
             || coalesce(' ' || upper(left(nullif(split_part(trim(p.full_name), ' ', 2), ''), 1)) || '.', '') as name,
           (public.student_xp(p.id) ->> 'total')::int as pts
    from public.profiles p
    left join public.schools sc on sc.id = p.school_id
    where p.role = 'student' and not p.is_test and p.duplicate_of is null
      and exists (select 1 from public.course_access ca where ca.student_id = p.id)
      and (not v_by_school or p.school_id = v_school)
  ), ranked as (
    select *, rank() over (order by pts desc) as rnk from players where pts > 0 and (not hidden or id = v_uid)
  )
  select r.rnk, r.name, r.school, r.pts, r.id = v_uid
  from ranked r
  where not r.hidden or r.id = v_uid
  order by r.rnk, r.name
  limit 200;
end;
$$;
revoke execute on function public.leaderboard(text) from public, anon;
grant execute on function public.leaderboard(text) to authenticated;
