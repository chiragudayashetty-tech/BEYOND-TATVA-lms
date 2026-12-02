-- Studio hardening + module analytics (2026-12-02).
--
-- 1. School keys can no longer be guessed: wrong or used keys count per account (10 an hour, 30 a day).
--    redeem_access_key now answers {ok, course} / {ok:false, error} instead of raising, because a raised
--    error would roll back the counted try. Only "too many tries" still raises.
-- 2. admin_pipeline_all: the Pipeline as one JSON value, so the 1,000-row API limit can't drop leads.
-- 3. admin_content_usage: how many students have data on a module / lesson / quiz / assignment, so Studio
--    asks for the exact name before deleting their progress, tries or hand-ins.
-- 4. admin_quiz_stats: quiz counts without test or duplicate accounts.
-- 5. Module analytics: module_progress (internal), admin_module_overview, admin_module_report, admin_funnel.
--    Real students only (no test or duplicate accounts). "Started" = really watched something (a save
--    with no played parts only moves the resume point). "Stopped" = started, not finished, no activity
--    in that module (watching, quiz, hand-in, PDF) for p_stop_days days.

-- ── 1. Access key guessing limit ────────────────────────────────────────────
create table if not exists public.key_redeem_misses (
  id bigint generated always as identity primary key,
  student_id uuid not null references public.profiles (id) on delete cascade,
  at timestamptz not null default now()
);
create index if not exists key_redeem_misses_student_at_idx on public.key_redeem_misses (student_id, at);
alter table public.key_redeem_misses enable row level security;
-- No policies: only redeem_access_key (security definer) reads or writes it.
revoke all on public.key_redeem_misses from public, anon, authenticated;

drop function if exists public.redeem_access_key(text);
create function public.redeem_access_key(p_code text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_key public.access_keys;
  v_roster public.school_rosters;
  v_hour int;
  v_day int;
begin
  if v_uid is null then raise exception 'Not signed in'; end if;
  if not exists (select 1 from public.profiles where id = v_uid and role = 'student') then
    raise exception 'Only students can redeem a key';
  end if;
  select count(*) filter (where at > now() - interval '1 hour'), count(*) into v_hour, v_day
  from public.key_redeem_misses where student_id = v_uid and at > now() - interval '1 day';
  if v_hour >= 10 or v_day >= 30 then
    raise exception 'Too many wrong keys. Try again in an hour, or message us on WhatsApp.';
  end if;

  select * into v_key from public.access_keys where upper(code) = upper(trim(coalesce(p_code, ''))) for update;
  if v_key.id is null or (v_key.redeemed_by is not null and v_key.redeemed_by <> v_uid) then
    insert into public.key_redeem_misses (student_id) values (v_uid);
    delete from public.key_redeem_misses where student_id = v_uid and at < now() - interval '2 days';
    return jsonb_build_object('ok', false, 'error',
      case when v_key.id is null then 'That key doesn''t exist. Check for typos.' else 'That key has already been used' end);
  end if;

  update public.access_keys set redeemed_by = v_uid, redeemed_at = coalesce(redeemed_at, now()) where id = v_key.id;
  insert into public.course_access (student_id, course_id, source, reference)
  values (v_uid, v_key.course_id, 'key', v_key.code)
  on conflict (student_id, course_id) do nothing;
  select * into v_roster from public.school_rosters where access_key_id = v_key.id;
  if v_roster.id is not null then
    update public.school_rosters set redeemed_by = v_uid where id = v_roster.id;
    insert into public.enrollments (class_id, student_id) values (v_roster.class_id, v_uid) on conflict do nothing;
  end if;
  return jsonb_build_object('ok', true, 'course', v_key.course_id);
end;
$$;
revoke all on function public.redeem_access_key(text) from public, anon;
grant execute on function public.redeem_access_key(text) to authenticated;

-- ── 2. Pipeline without the 1,000-row limit ─────────────────────────────────
create or replace function public.admin_pipeline_all(p_course text, p_stall_hours int default 24)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  return coalesce((select jsonb_agg(to_jsonb(r)) from public.admin_pipeline(p_course, p_stall_hours) r), '[]'::jsonb);
end;
$$;
revoke all on function public.admin_pipeline_all(text, int) from public, anon;
grant execute on function public.admin_pipeline_all(text, int) to authenticated;

-- ── 3. What a delete would wipe ──────────────────────────────────────────────
-- kind: module | lesson | quiz | assignment. Returns {title, students}: distinct students (test accounts
-- included: their data goes too) with progress, quiz tries, hand-ins or PDF opens on it.
create or replace function public.admin_content_usage(p_kind text, p_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_title text; v_students int;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  if p_kind = 'module' then
    select title into v_title from public.chapters where id = p_id;
    select count(distinct s) into v_students from (
      select p.student_id s from public.lesson_progress p join public.lessons l on l.id = p.lesson_id where l.chapter_id = p_id
      union all select a.student_id from public.quiz_attempts a join public.quizzes q on q.id = a.quiz_id where q.chapter_id = p_id
      union all select b.student_id from public.assignment_submissions b join public.assignments a on a.id = b.assignment_id where a.chapter_id = p_id
      union all select v.student_id from public.resource_views v join public.module_resources r on r.id = v.resource_id where r.chapter_id = p_id
    ) x;
  elsif p_kind = 'lesson' then
    select title into v_title from public.lessons where id = p_id;
    select count(distinct s) into v_students from (
      select student_id s from public.lesson_progress where lesson_id = p_id
      union all select student_id from public.checkpoint_answers where lesson_id = p_id) x;
  elsif p_kind = 'quiz' then
    select title into v_title from public.quizzes where id = p_id;
    select count(distinct student_id) into v_students from public.quiz_attempts where quiz_id = p_id;
  elsif p_kind = 'assignment' then
    select title into v_title from public.assignments where id = p_id;
    select count(distinct student_id) into v_students from public.assignment_submissions where assignment_id = p_id;
  else
    raise exception 'Unknown kind';
  end if;
  if v_title is null then return null; end if;
  return jsonb_build_object('title', v_title, 'students', coalesce(v_students, 0));
end;
$$;
revoke all on function public.admin_content_usage(text, uuid) from public, anon;
grant execute on function public.admin_content_usage(text, uuid) to authenticated;

-- ── 4. Quiz counts for Studio → Quizzes (real students only) ─────────────────
create or replace function public.admin_quiz_stats()
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  return coalesce((
    select jsonb_object_agg(quiz_id, jsonb_build_object('attempts', attempts, 'students', students, 'passed', passed))
    from (select a.quiz_id, count(*)::int attempts, count(distinct a.student_id)::int students,
                 count(distinct a.student_id) filter (where a.passed)::int passed
          from public.quiz_attempts a join public.profiles p on p.id = a.student_id
          where not p.is_test and p.duplicate_of is null
          group by a.quiz_id) s), '{}'::jsonb);
end;
$$;
revoke all on function public.admin_quiz_stats() from public, anon;
grant execute on function public.admin_quiz_stats() to authenticated;

-- ── 5. Module analytics ─────────────────────────────────────────────────────
-- One row per (module, real student) who can open the module or has done something in it.
-- Internal: only the admin_* functions below call it.
create or replace function public.module_progress(p_course text, p_chapter uuid, p_stop_days int)
returns table (
  chapter_id uuid, student_id uuid, is_open boolean, started boolean, status text,
  lessons_total int, lessons_started int, lessons_done int, avg_pct int, last_at timestamptz,
  quiz_tries int, quiz_best_pct int, quiz_avg_pct int, quiz_passed boolean, quiz_last_at timestamptz,
  asg_submitted int, asg_graded int, asg_avg_pct int,
  pdf_opened int, pdf_opens int, pdf_downloads int, pdf_last_at timestamptz)
language sql stable security definer set search_path = '' as $$
  with
  ch as (select c.id, c.is_free, c.release_at, c.batch_week from public.chapters c
         where c.course_id = p_course and (p_chapter is null or c.id = p_chapter)),
  st as (select p.id from public.profiles p where p.role = 'student' and not p.is_test and p.duplicate_of is null),
  ca as (select a.student_id from public.course_access a where a.course_id = p_course),
  ls as (select l.id, l.chapter_id from public.lessons l join ch on ch.id = l.chapter_id),
  lt as (select ls.chapter_id, count(*)::int n from ls group by 1),
  lp as (select ls.chapter_id, p.student_id,
                count(*) filter (where p.completed_at is not null or coalesce(p.watched_pct, 0) > 0
                                    or coalesce(p.seconds_watched, 0) > 0)::int started,
                count(p.completed_at)::int done,
                sum(case when p.completed_at is not null then 100 else coalesce(p.watched_pct, 0) end)::int pct_sum,
                max(p.updated_at) last_at
         from public.lesson_progress p join ls on ls.id = p.lesson_id group by 1, 2),
  qa as (select q.chapter_id, a.student_id, count(*)::int tries,
                max(round(100.0 * a.score / nullif(a.total, 0)))::int best,
                round(avg(100.0 * a.score / nullif(a.total, 0)))::int avg,
                bool_or(a.passed) passed, max(a.created_at) last_at
         from public.quiz_attempts a join public.quizzes q on q.id = a.quiz_id join ch on ch.id = q.chapter_id
         where q.published group by 1, 2),
  sb as (select a.chapter_id, s.student_id, count(*)::int submitted,
                count(*) filter (where s.status = 'graded')::int graded,
                round(avg(100.0 * s.marks / nullif(a.max_marks, 0)) filter (where s.status = 'graded' and s.marks is not null))::int avg_pct,
                max(coalesce(s.updated_at, s.submitted_at)) last_at
         from public.assignment_submissions s join public.assignments a on a.id = s.assignment_id join ch on ch.id = a.chapter_id
         where a.published group by 1, 2),
  rv as (select r.chapter_id, v.student_id,
                count(*) filter (where v.opens > 0 or v.downloads > 0)::int opened,
                sum(v.opens)::int opens, sum(v.downloads)::int downloads, max(v.last_at) last_at
         from public.resource_views v join public.module_resources r on r.id = v.resource_id join ch on ch.id = r.chapter_id
         group by 1, 2),
  base as (
    select ch.id chapter_id, st.id student_id,
      -- Open for this student right now (same rule as can_open_chapter). The per-student date is only
      -- worked out for modules on the weekly batch schedule, and only when the student may open it at all.
      case when not (ch.is_free or ca.student_id is not null) then false
           when ch.batch_week is null then coalesce(ch.release_at, now()) <= now()
           else coalesce(public.chapter_release_for(ch.id, st.id), now()) <= now() end is_open,
      coalesce(lt.n, 0) lessons_total, coalesce(lp.started, 0) l_started, coalesce(lp.done, 0) l_done, lp.pct_sum,
      greatest(lp.last_at, qa.last_at, sb.last_at, rv.last_at) last_at,
      qa.tries, qa.best, qa.avg, qa.passed, qa.last_at qa_last,
      sb.submitted, sb.graded, sb.avg_pct sb_pct,
      rv.opened, rv.opens, rv.downloads, rv.last_at rv_last
    from ch cross join st
    left join ca on ca.student_id = st.id
    left join lt on lt.chapter_id = ch.id
    left join lp on lp.chapter_id = ch.id and lp.student_id = st.id
    left join qa on qa.chapter_id = ch.id and qa.student_id = st.id
    left join sb on sb.chapter_id = ch.id and sb.student_id = st.id
    left join rv on rv.chapter_id = ch.id and rv.student_id = st.id)
  select b.chapter_id, b.student_id, b.is_open, b.l_started > 0,
    case when b.lessons_total > 0 and b.l_done >= b.lessons_total then 'finished'
         when b.l_started = 0 then case when b.is_open then 'not_started' else 'locked' end
         when b.last_at < now() - make_interval(days => p_stop_days) then 'stopped'
         else 'watching' end,
    b.lessons_total, b.l_started, b.l_done,
    case when b.lessons_total > 0 then round(coalesce(b.pct_sum, 0)::numeric / b.lessons_total)::int end,
    b.last_at,
    coalesce(b.tries, 0), b.best, b.avg, coalesce(b.passed, false), b.qa_last,
    coalesce(b.submitted, 0), coalesce(b.graded, 0), b.sb_pct,
    coalesce(b.opened, 0), coalesce(b.opens, 0), coalesce(b.downloads, 0), b.rv_last
  from base b
  where b.is_open or b.last_at is not null;
$$;
revoke all on function public.module_progress(text, uuid, int) from public, anon, authenticated;

-- Every module of a course in one call: counts for the Analytics → Modules list, plus each student's
-- current module (lowest open module not finished yet: position, average % watched, status).
create or replace function public.admin_module_overview(p_course text, p_stop_days int default 7)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_days int := least(greatest(coalesce(p_stop_days, 7), 1), 90);
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  return (
    with mp as (select * from public.module_progress(p_course, null, v_days)),
    mods as (
      select c.id, c.title, c.position, c.is_free, c.release_at,
        (select count(*) from public.lessons l where l.chapter_id = c.id)::int lessons,
        (select count(*) from public.quizzes q where q.chapter_id = c.id and q.published)::int quizzes,
        (select count(*) from public.assignments a where a.chapter_id = c.id and a.published)::int assignments,
        (select count(*) from public.module_resources r where r.chapter_id = c.id)::int pdfs,
        count(mp.student_id) filter (where mp.status <> 'locked')::int eligible,
        count(*) filter (where mp.started)::int started,
        count(*) filter (where mp.status = 'finished')::int finished,
        count(*) filter (where mp.status = 'watching')::int watching,
        count(*) filter (where mp.status = 'stopped')::int stopped,
        count(*) filter (where mp.status = 'not_started')::int not_started,
        round(avg(mp.avg_pct) filter (where mp.started))::int avg_pct,
        count(*) filter (where mp.quiz_tries > 0)::int quiz_tried,
        count(*) filter (where mp.quiz_passed)::int quiz_passed,
        round(avg(mp.quiz_avg_pct) filter (where mp.quiz_tries > 0))::int quiz_avg_pct,
        count(*) filter (where mp.asg_submitted > 0)::int handed_in,
        count(*) filter (where mp.asg_graded > 0)::int marked,
        count(*) filter (where mp.pdf_opened > 0)::int pdf_students,
        coalesce(sum(mp.pdf_opens), 0)::int pdf_opens
      from public.chapters c left join mp on mp.chapter_id = c.id
      where c.course_id = p_course
      group by c.id),
    cur as (
      select distinct on (mp.student_id) mp.student_id, c.position, mp.avg_pct, mp.status
      from mp join public.chapters c on c.id = mp.chapter_id
      where mp.is_open and mp.status <> 'finished'
      order by mp.student_id, c.position)
    select jsonb_build_object(
      'stop_days', v_days,
      'modules', coalesce((select jsonb_agg(to_jsonb(mods) order by mods.position) from mods), '[]'::jsonb),
      'current', coalesce((select jsonb_object_agg(cur.student_id, jsonb_build_array(cur.position, cur.avg_pct, cur.status)) from cur), '{}'::jsonb))
  );
end;
$$;
revoke all on function public.admin_module_overview(text, int) from public, anon;
grant execute on function public.admin_module_overview(text, int) to authenticated;

-- One module in detail: every student who can open it (or did something in it) with their status,
-- where they stopped, quiz tries, hand-ins and PDF opens; per lesson: starters, finishers, average %
-- and the share of starters who watched each tenth of the video (where students drop off).
create or replace function public.admin_module_report(p_chapter uuid, p_stop_days int default 7)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_course text; v_days int := least(greatest(coalesce(p_stop_days, 7), 1), 90);
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  select course_id into v_course from public.chapters where id = p_chapter;
  if v_course is null then return null; end if;
  return (
    with mp as (select * from public.module_progress(v_course, p_chapter, v_days)),
    ls as (select l.id, l.title, l.position, l.minutes from public.lessons l where l.chapter_id = p_chapter),
    lp as (select p.*, ls.minutes from public.lesson_progress p join ls on ls.id = p.lesson_id
           join mp on mp.student_id = p.student_id
           where p.completed_at is not null or coalesce(p.watched_pct, 0) > 0 or coalesce(p.seconds_watched, 0) > 0),
    tenths as (
      select lp.lesson_id, lp.student_id, t.tenth
      from lp cross join lateral (
        select distinct least(9, floor(x * 100.0 / coalesce(nullif(lp.video_seconds, 0), lp.minutes * 60)))::int tenth
        from unnest(lp.seen) x
        where cardinality(lp.seen) > 0 and coalesce(nullif(lp.video_seconds, 0), lp.minutes * 60, 0) > 0
        union
        select g from generate_series(0, 9) g
        where not (cardinality(coalesce(lp.seen, '{}')) > 0 and coalesce(nullif(lp.video_seconds, 0), lp.minutes * 60, 0) > 0)
          and (lp.completed_at is not null or coalesce(lp.watched_pct, 0) >= (g + 1) * 10)) t),
    lstat as (
      select ls.id, ls.title, ls.position, ls.minutes,
        (select count(*) from lp where lp.lesson_id = ls.id)::int started,
        (select count(*) from lp where lp.lesson_id = ls.id and lp.completed_at is not null)::int finished,
        (select round(avg(case when lp.completed_at is not null then 100 else coalesce(lp.watched_pct, 0) end))
           from lp where lp.lesson_id = ls.id)::int avg_pct,
        (select jsonb_agg(coalesce((select count(*) from tenths t where t.lesson_id = ls.id and t.tenth = g), 0) order by g)
           from generate_series(0, 9) g) curve
      from ls),
    -- The lesson each student is on: the unfinished one they touched last (or the first one).
    at_lesson as (
      select distinct on (p.student_id) p.student_id, ls.title,
        case when p.completed_at is not null then 100 else coalesce(p.watched_pct, 0) end pct
      from public.lesson_progress p join ls on ls.id = p.lesson_id join mp on mp.student_id = p.student_id
      where p.completed_at is null
      order by p.student_id, p.updated_at desc nulls last)
    select jsonb_build_object(
      'stop_days', v_days,
      'module', (select jsonb_build_object('id', c.id, 'title', c.title, 'position', c.position, 'is_free', c.is_free,
                   'release_at', c.release_at, 'course_id', c.course_id) from public.chapters c where c.id = p_chapter),
      'lessons', coalesce((select jsonb_agg(to_jsonb(lstat) order by lstat.position) from lstat), '[]'::jsonb),
      'quizzes', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'title', q.title, 'pass_percent', q.pass_percent,
                   'published', q.published, 'questions', (select count(*) from public.quiz_questions qq where qq.quiz_id = q.id))
                   order by q.created_at) from public.quizzes q where q.chapter_id = p_chapter), '[]'::jsonb),
      'assignments', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'title', a.title, 'max_marks', a.max_marks,
                   'due_at', a.due_at, 'published', a.published) order by a.position, a.created_at)
                   from public.assignments a where a.chapter_id = p_chapter), '[]'::jsonb),
      'pdfs', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'title', r.title, 'mime', r.mime) order by r.position, r.created_at)
                   from public.module_resources r where r.chapter_id = p_chapter), '[]'::jsonb),
      'students', coalesce((select jsonb_agg(jsonb_build_object(
          'id', mp.student_id, 'name', pr.full_name, 'grade', pr.grade, 'section', pr.section,
          'school', coalesce(sc.name, nullif(trim(pr.school_name), '')),
          'status', mp.status, 'lessons_total', mp.lessons_total, 'lessons_started', mp.lessons_started,
          'lessons_done', mp.lessons_done, 'avg_pct', mp.avg_pct, 'last_at', mp.last_at,
          'at_lesson', case when al.student_id is not null then jsonb_build_object('title', al.title, 'pct', al.pct) end,
          'quiz', jsonb_build_object('tries', mp.quiz_tries, 'best', mp.quiz_best_pct, 'avg', mp.quiz_avg_pct,
                    'passed', mp.quiz_passed, 'last_at', mp.quiz_last_at),
          'assignments', coalesce((select jsonb_agg(jsonb_build_object('id', s.assignment_id, 'status', s.status, 'marks', s.marks,
                    'at', coalesce(s.updated_at, s.submitted_at)))
                    from public.assignment_submissions s join public.assignments a on a.id = s.assignment_id
                    where s.student_id = mp.student_id and a.chapter_id = p_chapter and a.published), '[]'::jsonb),
          'pdfs', coalesce((select jsonb_agg(jsonb_build_object('id', v.resource_id, 'opens', v.opens, 'downloads', v.downloads, 'last_at', v.last_at))
                    from public.resource_views v join public.module_resources r on r.id = v.resource_id
                    where v.student_id = mp.student_id and r.chapter_id = p_chapter), '[]'::jsonb))
        order by pr.full_name)
        from mp join public.profiles pr on pr.id = mp.student_id
        left join public.schools sc on sc.id = pr.school_id
        left join at_lesson al on al.student_id = mp.student_id
        where mp.status <> 'locked'), '[]'::jsonb))
  );
end;
$$;
revoke all on function public.admin_module_report(uuid, int) from public, anon;
grant execute on function public.admin_module_report(uuid, int) to authenticated;

-- Analytics → Overview "Student journey": students who signed up in [p_from, p_to) (optionally one school,
-- or no school), counted in SQL instead of loading every progress row into the page.
create or replace function public.admin_funnel(p_course text, p_from timestamptz, p_to timestamptz,
                                               p_school uuid default null, p_no_school boolean default false)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  return (
    with co as (
      select p.id from public.profiles p
      where p.role = 'student' and not p.is_test and p.duplicate_of is null
        and p.created_at >= p_from and p.created_at < p_to
        and (p_school is null or p.school_id = p_school)
        and (not coalesce(p_no_school, false) or p.school_id is null)),
    m0 as (select l.id from public.lessons l join public.chapters c on c.id = l.chapter_id
           where c.course_id = p_course and (c.is_free or c.position = 0)),
    m0n as (select count(*)::int n from m0),
    lp as (select p.student_id, count(*) filter (where p.completed_at is not null)::int done
           from public.lesson_progress p join m0 on m0.id = p.lesson_id join co on co.id = p.student_id
           where p.completed_at is not null or coalesce(p.watched_pct, 0) > 0 or coalesce(p.seconds_watched, 0) > 0
           group by 1),
    qz as (select q.id from public.quizzes q join public.chapters c on c.id = q.chapter_id
           where q.published and c.course_id = p_course and (c.is_free or c.position = 0)),
    qa as (select a.student_id, bool_or(a.passed) passed
           from public.quiz_attempts a join qz on qz.id = a.quiz_id join co on co.id = a.student_id group by 1)
    select jsonb_build_object(
      'signed_up', (select count(*) from co),
      'started', (select count(*) from lp),
      'finished', (select count(*) from lp, m0n where m0n.n > 0 and lp.done >= m0n.n),
      'attempted_quiz', (select count(*) from qa),
      'passed_quiz', (select count(*) from qa where qa.passed),
      'opened_pdf', (select count(distinct v.student_id) from public.resource_views v join co on co.id = v.student_id where v.opens > 0),
      'bought', (select count(*) from public.course_access a join co on co.id = a.student_id where a.course_id = p_course))
  );
end;
$$;
revoke all on function public.admin_funnel(text, timestamptz, timestamptz, uuid, boolean) from public, anon;
grant execute on function public.admin_funnel(text, timestamptz, timestamptz, uuid, boolean) to authenticated;
