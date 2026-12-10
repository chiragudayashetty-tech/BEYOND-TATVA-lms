-- Studio edits the leaderboard (Chirag 2026-12-10): admins can
--   • hide a student from / show a student on the board (the same flag the student sets in Profile), and
--   • give or take away bonus AI points with a reason (xp_adjustments). Bonus points count everywhere points do
--     (leaderboard, home card, WhatsApp fillers) via student_xp(); a student's total never goes below 0.
-- admin_leaderboard() gains a `bonus` column (return type changes, so it is dropped and re-created).

create table public.xp_adjustments (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles (id) on delete cascade,
  points int not null check (points <> 0 and points between -1000 and 1000),
  reason text not null check (char_length(trim(reason)) between 3 and 200),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);
create index xp_adjustments_student_idx on public.xp_adjustments (student_id);
create index xp_adjustments_created_by_idx on public.xp_adjustments (created_by);
alter table public.xp_adjustments enable row level security;
create policy xp_adjustments_admin_read on public.xp_adjustments for select to authenticated using (public.is_admin());
-- Writes only through the admin_* functions below.

create or replace function public.student_xp(p_student uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'checks', c.x, 'quizzes', q.x, 'modules', m.x, 'assignments', a.x, 'bonus', b.x,
    'total', greatest(0, c.x + q.x + m.x + a.x + b.x))
  from (select count(*)::int * 10 as x from public.checkpoint_answers where student_id = p_student and correct) c,
       (select coalesce(sum(x), 0)::int as x from (select round(10 * avg(t.score)) as x from public.quiz_attempts t
          where t.student_id = p_student group by t.quiz_id) s) q,
       (select count(*)::int * 100 as x from public.chapters ch
          where exists (select 1 from public.lessons l where l.chapter_id = ch.id)
            and not exists (select 1 from public.lessons l where l.chapter_id = ch.id and not exists (
                  select 1 from public.lesson_progress lp
                  where lp.lesson_id = l.id and lp.student_id = p_student and lp.completed_at is not null))) m,
       (select coalesce(sum(round(50.0 * least(greatest(s.marks, 0), a.max_marks) / a.max_marks)), 0)::int as x
          from public.assignment_submissions s join public.assignments a on a.id = s.assignment_id
          where s.student_id = p_student and s.status = 'graded' and s.marks is not null) a,
       (select coalesce(sum(points), 0)::int as x from public.xp_adjustments where student_id = p_student) b;
$$;
revoke execute on function public.student_xp(uuid) from public, anon, authenticated;  -- internal helper only

create or replace function public.admin_set_leaderboard_hidden(p_student uuid, p_hidden boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  update public.profiles set leaderboard_hidden = coalesce(p_hidden, false) where id = p_student and role = 'student';
  if not found then raise exception 'Student not found'; end if;
end;
$$;
revoke execute on function public.admin_set_leaderboard_hidden(uuid, boolean) from public, anon;
grant execute on function public.admin_set_leaderboard_hidden(uuid, boolean) to authenticated;

create or replace function public.admin_adjust_xp(p_student uuid, p_points int, p_reason text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  if not exists (select 1 from public.profiles where id = p_student and role = 'student') then raise exception 'Student not found'; end if;
  if p_points is null or p_points = 0 or p_points not between -1000 and 1000 then raise exception 'Points must be between -1000 and 1000, not 0'; end if;
  if char_length(trim(coalesce(p_reason, ''))) not between 3 and 200 then raise exception 'Write a short reason (3 to 200 characters)'; end if;
  insert into public.xp_adjustments (student_id, points, reason, created_by)
    values (p_student, p_points, trim(p_reason), (select auth.uid())) returning id into v_id;
  return v_id;
end;
$$;
revoke execute on function public.admin_adjust_xp(uuid, int, text) from public, anon;
grant execute on function public.admin_adjust_xp(uuid, int, text) to authenticated;

create or replace function public.admin_delete_xp_adjustment(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  delete from public.xp_adjustments where id = p_id;
  if not found then raise exception 'Adjustment not found'; end if;
end;
$$;
revoke execute on function public.admin_delete_xp_adjustment(uuid) from public, anon;
grant execute on function public.admin_delete_xp_adjustment(uuid) to authenticated;

drop function if exists public.admin_leaderboard(uuid, boolean);
create function public.admin_leaderboard(p_school uuid default null, p_include_all boolean default false)
returns table (
  student_id uuid, full_name text, display_name text, school_id uuid, school text, grade smallint, section text,
  checks int, quizzes int, modules int, assignments int, bonus int, xp int,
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
                when b.hid then 'Hidden' end as reason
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
         (r.x ->> 'checks')::int, (r.x ->> 'quizzes')::int, (r.x ->> 'modules')::int, (r.x ->> 'assignments')::int,
         (r.x ->> 'bonus')::int, r.pts,
         case when r.sid is null then null else r.srank end, r.orank, r.hid, r.enr, r.tst, r.reason
  from ranked r
  where (p_school is null or r.sid = p_school)
    and (p_include_all or (r.enr and not r.tst and r.pts > 0))
  order by r.orank nulls last, r.pts desc, r.fname;
end;
$$;
revoke execute on function public.admin_leaderboard(uuid, boolean) from public, anon;
grant execute on function public.admin_leaderboard(uuid, boolean) to authenticated;
