-- Durga workshop controls (2026-12-04, Chirag):
--   1. schools.signup_order: Studio picks which schools come first in the sign-up list (lower = higher;
--      empty = after the ordered ones, A–Z). public_signup_schools() gives the website the same list (names only).
--   2. school_module_weeks: per-school module order. A school batch can shuffle modules (week 1–5 per module);
--      chapter_release_for() uses it before chapters.batch_week. admin_set_school_module_week() sets/clears it.
--   3. xp_leaderboard(): only students with course access (or admins) get the board; others get null.

-- 1. Sign-up order
alter table public.schools add column if not exists signup_order int;

drop function if exists public.signup_schools();
create function public.signup_schools() returns table (id uuid, name text, has_keys boolean)
language sql stable security definer set search_path = '' as $$
  select s.id, s.name,
         exists (select 1 from public.access_keys k where k.school_id = s.id and k.redeemed_by is null)
  from public.schools s where s.show_at_signup order by s.signup_order nulls last, s.name;
$$;
revoke execute on function public.signup_schools() from public, anon;
grant execute on function public.signup_schools() to authenticated;

-- Website chat: school names only (already public on the sign-up screen), same order.
create or replace function public.public_signup_schools() returns table (name text)
language sql stable security definer set search_path = '' as $$
  select s.name from public.schools s where s.show_at_signup order by s.signup_order nulls last, s.name limit 50;
$$;
revoke execute on function public.public_signup_schools() from public;
grant execute on function public.public_signup_schools() to anon, authenticated;

create or replace function public.admin_set_school_signup(p_school uuid, p_show boolean, p_order int)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = 'insufficient_privilege'; end if;
  if p_order is not null and p_order not between 0 and 999 then raise exception 'Order must be 0 to 999'; end if;
  update public.schools set show_at_signup = coalesce(p_show, show_at_signup), signup_order = p_order where id = p_school;
  if not found then raise exception 'School not found'; end if;
end;
$$;
revoke execute on function public.admin_set_school_signup(uuid, boolean, int) from public, anon;
grant execute on function public.admin_set_school_signup(uuid, boolean, int) to authenticated;

-- 2. Per-school module order
create table if not exists public.school_module_weeks (
  school_id uuid not null references public.schools(id) on delete cascade,
  chapter_id uuid not null references public.chapters(id) on delete cascade,
  week smallint not null check (week between 1 and 12),
  primary key (school_id, chapter_id)
);
create index if not exists school_module_weeks_chapter_idx on public.school_module_weeks (chapter_id);
alter table public.school_module_weeks enable row level security;
create policy "admins read school module weeks" on public.school_module_weeks for select to authenticated using (public.is_admin());

create or replace function public.chapter_release_for(p_chapter uuid, p_student uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select case
    when ch.batch_week is null or coalesce(ca.unlock_all, false) then ch.release_at
    when sc.batch_start is not null then greatest(ch.release_at,
      sc.batch_start + make_interval(days => 7 * (coalesce(smw.week, ch.batch_week) - 1)))
    when c.batch1_start is null or ca.granted_at is null then ch.release_at
    else greatest(ch.release_at,
      public.batch_start_for(ch.course_id, ca.granted_at)
      + make_interval(days => 7 * ((case when public.batch_number_for(ch.course_id, ca.granted_at) = 1
                                         then coalesce(ch.batch1_week, ch.batch_week) else ch.batch_week end) - 1)))
  end
  from public.chapters ch
  join public.courses c on c.id = ch.course_id
  left join public.course_access ca on ca.course_id = ch.course_id and ca.student_id = p_student
  left join public.profiles p on p.id = p_student
  left join public.schools sc on sc.id = p.school_id
  left join public.school_module_weeks smw on smw.school_id = sc.id and smw.chapter_id = ch.id
  where ch.id = p_chapter;
$$;

create or replace function public.admin_set_school_module_week(p_school uuid, p_chapter uuid, p_week int)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = 'insufficient_privilege'; end if;
  if p_week is null then
    delete from public.school_module_weeks where school_id = p_school and chapter_id = p_chapter;
    return;
  end if;
  if p_week not between 1 and 12 then raise exception 'Week must be 1 to 12'; end if;
  if not exists (select 1 from public.chapters where id = p_chapter and batch_week is not null) then
    raise exception 'Only weekly (paid) modules can be moved';
  end if;
  insert into public.school_module_weeks (school_id, chapter_id, week) values (p_school, p_chapter, p_week)
  on conflict (school_id, chapter_id) do update set week = excluded.week;
end;
$$;
revoke execute on function public.admin_set_school_module_week(uuid, uuid, int) from public, anon;
grant execute on function public.admin_set_school_module_week(uuid, uuid, int) to authenticated;

-- Studio list: schools with batch start, sign-up settings and module weeks.
drop function if exists public.admin_school_batches();
create function public.admin_school_batches()
returns table (id uuid, name text, batch_start timestamptz, students bigint, show_at_signup boolean, signup_order int, module_weeks jsonb)
language sql stable security definer set search_path = '' as $$
  select s.id, s.name, s.batch_start,
         (select count(*) from public.profiles p where p.school_id = s.id and p.role = 'student' and not p.is_test),
         s.show_at_signup, s.signup_order,
         coalesce((select jsonb_object_agg(w.chapter_id, w.week) from public.school_module_weeks w where w.school_id = s.id), '{}')
  from public.schools s where public.is_admin()
  order by s.batch_start desc nulls last, s.signup_order nulls last, s.name;
$$;
revoke execute on function public.admin_school_batches() from public, anon;
grant execute on function public.admin_school_batches() to authenticated;

-- 3. Leaderboard only for students with course access (admins always).
create function pg_temp.patch(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare d text := pg_get_functiondef(p_fn);
begin
  if position(p_new in d) > 0 then return; end if;
  if position(p_old in d) = 0 then raise exception 'patch: text not found in %: %', p_fn, p_old; end if;
  execute replace(d, p_old, p_new);
end;
$$;
select pg_temp.patch('public.xp_leaderboard(int, text)',
  E'  if v_uid is null then raise exception ''Not signed in''; end if;\n',
  E'  if v_uid is null then raise exception ''Not signed in''; end if;\n  if not public.is_admin() and not exists (select 1 from public.course_access where student_id = v_uid) then return null; end if;\n');
