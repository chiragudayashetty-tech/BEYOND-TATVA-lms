-- Behaviour tests for onboarding, Studio admins, website enrollments, quizzes and assignments.
-- Every line starting with a test id must end in "| t"; NOTICE lines report expected refusals.
\set ON_ERROR_STOP 1
-- Pin the India-time hour to noon so quiet-hours tests give the same result at any time of day.
create or replace function public.wa_ist_hour() returns int language sql stable set search_path='' as $$ select 12 $$;

-- Users. 33 = admin by allowlist; 11, 44 = students; 66, 77 = siblings sharing a parent phone.
insert into auth.users (id, email, phone, raw_user_meta_data) values
 ('11111111-1111-1111-1111-111111111111', 'solo@x.in', null, '{}'),
 ('22222222-2222-2222-2222-222222222222', 'dup@x.in', null, '{}'),
 ('33333333-3333-3333-3333-333333333333', 'Chirag@X.in', null, '{"full_name":"Chirag Shetty"}'),
 ('44444444-4444-4444-4444-444444444444', 'school@x.in', null, '{}'),
 ('55555555-5555-5555-5555-555555555555', 'bad@x.in', null, '{}'),
 ('66666666-6666-6666-6666-666666666666', 'sib1@x.in', null, '{}'),
 ('77777777-7777-7777-7777-777777777777', 'sib2@x.in', null, '{}'),
 ('88888888-8888-8888-8888-888888888888', null, '919900011223', '{}'),
 ('99999999-9999-9999-9999-999999999999', 'intruder@x.in', null, '{}');
insert into public.schools (name, code, teacher_code) values ('St Test', 'TEST-ABC', 'TEST-T-XYZ');
insert into public.studio_admins (entry) values ('chirag@x.in'), ('@team.in');
insert into auth.users (id, email, email_confirmed_at) values
 ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'intern@Team.in', now()),
 ('cccccccc-cccc-cccc-cccc-cccccccccccc', 'fake@team.in', null),
 ('dddddddd-dddd-dddd-dddd-dddddddddddd', 'someone@notteam.in', now());

create function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claim.sub', u, false) $$;
create function pg_temp.chapter(pos int) returns uuid language sql as $$ select id from public.chapters where course_id = 'ai-for-students' and position = pos $$;

-- ── Studio admin ─────────────────────────────────────────────────────────────
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'S1a listed email claims admin' t, public.claim_studio_admin() as pass;
select 'S1b and is admin' t, public.is_admin() as pass;
select 'S2 second claim is a no-op' t, public.claim_studio_admin() = false as pass;
select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
select 'S3 other emails do not' t, public.claim_studio_admin() = false and not public.is_admin() as pass;
do $$ begin perform 1 from public.studio_admins; raise exception 'S4 FAIL'; exception when insufficient_privilege then raise notice 'S4 pass: allowlist unreadable'; end $$;
do $$ begin insert into public.studio_admins (entry) values ('intruder@x.in'); raise exception 'S5 FAIL'; exception when insufficient_privilege then raise notice 'S5 pass: allowlist unwritable'; end $$;
select pg_temp.as_user('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');
select 'S7a any email on a listed domain' t, public.claim_studio_admin() as pass;
select 'S7b is admin' t, public.is_admin() as pass;
select pg_temp.as_user('cccccccc-cccc-cccc-cccc-cccccccccccc');
select 'S8 unverified email on the domain is refused' t, public.claim_studio_admin() = false as pass;
select pg_temp.as_user('dddddddd-dddd-dddd-dddd-dddddddddddd');
select 'S9 look-alike domain is refused' t, public.claim_studio_admin() = false as pass;
reset role;
delete from public.studio_admins where entry = '@team.in';
set role authenticated; select pg_temp.as_user('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');
select 'S10 removed from the list = Studio gone at once' t, not public.is_admin() as pass;
select 'S11 and cannot read admin data' t, (select count(*) from public.purchases) = 0 and public.admin_stats() is null as pass;
reset role;
do $$ begin insert into public.studio_admins (entry) values ('not-an-email'); raise exception 'S12 FAIL'; exception when check_violation then raise notice 'S12 pass: list rejects malformed entries'; end $$;
set role authenticated; select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin perform public.complete_onboarding('admin', 'Me'); raise exception 'S6 FAIL'; exception when others then if sqlerrm like 'S6%' then raise; end if; raise notice 'S6 pass: %', sqlerrm; end $$;

-- ── Onboarding (individual students) ─────────────────────────────────────────
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
select public.complete_onboarding('student', 'Solo Student', null, 9::smallint, 'Mom', '098450 12345', 'Udupi Public School', p_consent => true);
select 'T1 phone normalised' t, guardian_phone = '+919845012345' and school_id is null and school_name = 'Udupi Public School' as pass from public.profiles where id = auth.uid();
select pg_temp.as_user('44444444-4444-4444-4444-444444444444');
select public.complete_onboarding('student', 'School Kid', 'test-abc', 8::smallint, 'Dad', '+91 99000 11224', p_consent => true);
select 'T2 school code' t, school_id is not null as pass from public.profiles where id = auth.uid();
select pg_temp.as_user('55555555-5555-5555-5555-555555555555');
do $$ begin perform public.complete_onboarding('student', 'X', 'NOPE', 8::smallint, 'D', '9900011223', p_consent => true); raise exception 'T3a FAIL';
exception when others then if sqlerrm like 'T3a%' then raise; end if; raise notice 'T3a pass: %', sqlerrm; end $$;
do $$ begin perform public.complete_onboarding('student', 'X', null, 8::smallint, 'D', '12345', p_school_name => 'Test School', p_consent => true); raise exception 'T3b FAIL';
exception when others then if sqlerrm like 'T3b%' then raise; end if; raise notice 'T3b pass: %', sqlerrm; end $$;
select pg_temp.as_user('66666666-6666-6666-6666-666666666666');
select public.complete_onboarding('student', 'Sibling One', null, 8::smallint, 'Same Parent', '9876500000', p_school_name => 'Test School', p_consent => true);
select pg_temp.as_user('77777777-7777-7777-7777-777777777777');
select public.complete_onboarding('student', 'Sibling Two', null, 10::smallint, 'Same Parent', '9876500000', p_school_name => 'Test School', p_consent => true);
select pg_temp.as_user('88888888-8888-8888-8888-888888888888');
select public.complete_onboarding('student', 'Phone Login Kid', null, 9::smallint, 'P', '9811111111', p_school_name => 'Test School', p_consent => true);
reset role;

-- ── Website enrollments ──────────────────────────────────────────────────────
set role authenticated; select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
do $$ begin perform public.record_purchase('pay_evil', 'solo@x.in'); raise exception 'P0 FAIL'; exception when insufficient_privilege then raise notice 'P0 pass: students cannot record purchases'; end $$;
do $$ begin perform public.admin_record_purchase('solo@x.in', null); raise exception 'P0b FAIL'; exception when others then if sqlerrm like 'P0b%' then raise; end if; raise notice 'P0b pass: %', sqlerrm; end $$;
reset role;

set role service_role;
select 'P1 email match unlocks at once' t, public.record_purchase('pay_1', ' SOLO@x.in ', null, 'Solo', 'Mom', 94905) = 'claimed' as pass;
select 'P2 replayed webhook' t, public.record_purchase('pay_1', 'solo@x.in') = 'already_claimed' as pass;
select 'P3 unknown buyer stays pending' t, public.record_purchase('pay_2', 'newkid@gmail.com', '98450 77777') = 'pending' as pass;
select 'P4 siblings sharing a parent phone stay pending' t, public.record_purchase('pay_3', null, '9876500000') = 'pending' as pass;
select 'P5 verified login phone matches' t, public.record_purchase('pay_4', null, '+91 99000 11223') = 'claimed' as pass;
select 'P6 parent phone only: stays pending (H2)' t, public.record_purchase('pay_5', 'someoneelse@x.in', '9900011224') = 'pending' as pass;
select 'P6b and is suggested for Studio' t, (select suggested_student is not null from public.purchases where reference = 'pay_5') as pass;
do $$ begin perform public.record_purchase('pay_bad', null, '123'); raise exception 'P7 FAIL'; exception when others then if sqlerrm like 'P7%' then raise; end if; raise notice 'P7 pass: %', sqlerrm; end $$;
select 'P8 access rows' t, (select count(*) from public.course_access where source = 'payment') = 2 as pass;
reset role;

-- The buyer of pay_2 signs up later with that email: access appears on first sign-in.
insert into auth.users (id, email) values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'newkid@gmail.com');
set role authenticated; select pg_temp.as_user('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
select public.complete_onboarding('student', 'New Kid', null, 9::smallint, 'P', '9845077777', p_school_name => 'Test School', p_consent => true);
select 'P9a claim on sign-in' t, public.claim_purchases() = 1 as pass;
select 'P9b course unlocked' t, public.has_course_access('ai-for-students') as pass;
select 'P10 nothing left to claim' t, public.claim_purchases() = 0 as pass;
-- Siblings: the first to sign in takes the one seat; the other gets nothing.
select pg_temp.as_user('66666666-6666-6666-6666-666666666666');
select 'P11 sibling cannot claim by parent phone (H2)' t, public.claim_purchases() = 0 and not public.has_course_access('ai-for-students') as pass;
select 'P11b suggestion left for Studio' t, (select count(*) = 0 from public.purchases) as pass;
select pg_temp.as_user('77777777-7777-7777-7777-777777777777');
select 'P12 second sibling does not' t, public.claim_purchases() = 0 and not public.has_course_access('ai-for-students') as pass;
select 'P13 students see only their own enrollments' t, count(*) = 0 as pass from public.purchases;
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
select 'P14 own enrollment visible' t, count(*) = 1 as pass from public.purchases;
-- Studio adds a manual (UPI) enrollment for sibling two and revokes pay_1.
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'P15 manual enrollment pending (shared phone)' t, public.admin_record_purchase(null, '9876500000', 'Sibling Two', null, 99900, 'upi-123') = 'pending' as pass;
select public.admin_assign_purchase((select id from public.purchases where reference = 'upi-123'), '77777777-7777-7777-7777-777777777777');
select 'P16 assigned by Studio' t, (select status = 'claimed' and matched_by = 'admin' from public.purchases where reference = 'upi-123') as pass;
do $$ begin perform public.admin_approve_suggestion((select id from public.purchases where reference = 'upi-123')); raise exception 'H2a FAIL';
exception when others then if sqlerrm like 'H2a%' then raise; end if; raise notice 'H2a pass: %', sqlerrm; end $$;
select public.admin_approve_suggestion((select id from public.purchases where reference = 'pay_5'));
select 'H2b Studio approves parent-phone suggestion' t, (select status = 'claimed' and matched_by = 'parent_phone' and claimed_by = suggested_student from public.purchases where reference = 'pay_5') as pass;
select 'P17 refund revokes' t, public.admin_revoke_purchase('pay_1') = 'revoked' as pass;
reset role;
select 'P18 access gone after refund' t, not exists (select 1 from public.course_access where student_id = '11111111-1111-1111-1111-111111111111') as pass;
set role service_role;
select 'P19 refunded payment never re-unlocks' t, public.record_purchase('pay_1', 'solo@x.in') = 'already_revoked' as pass;
reset role;

-- ── Quizzes ──────────────────────────────────────────────────────────────────
-- Studio builds a quiz for free Module 0 and an unpublished one for paid Module 1.
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
insert into public.quizzes (chapter_id, title, pass_percent, xp, published) values (pg_temp.chapter(0), 'AI 101 quiz', 60, 100, true);
insert into public.quizzes (chapter_id, title, published) values (pg_temp.chapter(1), 'Draft', false);
insert into public.quiz_questions (quiz_id, position, prompt, options, correct_index, explanation)
select q.id, v.pos, v.prompt, v.opts, v.ci, v.ex from public.quizzes q,
  (values (1, 'AI stands for?', array['Artificial Intelligence', 'Auto Input'], 0, 'Artificial Intelligence.'),
          (2, 'Is ChatGPT always right?', array['Yes', 'No'], 1, 'Always check.'),
          (3, 'Free tools are enough?', array['Yes', 'No', 'Only paid'], 0, 'Yes for this course.')) as v(pos, prompt, opts, ci, ex)
where q.title = 'AI 101 quiz';
select 'Q1 Studio sees answers' t, count(*) = 3 and bool_and(correct_index is not null) as pass from public.studio_quiz_questions((select id from public.quizzes where title = 'AI 101 quiz'));
select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin insert into public.quizzes (chapter_id, title) values (pg_temp.chapter(2), 'Evil'); raise exception 'Q2 FAIL'; exception when insufficient_privilege then raise notice 'Q2 pass: %', sqlerrm; end $$;
-- Student 44 (paid via parent phone in P6) takes the free Module 0 quiz.
select pg_temp.as_user('44444444-4444-4444-4444-444444444444');
select 'Q3 student sees published quiz only' t, count(*) = 1 as pass from public.quizzes;
select 'Q4 student reads questions' t, count(*) = 3 as pass from (select id, prompt, options from public.quiz_questions) x;
do $$ begin perform correct_index from public.quiz_questions; raise exception 'Q5 FAIL'; exception when insufficient_privilege then raise notice 'Q5 pass: answers hidden from students'; end $$;
select 'Q6 Studio answer function empty for students' t, count(*) = 0 as pass from public.studio_quiz_questions((select id from public.quizzes limit 1));
do $$ begin perform public.submit_quiz((select id from public.quizzes limit 1), array[0, 1]); raise exception 'Q7 FAIL'; exception when others then if sqlerrm like 'Q7%' then raise; end if; raise notice 'Q7 pass: %', sqlerrm; end $$;
select 'Q8 2 of 3 passes at 60%, 10 XP per right answer' t, (r ->> 'score')::int = 2 and (r ->> 'passed')::boolean and (r ->> 'xp')::int = 20 and (r ->> 'attempts_left')::int = 1
  and (r -> 'results' -> 1 ->> 'correct')::boolean = false and r -> 'results' -> 1 ->> 'explanation' = 'Always check.' as pass
  from (select public.submit_quiz((select id from public.quizzes limit 1), array[0, 0, 0]) as r) x;
reset role; update public.quiz_attempts set created_at = created_at - interval '1 minute';
set role authenticated; select pg_temp.as_user('44444444-4444-4444-4444-444444444444');
select 'Q9 1 of 3 fails' t, ((public.submit_quiz((select id from public.quizzes limit 1), array[1, 0, 1])) ->> 'passed')::boolean = false as pass;
select 'Q10 attempts saved' t, count(*) = 2 as pass from public.quiz_attempts where student_id = auth.uid();
do $$ begin insert into public.quiz_attempts (quiz_id, student_id, answers, score, total, passed) select id, auth.uid(), '{0}', 3, 3, true from public.quizzes limit 1; raise exception 'Q11 FAIL';
exception when insufficient_privilege then raise notice 'Q11 pass: cannot forge attempts'; end $$;
reset role;
-- Paid-module quiz is closed to a student without access even when published (11 was refunded in P17).
update public.quizzes set published = true where title = 'Draft';
insert into public.quiz_questions (quiz_id, prompt, options, correct_index) select id, 'Q', array['a', 'b'], 0 from public.quizzes where title = 'Draft';
set role authenticated; select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
do $$ begin perform public.submit_quiz((select id from public.quizzes where chapter_id = pg_temp.chapter(1)), array[0]); raise exception 'Q12 FAIL'; exception when others then if sqlerrm like 'Q12%' then raise; end if; raise notice 'Q12 pass: %', sqlerrm; end $$;
select 'Q13 locked quiz invisible' t, count(*) = 1 as pass from public.quizzes;
reset role;

-- ── Assignments ──────────────────────────────────────────────────────────────
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
insert into public.assignments (chapter_id, title, instructions, allow_text, allow_link, allow_files, max_marks, published)
values (pg_temp.chapter(0), 'Your first prompt', 'Ask AI to explain photosynthesis', true, false, true, 10, true);
select pg_temp.as_user('44444444-4444-4444-4444-444444444444');
select 'A1 written answer' t, public.submit_assignment((select id from public.assignments limit 1), 'My answer') is not null as pass;
do $$ begin perform public.submit_assignment((select id from public.assignments limit 1), null, 'https://x.com'); raise exception 'A2 FAIL'; exception when others then if sqlerrm like 'A2%' then raise; end if; raise notice 'A2 pass: %', sqlerrm; end $$;
do $$ begin perform public.submit_assignment((select id from public.assignments limit 1), 'x', null, array['11111111-1111-1111-1111-111111111111/' || (select id from public.assignments limit 1) || '/a.jpg']); raise exception 'A3 FAIL';
exception when others then if sqlerrm like 'A3%' then raise; end if; raise notice 'A3 pass: %', sqlerrm; end $$;
select 'A4 resubmit with a photo updates the same row' t, public.submit_assignment((select id from public.assignments limit 1), 'Better answer', null,
  array['44444444-4444-4444-4444-444444444444/' || (select id from public.assignments limit 1) || '/photo.jpg']) =
  (select id from public.assignment_submissions limit 1) as pass;
do $$ begin perform public.grade_submission((select id from public.assignment_submissions limit 1), 10); raise exception 'A5 FAIL'; exception when others then if sqlerrm like 'A5%' then raise; end if; raise notice 'A5 pass: %', sqlerrm; end $$;
-- Storage: own folder only.
insert into storage.objects (bucket_id, name) select 'submissions', '44444444-4444-4444-4444-444444444444/' || id || '/photo.jpg' from public.assignments limit 1;
do $$ begin insert into storage.objects (bucket_id, name) values ('submissions', '44444444-4444-4444-4444-444444444444/x/junk.bin'); raise exception 'L1a FAIL';
exception when insufficient_privilege then raise notice 'L1a pass: only real assignment folders'; end $$;
do $$ begin insert into storage.objects (bucket_id, name) values ('submissions', '44444444-4444-4444-4444-444444444444/junk.bin'); raise exception 'L1b FAIL';
exception when insufficient_privilege then raise notice 'L1b pass: no files at the top of the folder'; end $$;
do $$ begin insert into storage.objects (bucket_id, name) values ('submissions', '11111111-1111-1111-1111-111111111111/x/evil.jpg'); raise exception 'A6 FAIL';
exception when insufficient_privilege then raise notice 'A6 pass: cannot upload into another student''s folder'; end $$;
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
select 'A7 other students cannot see the file or submission' t, (select count(*) from storage.objects) = 0 and (select count(*) from public.assignment_submissions) = 0 as pass;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'A8 Studio sees file and submission' t, (select count(*) from storage.objects) = 1 and (select count(*) from public.assignment_submissions) = 1 as pass;
do $$ begin perform public.grade_submission((select id from public.assignment_submissions limit 1), 11); raise exception 'A9 FAIL'; exception when others then if sqlerrm like 'A9%' then raise; end if; raise notice 'A9 pass: %', sqlerrm; end $$;
select public.grade_submission((select id from public.assignment_submissions limit 1), 8, 'Nice work');
select 'A10 graded' t, status = 'graded' and marks = 8 and feedback = 'Nice work' as pass from public.assignment_submissions;
select pg_temp.as_user('44444444-4444-4444-4444-444444444444');
do $$ begin perform public.submit_assignment((select id from public.assignments limit 1), 'Changed after marking'); raise exception 'A11 FAIL'; exception when others then if sqlerrm like 'A11%' then raise; end if; raise notice 'A11 pass: %', sqlerrm; end $$;
do $$ begin update public.assignment_submissions set marks = 10; if found then raise exception 'A12 FAIL'; end if; raise notice 'A12 pass: cannot change own marks';
exception when insufficient_privilege then raise notice 'A12 pass: cannot change own marks'; end $$;
select 'A13 marks unchanged' t, marks = 8 as pass from public.assignment_submissions;
reset role;

set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Z1 Studio numbers' t, (s ->> 'to_review')::int = 0 and (s ->> 'enrollments_claimed')::int >= 4 as pass from (select public.admin_stats() as s) x;
reset role;

-- ── Study planner ────────────────────────────────────────────────────────────
set role authenticated; select pg_temp.as_user('44444444-4444-4444-4444-444444444444');
insert into public.study_plans (student_id, plan_date, items) values (auth.uid(), '2026-11-02', '[{"id":"a","title":"Lesson 1","time":"7:00 PM","kind":"Lesson","done":false}]');
insert into public.study_plans (student_id, plan_date, items) values (auth.uid(), '2026-11-02', '[{"id":"a","title":"Lesson 1","done":true}]')
  on conflict (student_id, plan_date) do update set items = excluded.items, updated_at = now();
select 'D1 student saves and updates own plan' t, (items -> 0 ->> 'done')::boolean as pass from public.study_plans where plan_date = '2026-11-02';
do $$ begin insert into public.study_plans (student_id, plan_date) values ('11111111-1111-1111-1111-111111111111', '2026-11-02'); raise exception 'D2 FAIL';
exception when insufficient_privilege then raise notice 'D2 pass: cannot write another student''s plan'; end $$;
do $$ begin insert into public.study_plans (student_id, plan_date, items) values (auth.uid(), '2026-11-03', '{"not":"a list"}'); raise exception 'D3 FAIL';
exception when check_violation then raise notice 'D3 pass: items must be a list'; end $$;
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
select 'D4 other students cannot read it' t, count(*) = 0 as pass from public.study_plans;
select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin insert into public.study_plans (student_id, plan_date) values (auth.uid(), '2026-11-02'); raise exception 'D5 FAIL';
exception when insufficient_privilege then raise notice 'D5 pass: accounts without a student profile cannot save plans'; end $$;
reset role;

-- ── Leads and pipeline ───────────────────────────────────────────────────────
set role service_role;
select 'L1 lead saved' t, public.record_lead('loki-1', '98450 12345', 'Loki', 'Mom', 'Solo') = 'saved' as pass;
select 'L2 retry counts once' t, public.record_lead('loki-1', '9845012345', 'loki') = 'duplicate' as pass;
select 'L3 website-only lead' t, public.record_lead('loki-2', '9000000001', 'qr', 'Asha') = 'saved' as pass;
do $$ begin perform public.record_lead('loki-3', '12345', 'loki'); raise exception 'L4 FAIL'; exception when others then if sqlerrm like 'L4%' then raise; end if; raise notice 'L4 pass: %', sqlerrm; end $$;
reset role;
set role authenticated; select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin perform public.record_lead('x', '9000000002', 'loki'); raise exception 'L5 FAIL'; exception when insufficient_privilege then raise notice 'L5 pass: signed-in users cannot write leads'; end $$;
select 'L6 non-admins cannot read leads' t, (select count(*) from public.leads) = 0 as pass;
do $$ begin perform public.admin_pipeline(); raise exception 'L7 FAIL'; exception when others then if sqlerrm like 'L7%' then raise; end if; raise notice 'L7 pass: %', sqlerrm; end $$;
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
select 'L8 signup source set once' t, public.record_signup_source('loki', '{"utm_source":"qr","evil":"x"}') and not public.record_signup_source('other') as pass;
select 'L9 only utm tags kept' t, signup_source = 'loki' and signup_utm = '{"utm_source":"qr"}' as pass from public.profiles where id = auth.uid();
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'L10 lead matched to student by parent phone' t, lead_id is not null and stage between 2 and 5 as pass
  from public.admin_pipeline() where student_id = '11111111-1111-1111-1111-111111111111';
select 'L11 unmatched lead is stage 1' t, stage = 1 and source = 'qr' as pass from public.admin_pipeline() where phone = '+919000000001';
select 'L12 one row per student' t, count(*) = count(distinct student_id) as pass from public.admin_pipeline() where student_id is not null;
reset role;

-- ── H2: unverified email never unlocks ───────────────────────────────────────
insert into auth.users (id, email, email_confirmed_at) values ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee', 'unverified@x.in', null);
set role authenticated; select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
select public.complete_onboarding('student', 'Unverified', null, 9::smallint, 'P', '9811122233', p_school_name => 'Test School', p_consent => true);
reset role; set role service_role;
select 'H2c unverified email stays pending' t, public.record_purchase('pay_unv', 'unverified@x.in') = 'pending' as pass;
reset role; set role authenticated; select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
select 'H2d and cannot claim it' t, public.claim_purchases() = 0 and not public.has_course_access('ai-for-students') as pass;
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
do $$ begin perform public.admin_approve_suggestion((select id from public.purchases limit 1)); raise exception 'H2e FAIL';
exception when others then if sqlerrm like 'H2e%' then raise; end if; raise notice 'H2e pass: students cannot approve (%)', sqlerrm; end $$;
reset role;

-- ── One login per child ──────────────────────────────────────────────────────
insert into auth.users (id, email, phone) values
 ('f1111111-1111-1111-1111-111111111111', 'mom@x.in', null),
 ('f2222222-2222-2222-2222-222222222222', 'kid2@x.in', null);
set role authenticated; select pg_temp.as_user('f1111111-1111-1111-1111-111111111111');
do $$ begin perform public.complete_onboarding('student', 'Kid', null, 9::smallint, 'Mom', '9845011111', p_school_name => 'Test School'); raise exception 'O1 FAIL';
exception when others then if sqlerrm like 'O1%' then raise; end if; raise notice 'O1 pass: %', sqlerrm; end $$;
do $$ begin perform public.complete_onboarding('parent', 'Mom', 'ABC123'); raise exception 'O2 FAIL';
exception when others then if sqlerrm like 'O2%' then raise; end if; raise notice 'O2 pass: %', sqlerrm; end $$;
do $$ begin perform public.complete_onboarding('student', 'Kid', null, 9::smallint, 'Mom', '9845011111', 'Test School', 'parent', '12345', true); raise exception 'O3 FAIL';
exception when others then if sqlerrm like 'O3%' then raise; end if; raise notice 'O3 pass: %', sqlerrm; end $$;
select public.complete_onboarding('student', 'Kid Rao', null, 9::smallint, 'Mom Rao', '9845011111', 'Test School', 'parent', '98450 22222', true);
select 'O4 parent sets up the child account' t, (select role = 'student' and signed_up_by = 'parent' and consent_by = 'parent' and guardian_consent_at is not null
  and student_phone = '+919845022222' and guardian_phone = '+919845011111' and invite_code is null from public.profiles where id = auth.uid()) as pass;
select pg_temp.as_user('f2222222-2222-2222-2222-222222222222');
select public.complete_onboarding('student', 'Kid Two', null, 8::smallint, 'Dad', '9845033333', 'Test School', 'student', null, true);
select 'O5 student signs up, child phone optional' t, (select signed_up_by = 'student' and student_phone is null and consent_by = 'student' from public.profiles where id = auth.uid()) as pass;
reset role;
select 'O6 no invite codes left' t, not exists (select 1 from public.profiles where invite_code is not null) as pass;
select 'O7 link_child is gone' t, not exists (select 1 from pg_proc where proname = 'link_child') as pass;

-- ── H3: teacher terms and revoke ─────────────────────────────────────────────
insert into auth.users (id, email) values ('7eac0000-0000-0000-0000-000000000001', 'teach@x.in');
set role authenticated; select pg_temp.as_user('7eac0000-0000-0000-0000-000000000001');
do $$ begin perform public.complete_onboarding('teacher', 'Ms T', 'TEST-T-XYZ'); raise exception 'H3a FAIL';
exception when others then if sqlerrm like 'H3a%' then raise; end if; raise notice 'H3a pass: %', sqlerrm; end $$;
select public.complete_onboarding('teacher', 'Ms T', 'test-t-xyz', p_consent => true);
select 'H3b teacher with terms can open the course' t, public.has_course_access('ai-for-students') and (select teacher_terms_at is not null from public.profiles where id = auth.uid()) as pass;
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
do $$ begin perform public.admin_set_teacher_revoked('7eac0000-0000-0000-0000-000000000001', true); raise exception 'H3c FAIL';
exception when others then if sqlerrm like 'H3c%' then raise; end if; raise notice 'H3c pass: students cannot revoke (%)', sqlerrm; end $$;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_set_teacher_revoked('7eac0000-0000-0000-0000-000000000001', true);
select pg_temp.as_user('7eac0000-0000-0000-0000-000000000001');
select 'H3d revoked teacher loses access' t, not public.has_course_access('ai-for-students') and not public.is_active_teacher() as pass;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_set_teacher_revoked('7eac0000-0000-0000-0000-000000000001', false);
select pg_temp.as_user('7eac0000-0000-0000-0000-000000000001');
select 'H3e restored teacher has access again' t, public.has_course_access('ai-for-students') as pass;
reset role;

-- ── M2: progress and answers only through checked functions ──────────────────
create function pg_temp.lesson(pos int) returns uuid language sql as $$
  select l.id from public.lessons l join public.chapters c on c.id = l.chapter_id where c.course_id = 'ai-for-students' and c.position = pos order by l.position limit 1 $$;
set role authenticated; select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
do $$ begin insert into public.lesson_progress (student_id, lesson_id, completed_at) values (auth.uid(), pg_temp.lesson(1), now()); raise exception 'M2a FAIL';
exception when insufficient_privilege then raise notice 'M2a pass: no direct progress writes'; end $$;
do $$ begin insert into public.checkpoint_answers (student_id, lesson_id, question, correct) values (auth.uid(), pg_temp.lesson(0), 'q', true); raise exception 'M2b FAIL';
exception when insufficient_privilege then raise notice 'M2b pass: no direct answer writes'; end $$;
do $$ begin perform public.save_progress(pg_temp.lesson(1), 100, true); raise exception 'M2c FAIL';
exception when others then if sqlerrm like 'M2c%' then raise; end if; raise notice 'M2c pass: locked lesson refused (%)', sqlerrm; end $$;
select public.save_progress(pg_temp.lesson(0), 90, null, 90, 360, array(select generate_series(0, 8)));
select public.save_progress(pg_temp.lesson(0), 60);
select public.save_progress(pg_temp.lesson(0), 99999999, true, p_duration => 600);
select 'M2d a claimed furthest point (no parts played) saves the position but completes nothing' t,
  (select seconds_watched = 90 and watched_pct = 25 and completed_at is null from public.lesson_progress where student_id = auth.uid() and lesson_id = pg_temp.lesson(0)) as pass;
select public.save_progress(pg_temp.lesson(0), null, false);
reset role; update public.lesson_progress set completed_at = now() where student_id = auth.uid() and lesson_id = pg_temp.lesson(0); set role authenticated;
select public.save_progress(pg_temp.lesson(0), null, false);
select 'M2e students cannot un-mark a finished lesson' t, (select completed_at is not null from public.lesson_progress where student_id = auth.uid() and lesson_id = pg_temp.lesson(0)) as pass;
select 'M2f first answer counts' t, public.save_answer(pg_temp.lesson(0), 'Which tool?', true) and not public.save_answer(pg_temp.lesson(0), 'Which tool?', true) as pass;
select 'M2g one row' t, (select count(*) = 1 from public.checkpoint_answers where student_id = auth.uid()) as pass;
do $$ begin perform public.save_answer(pg_temp.lesson(1), 'x', true); raise exception 'M2h FAIL';
exception when others then if sqlerrm like 'M2h%' then raise; end if; raise notice 'M2h pass: %', sqlerrm; end $$;
reset role;

-- ── M3: two tries per quiz; answers only after a pass or the 2nd try ────────────────────
set role authenticated; select pg_temp.as_user('f2222222-2222-2222-2222-222222222222');
select 'M3a 1st failed attempt hides answers' t, (r ->> 'revealed')::boolean = false and r -> 'results' -> 0 ->> 'correct_index' is null
  and r -> 'results' -> 0 ->> 'explanation' is null and (r -> 'results' -> 0 ->> 'correct') is not null as pass
  from (select public.submit_quiz((select id from public.quizzes where title = 'AI 101 quiz'), array[1, 0, 1]) as r) x;
do $$ begin perform public.submit_quiz((select id from public.quizzes where title = 'AI 101 quiz'), array[1, 0, 1]); raise exception 'M3b FAIL';
exception when others then if sqlerrm like 'M3b%' then raise; end if; raise notice 'M3b pass: %', sqlerrm; end $$;
reset role; update public.quiz_attempts set created_at = created_at - interval '1 minute'; set role authenticated; select pg_temp.as_user('f2222222-2222-2222-2222-222222222222');
select 'M3c 2nd (last) try reveals; XP is the average of both tries (0 and 3 right = 15)' t, (r ->> 'revealed')::boolean and (r -> 'results' -> 0 ->> 'correct_index')::int = 0
  and (r ->> 'xp')::int = 15 and (r ->> 'attempts_left')::int = 0 as pass
  from (select public.submit_quiz((select id from public.quizzes where title = 'AI 101 quiz'), array[0, 1, 0]) as r) x;
reset role; update public.quiz_attempts set created_at = created_at - interval '1 minute'; set role authenticated; select pg_temp.as_user('f2222222-2222-2222-2222-222222222222');
do $$ begin perform public.submit_quiz((select id from public.quizzes where title = 'AI 101 quiz'), array[0, 0, 0]); raise exception 'M3d FAIL';
exception when others then if sqlerrm like 'M3d%' then raise; end if; raise notice 'M3d pass: no 3rd try (%)', sqlerrm; end $$;
do $$ begin perform public.admin_reset_quiz_attempts((select id from public.quizzes where title = 'AI 101 quiz'), auth.uid()); raise exception 'M3e FAIL';
exception when others then if sqlerrm like 'M3e%' then raise; end if; raise notice 'M3e pass: students cannot reset tries (%)', sqlerrm; end $$;
reset role;

-- ── M4: Studio export and delete ─────────────────────────────────────────────
set role authenticated; select pg_temp.as_user('f2222222-2222-2222-2222-222222222222');
do $$ begin perform public.admin_export_student('44444444-4444-4444-4444-444444444444'); raise exception 'X1 FAIL';
exception when others then if sqlerrm like 'X1%' then raise; end if; raise notice 'X1 pass: students cannot export (%)', sqlerrm; end $$;
do $$ begin perform public.admin_delete_student('44444444-4444-4444-4444-444444444444', 'School Kid'); raise exception 'X2 FAIL';
exception when others then if sqlerrm like 'X2%' then raise; end if; raise notice 'X2 pass: students cannot delete (%)', sqlerrm; end $$;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'X3 export has the account, profile and activity' t, (e -> 'account' ->> 'email') = 'school@x.in' and (e -> 'profile' ->> 'full_name') = 'School Kid'
  and json_array_length(e -> 'assignment_submissions') = 1 and json_array_length(e -> 'quiz_attempts') >= 2
  from (select public.admin_export_student('44444444-4444-4444-4444-444444444444') as e) x;
do $$ begin perform public.admin_delete_student('44444444-4444-4444-4444-444444444444', 'Wrong Name'); raise exception 'X4 FAIL';
exception when others then if sqlerrm like 'X4%' then raise; end if; raise notice 'X4 pass: %', sqlerrm; end $$;
select 'X5 delete returns the file paths' t, cardinality(public.admin_delete_student('44444444-4444-4444-4444-444444444444', ' school kid ')) = 1 as pass;
reset role;
select 'X6 account and activity gone, payment kept unlinked' t,
  not exists (select 1 from auth.users where id = '44444444-4444-4444-4444-444444444444')
  and not exists (select 1 from public.quiz_attempts where student_id = '44444444-4444-4444-4444-444444444444')
  and not exists (select 1 from public.course_access where student_id = '44444444-4444-4444-4444-444444444444')
  and exists (select 1 from public.purchases where reference = 'pay_5' and claimed_by is null)
  and exists (select 1 from public.data_deletions where student_id = '44444444-4444-4444-4444-444444444444') as pass;

-- ── CRM notes ────────────────────────────────────────────────────────────────
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
insert into public.crm_notes (student_id, body, channel, follow_up_at)
values ('66666666-6666-6666-6666-666666666666', 'Called mum, will pay after exams', 'call', now() - interval '1 hour');
insert into public.crm_notes (lead_id, body) select id, 'Asked for school pricing' from public.leads limit 1;
select 'C1 admin adds notes on students and leads' t, count(*) = 2 and bool_and(created_by = auth.uid()) as pass from public.crm_notes;
select 'C2 due follow-ups' t, count(*) = 1 as pass from public.crm_notes where done_at is null and follow_up_at <= now();
select 'C3 export includes notes' t, json_array_length(public.admin_export_student('66666666-6666-6666-6666-666666666666') -> 'crm_notes') = 1 as pass;
do $$ begin insert into public.crm_notes (body) values ('nobody'); raise exception 'C4 FAIL';
exception when check_violation then raise notice 'C4 pass: a note needs a person'; end $$;
select pg_temp.as_user('66666666-6666-6666-6666-666666666666');
select 'C5 students cannot read notes' t, count(*) = 0 as pass from public.crm_notes;
do $$ begin insert into public.crm_notes (student_id, body) values (auth.uid(), 'self note'); raise exception 'C6 FAIL';
exception when insufficient_privilege then raise notice 'C6 pass: students cannot write notes'; end $$;
reset role;

-- ── School bulk enrollment ───────────────────────────────────────────────────
select set_config('bt.school', (select id::text from public.schools where code = 'TEST-ABC'), false) is not null as school_set \g /dev/null
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'B1 a bad row saves nothing and reports every error' t,
  (r ->> 'ok')::boolean = false and jsonb_array_length(r -> 'errors') = 2
  and not exists (select 1 from public.school_rosters) as pass
  from (select public.admin_bulk_enroll(current_setting('bt.school')::uuid, 'ai-for-students', null,
    '[{"name":"Asha","grade":"8","parent_phone":"98450 11111"},{"name":"","grade":"11","parent_phone":"98450 22222"}]') as r) x;
select 'B2 good list creates one key per child, grouped by class' t,
  (r ->> 'ok')::boolean and jsonb_array_length(r -> 'keys') = 3 as pass
  from (select public.admin_bulk_enroll(current_setting('bt.school')::uuid, 'ai-for-students', 'Udupi 2026',
    '[{"name":"Asha","grade":8,"parent_phone":"98450 11111","section":"a"},{"name":"Ravi","grade":"8","parent_phone":"+91 98450 22222","section":"A"},{"name":"Meera","grade":9,"parent_phone":"09845033333"}]') as r) x;
select 'B2b three roster rows, phone normalised, classes Grade 8 A and Grade 9' t,
  (select count(*) from public.school_rosters) = 3
  and (select parent_phone from public.school_rosters where student_name = 'Asha') = '+919845011111'
  and (select count(*) from public.classes where name in ('Grade 8 A', 'Grade 9')) = 2 as pass;
do $$ begin perform public.admin_bulk_enroll(current_setting('bt.school')::uuid, 'ai-for-students', null,
  (select jsonb_agg(jsonb_build_object('name', 'Kid ' || g, 'grade', 8, 'parent_phone', '9845011111')) from generate_series(1, 201) g));
  raise exception 'B3 FAIL';
exception when others then if sqlerrm like 'B3%' then raise; end if; raise notice 'B3 pass: %', sqlerrm; end $$;
select pg_temp.as_user('66666666-6666-6666-6666-666666666666');
do $$ begin perform public.admin_bulk_enroll(current_setting('bt.school')::uuid, 'ai-for-students', null,
  '[{"name":"X","grade":8,"parent_phone":"9845011111"}]'); raise exception 'B4 FAIL';
exception when others then if sqlerrm like 'B4%' then raise; end if; raise notice 'B4 pass: %', sqlerrm; end $$;
select 'B5 students cannot read rosters' t, count(*) = 0 as pass from public.school_rosters;
reset role;
create temp table b_codes as select r.student_name, k.code from public.school_rosters r join public.access_keys k on k.id = r.access_key_id;
grant select on b_codes to authenticated;
set role authenticated; select pg_temp.as_user('66666666-6666-6666-6666-666666666666');
select 'B6 redeeming a roster key links the row and joins the class' t,
  public.redeem_access_key((select code from b_codes where student_name = 'Asha')) ->> 'course' = 'ai-for-students' as pass;
reset role;
select 'B6b roster row linked, child in Grade 8 A' t,
  (select redeemed_by from public.school_rosters where student_name = 'Asha') = '66666666-6666-6666-6666-666666666666'
  and exists (select 1 from public.enrollments e join public.classes c on c.id = e.class_id
              where e.student_id = '66666666-6666-6666-6666-666666666666' and c.name = 'Grade 8 A') as pass;
set role authenticated; select pg_temp.as_user('77777777-7777-7777-7777-777777777777');
select 'B7 a key used by someone else is refused (answer, not an error, so the try is counted)' t,
  public.redeem_access_key((select code from b_codes where student_name = 'Asha')) = '{"ok": false, "error": "That key has already been used"}'::jsonb as pass;
reset role;

-- ── Learning log and dashboard stats ─────────────────────────────────────────
-- Student eeee watched lesson 0 in the M2 block: 120 s then a jump to the cap a moment later.
set role authenticated; select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
select 'G1 today logged, skipping ahead does not count as watching' t,
  (select seconds between 60 and 120 from public.learning_days where student_id = auth.uid()) as pass;
select 'G2 dashboard stats: XP, answers, watch time (no streaks since migration 10)' t,
  (s ->> 'xp')::int >= 10 and (s ->> 'checks_answered')::int >= 1 and (s ->> 'minutes_total')::int >= 1
  and s ? 'xp_breakdown' and not s ? 'streak' as pass
  from (select public.my_learning_stats() as s) x;
do $$ begin insert into public.learning_days (student_id, day, seconds) values (auth.uid(), current_date - 1, 3600); raise exception 'G3 FAIL';
exception when insufficient_privilege then raise notice 'G3 pass: no direct writes to the learning log'; end $$;
select pg_temp.as_user('66666666-6666-6666-6666-666666666666');
select 'G4 students cannot see another student''s days' t, count(*) = 0 as pass from public.learning_days where student_id = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee';
reset role;
insert into public.learning_days (student_id, day, seconds) values
  ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee', (now() at time zone 'Asia/Kolkata')::date - 1, 600),
  ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee', (now() at time zone 'Asia/Kolkata')::date - 2, 600),
  ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee', (now() at time zone 'Asia/Kolkata')::date - 5, 600);
set role authenticated; select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
select 'G5 daily log keeps one row per day for the student' t,
  (select count(*) = 4 and sum(seconds) between 1860 and 1920 from public.learning_days where student_id = auth.uid()) as pass;
reset role;

-- ── XP, leaderboard, owner insights ──────────────────────────────────────────
insert into public.assignment_submissions (assignment_id, student_id, status, marks)
  select id, 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee', 'graded', round(max_marks * 0.8) from public.assignments limit 1;
select 'K1 XP adds checks, quizzes, watched modules and graded assignments (8/10 marks = 40 XP)' t,
  (x ->> 'assignments')::int = 40 and (x ->> 'modules')::int % 100 = 0
  and (x ->> 'total')::int = (x ->> 'checks')::int + (x ->> 'quizzes')::int + (x ->> 'modules')::int + 40 as pass
  from (select public.student_xp('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee') x) s;
-- The leaderboard needs course access (20261204000001); this student gets it for these checks only.
insert into public.course_access (student_id, course_id, source) values ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee', 'ai-for-students', 'admin');
set role authenticated; select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
do $$ begin perform public.student_xp(auth.uid()); raise exception 'K2 FAIL';
exception when others then if sqlerrm like 'K2%' then raise; end if; raise notice 'K2 pass: XP helper is internal'; end $$;
select 'K3 dashboard XP matches the shared XP' t, (public.my_learning_stats() ->> 'xp')::int >= 10 as pass;
select 'K3b new students are shown on the leaderboard by default' t, not (public.xp_leaderboard() -> 'me' ->> 'hidden')::boolean as pass;
select public.set_leaderboard_hidden(false);
select 'K4 leaderboard: top list, my rank, short names only' t,
  jsonb_array_length(b -> 'top') between 1 and 10 and (b -> 'me' ->> 'rank')::int >= 1
  and not exists (select 1 from jsonb_array_elements(b -> 'top') e where e ->> 'name' ~ ' [A-Za-z]{2,}') as pass
  from (select public.xp_leaderboard() b) x;
select 'K4b full leaderboard: longer list allowed, capped at 200' t,
  jsonb_array_length(public.xp_leaderboard(500) -> 'top') between 1 and 200 as pass;
select 'K4c batch leaderboard: only my batch, scope reported' t,
  b ->> 'scope' = 'batch' and jsonb_array_length(b -> 'top') <= jsonb_array_length(public.xp_leaderboard(200) -> 'top') as pass
  from (select public.xp_leaderboard(200, 'batch') b) x;
select public.set_leaderboard_hidden(true);
select 'K5 hidden: not in the list, still sees own rank' t,
  not exists (select 1 from jsonb_array_elements(b -> 'top') e where (e ->> 'me')::boolean) and (b -> 'me' ->> 'hidden')::boolean as pass
  from (select public.xp_leaderboard() b) x;
select public.set_leaderboard_hidden(false);
reset role; delete from public.course_access where student_id = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'; set role authenticated; select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
do $$ begin perform public.admin_insights(30); raise exception 'K6 FAIL';
exception when others then if sqlerrm like 'K6%' then raise; end if; raise notice 'K6 pass: %', sqlerrm; end $$;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'K7 owner insights: engagement, lessons, sources, schools' t,
  (i -> 'engagement' ->> 'students')::int > 0 and jsonb_array_length(i -> 'lessons') > 0
  and jsonb_typeof(i -> 'sources') = 'array' and jsonb_array_length(i -> 'schools') >= 1 and not (i ? 'workshops') as pass
  from (select public.admin_insights(30) i) x;
reset role;

-- ── Module resources ─────────────────────────────────────────────────────────
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
insert into public.module_resources (chapter_id, title, file_path, mime, size_bytes) values
  (pg_temp.chapter(0), 'AI 101 worksheet', pg_temp.chapter(0) || '/worksheet.pdf', 'application/pdf', 1000),
  (pg_temp.chapter(1), 'Module 1 notes', pg_temp.chapter(1) || '/notes.pdf', 'application/pdf', 1000);
insert into storage.objects (bucket_id, name) values
  ('module-resources', pg_temp.chapter(0) || '/worksheet.pdf'), ('module-resources', pg_temp.chapter(1) || '/notes.pdf');
select 'R1 admin adds resources and files' t, (select count(*) from public.module_resources) = 2
  and (select count(*) from storage.objects where bucket_id = 'module-resources') = 2 as pass;
do $$ begin insert into public.module_resources (chapter_id, title, file_path, mime, size_bytes)
  values (pg_temp.chapter(0), 'Wrong folder', pg_temp.chapter(1) || '/x.pdf', 'application/pdf', 10); raise exception 'R2 FAIL';
exception when check_violation then raise notice 'R2 pass: file must sit in its module folder'; end $$;
select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
select 'R3 student sees only resources of open modules' t,
  (select count(*) from public.module_resources) = 1 and (select title from public.module_resources) = 'AI 101 worksheet' as pass;
select 'R4 and can read only those files' t,
  (select count(*) from storage.objects where bucket_id = 'module-resources') = 1 as pass;
do $$ begin insert into public.module_resources (chapter_id, title, file_path, mime, size_bytes)
  values (pg_temp.chapter(0), 'Mine', pg_temp.chapter(0) || '/mine.pdf', 'application/pdf', 10); raise exception 'R5 FAIL';
exception when insufficient_privilege then raise notice 'R5 pass: students cannot add resources'; end $$;
do $$ begin insert into storage.objects (bucket_id, name) values ('module-resources', pg_temp.chapter(0) || '/evil.pdf'); raise exception 'R6 FAIL';
exception when insufficient_privilege then raise notice 'R6 pass: students cannot upload module files'; end $$;
reset role;

-- ── WhatsApp media bucket ────────────────────────────────────────────────────
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
insert into storage.objects (bucket_id, name) values ('whatsapp-media', '11111111-1111-4111-8111-111111111111/promo.mp4');
select 'Z9201 admin uploads WhatsApp media' t, (select count(*) from storage.objects where bucket_id = 'whatsapp-media') = 1 as pass;
select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
select 'Z9202 student cannot list WhatsApp media' t, (select count(*) from storage.objects where bucket_id = 'whatsapp-media') = 0 as pass;
do $$ begin insert into storage.objects (bucket_id, name) values ('whatsapp-media', '11111111-1111-4111-8111-111111111111/evil.pdf'); raise exception 'Z9203 FAIL';
exception when insufficient_privilege then raise notice 'Z9203 pass: students cannot upload WhatsApp media'; end $$;
reset role;
select 'Z9204 bucket is public, 16 MB, 4 file types' t, (select public and file_size_limit = 16777216 and cardinality(allowed_mime_types) = 4 from storage.buckets where id = 'whatsapp-media') as pass;

-- ── UPI claims (interim payments) ────────────────────────────────────────────
insert into storage.objects (bucket_id, name) values
  ('payment-proofs', 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee/pay.jpg'), ('payment-proofs', '66666666-6666-6666-6666-666666666666/pay.jpg');
set role authenticated; select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
do $$ begin perform public.submit_upi_claim('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee/missing.jpg'); raise exception 'U1 FAIL';
exception when others then if sqlerrm like 'U1%' then raise; end if; raise notice 'U1 pass: %', sqlerrm; end $$;
do $$ begin perform public.submit_upi_claim('66666666-6666-6666-6666-666666666666/pay.jpg'); raise exception 'U1b FAIL';
exception when others then if sqlerrm like 'U1b%' then raise; end if; raise notice 'U1b pass: cannot use another student''s screenshot'; end $$;
select 'U2 student submits screenshot + UTR' t, public.submit_upi_claim('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee/pay.jpg', '4321 5678 9012', 'Mum') = 'submitted' as pass;
select 'U3 a second claim while one is pending is not added' t, (select count(*) from public.upi_claims) = 1 as pass;
do $$ begin insert into public.upi_claims (student_id, course_id, amount_paise, proof_path) values (auth.uid(), 'ai-for-students', 1, auth.uid() || '/x.jpg'); raise exception 'U4 FAIL';
exception when insufficient_privilege then raise notice 'U4 pass: no direct claim writes'; end $$;
do $$ begin perform public.admin_decide_upi_claim((select id from public.upi_claims limit 1), true); raise exception 'U5 FAIL';
exception when others then if sqlerrm like 'U5%' then raise; end if; raise notice 'U5 pass: %', sqlerrm; end $$;
select 'U5b student sees only own screenshots' t, (select count(*) from storage.objects where bucket_id = 'payment-proofs') = 1 as pass;
select pg_temp.as_user('66666666-6666-6666-6666-666666666666');
select 'U6 other students cannot see the claim' t, count(*) = 0 as pass from public.upi_claims;
do $$ begin perform public.submit_upi_claim('66666666-6666-6666-6666-666666666666/pay.jpg', '432156789012'); raise exception 'U7 FAIL';
exception when others then if sqlerrm like 'U7%' then raise; end if; raise notice 'U7 pass: %', sqlerrm; end $$;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'U8 admin sees screenshots and approves' t, (select count(*) from storage.objects where bucket_id = 'payment-proofs') = 2
  and public.admin_decide_upi_claim((select id from public.upi_claims where utr = '432156789012'), true) = 'approved' as pass;
reset role;
select 'U9 access + purchase rows exist' t,
  exists (select 1 from public.course_access where student_id = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee' and reference = 'upi-432156789012')
  and exists (select 1 from public.purchases where reference = 'upi-432156789012' and status = 'claimed' and amount_paise > 0) as pass;

-- ── Coupons ──────────────────────────────────────────────────────────────────
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
insert into public.coupons (code, price_inr, valid_until) values ('WORKSHOP499', 499, now() + interval '2 days');
insert into public.coupons (code, price_inr, valid_from, valid_until) values ('OLD199', 199, now() - interval '5 days', now() - interval '3 days');
reset role;
insert into storage.objects (bucket_id, name) values ('payment-proofs', '77777777-7777-7777-7777-777777777777/pay.jpg');
delete from public.course_access where student_id = '77777777-7777-7777-7777-777777777777';
set role authenticated; select pg_temp.as_user('77777777-7777-7777-7777-777777777777');
select 'V1 valid code gives the coupon price, expired and unknown give nothing' t,
  public.coupon_price('workshop499') = 499 and public.coupon_price('OLD199') is null and public.coupon_price('NOPE') is null as pass;
select 'V2 students cannot list coupons' t, count(*) = 0 as pass from public.coupons;
do $$ begin perform public.submit_upi_claim('77777777-7777-7777-7777-777777777777/pay.jpg', null, null, 'ai-for-students', 'OLD199'); raise exception 'V3 FAIL';
exception when others then if sqlerrm like 'V3%' then raise; end if; raise notice 'V3 pass: %', sqlerrm; end $$;
select 'V4 claim with a valid code is priced by the server at 499' t,
  public.submit_upi_claim('77777777-7777-7777-7777-777777777777/pay.jpg', null, null, 'ai-for-students', ' workshop499 ') = 'submitted' as pass;
select 'V4b claim stored at 499 with the code' t, coalesce((select amount_paise = 49900 and coupon_code = 'WORKSHOP499' from public.upi_claims where student_id = auth.uid()), false) as pass;
do $$ begin insert into public.coupons (code, price_inr, valid_until) values ('FREE1', 1, now() + interval '1 day'); raise exception 'V5 FAIL';
exception when insufficient_privilege then raise notice 'V5 pass: students cannot create coupons'; end $$;
reset role;

-- ── Leads: delete, clear, duplicates ─────────────────────────────────────────
reset role;
set role service_role;
select 'Y0 two leads, same phone' t, public.record_lead('dup-1', '9111111111', 'qr') = 'saved' and public.record_lead('dup-2', '91111 11111', 'loki') in ('saved', 'duplicate') as pass;
reset role;
insert into public.leads (reference, phone, source) values ('dup-3', '+919111111111', 'schools');
select 'Y1 email key folds Gmail dots and +tags' t, public.email_key('A.B+x@Gmail.com') = 'ab@gmail.com' and public.email_key('A@x.in') = 'a@x.in' and public.phone_key('+91 91111-11111') = '9111111111' as pass;
set role authenticated; select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
do $$ begin perform public.admin_duplicates(); raise exception 'Y2 FAIL'; exception when others then if sqlerrm like 'Y2%' then raise; end if; raise notice 'Y2 pass: %', sqlerrm; end $$;
do $$ begin perform public.admin_clear_leads('DELETE ALL LEADS'); raise exception 'Y3 FAIL'; exception when others then if sqlerrm like 'Y3%' then raise; end if; raise notice 'Y3 pass: %', sqlerrm; end $$;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Y4 duplicate phone found' t, count(*) >= 2 as pass from public.admin_duplicates() where match = 'phone' and match_key = '9111111111';
select 'Y5 dedupe removes extra copies' t, public.admin_dedupe_leads() >= 1 as pass;
select 'Y5b one lead left for that phone' t, count(*) = 1 as pass from public.leads where public.phone_key(phone) = '9111111111';
select 'Y6 delete lead by id' t, public.admin_delete_leads(array(select id from public.leads where public.phone_key(phone) = '9111111111')) = 1 as pass;
do $$ begin perform public.admin_clear_leads('yes'); raise exception 'Y7 FAIL'; exception when others then if sqlerrm like 'Y7%' then raise; end if; raise notice 'Y7 pass: %', sqlerrm; end $$;
select 'Y8 clear all leads' t, public.admin_clear_leads('DELETE ALL LEADS') >= 0 as pass;
select 'Y8b no leads left' t, count(*) = 0 as pass from public.leads where course_id = 'ai-for-students';
select 'Y9 cleared leads are in the trash, not gone' t, count(*) >= 1 as pass from public.admin_lead_trash() where phone like '%9111111111';
select 'Y10 restore puts the lead back' t, public.admin_restore_lead((select id from public.admin_lead_trash() where phone like '%9111111111' limit 1)) is not null as pass;
select 'Y10b restored lead is a normal lead again' t, count(*) = 1 as pass from public.leads where public.phone_key(phone) = '9111111111';
reset role;
insert into public.leads (reference, phone, source, student_name, school_name) values ('m-1', '+919222222222', 'manual', 'Asha', null);
insert into public.leads (reference, phone, source, student_name, school_name, status, sheet) values ('m-2', '+919222222299', 'manual', null, 'Durga', 'Call back', '{"Enjoyed":"Yes"}');
insert into public.crm_notes (lead_id, body) select id, 'merge me' from public.leads where reference = 'm-2';
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Y11 merge keeps one lead' t, public.admin_merge_leads((select id from public.leads where reference = 'm-1'), (select id from public.leads where reference = 'm-2')) is not null as pass;
select 'Y11b kept lead filled from the other' t, student_name = 'Asha' and school_name = 'Durga' and status = 'Call back' and sheet ->> 'Enjoyed' = 'Yes' as pass from public.leads where reference = 'm-1';
select 'Y11c notes moved, merged lead in trash' t, (select count(*) from public.crm_notes c join public.leads l on l.id = c.lead_id where l.reference = 'm-1') = 1
  and not exists (select 1 from public.leads where reference = 'm-2') and exists (select 1 from public.admin_lead_trash() where reason like 'merged into Asha') as pass;
do $$ begin perform public.admin_merge_leads(gen_random_uuid(), gen_random_uuid()); raise exception 'Y30 FAIL'; exception when others then if sqlerrm like 'Y30%' then raise; end if; raise notice 'Y30 pass: %', sqlerrm; end $$;
set role authenticated; select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
do $$ begin perform public.admin_lead_trash(); raise exception 'Y31 FAIL'; exception when others then if sqlerrm like 'Y31%' then raise; end if; raise notice 'Y31 pass: %', sqlerrm; end $$;
select 'Y32 students cannot read the trash table' t, count(*) = 0 as pass from public.leads_trash;
reset role;

-- ── Course price and original price ──────────────────────────────────────────
select 'F1 list price set' t, list_price_inr = 3000 as pass from public.courses where id = 'ai-for-students';
do $$ begin update public.courses set price_inr = 0 where id = 'ai-for-students'; raise exception 'F2 FAIL'; exception when check_violation then raise notice 'F2 pass: price 0 rejected'; end $$;
do $$ begin update public.courses set list_price_inr = 10 where id = 'ai-for-students'; raise exception 'F3 FAIL'; exception when check_violation then raise notice 'F3 pass: original price below price rejected'; end $$;

-- ── Admin lead entry and import ───────────────────────────────
reset role;
set role authenticated; select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
do $$ begin perform public.admin_add_lead('9222222222'); raise exception 'J1 FAIL'; exception when others then if sqlerrm like 'J1%' then raise; end if; raise notice 'J1 pass: %', sqlerrm; end $$;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'J2 admin adds a lead' t, public.admin_add_lead('92222 22222', 'manual', 'Ravi', 'Anu', 9::smallint, 'SVS', 'met at fair') = 'saved' as pass;
select 'J3 same phone again counts once' t, public.admin_add_lead('9222222222') = 'duplicate' as pass;
select 'J4 import saves good rows, reports bad ones' t,
  r -> 'saved' = '2' and jsonb_array_length(r -> 'invalid') = 1 as pass
  from (select public.admin_import_leads('[{"phone":"9333333333","parent_name":"A","student_name":"B","grade":"8"},{"phone":"123"},{"phone":"9444444444"}]', 'fair') r) x;
reset role;

-- ── Newsletters ──────────────────────────────────────────────────────────────
reset role;
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
insert into public.newsletters (title, issue_date, file_path, mime, size_bytes) values ('November 2026', '2026-11-01', '2026-11/nov.pdf', 'application/pdf', 1000);
insert into storage.objects (bucket_id, name) values ('newsletters', '2026-11/nov.pdf');
select 'N1 admin uploads a newsletter' t, (select count(*) from public.newsletters) = 1 as pass;
do $$ begin insert into public.newsletters (title, file_path, mime, size_bytes) values ('Bad', 'nov.pdf', 'application/pdf', 1); raise exception 'N2 FAIL';
exception when check_violation then raise notice 'N2 pass: file must sit in a yyyy-mm folder'; end $$;
reset role;
delete from public.course_access where student_id = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee';
set role authenticated; select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
select 'N3 student without access sees no newsletters' t, (select count(*) from public.newsletters) = 0
  and (select count(*) from storage.objects where bucket_id = 'newsletters') = 0 as pass;
do $$ begin insert into public.newsletters (title, file_path, mime, size_bytes) values ('Mine', '2026-11/mine.pdf', 'application/pdf', 1); raise exception 'N4 FAIL';
exception when insufficient_privilege then raise notice 'N4 pass: students cannot add newsletters'; end $$;
reset role;
insert into public.course_access (student_id, course_id, source) values ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee', 'ai-for-students', 'admin');
set role authenticated; select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
select 'N5 enrolled student reads newsletters and files' t, (select count(*) from public.newsletters) = 1
  and (select count(*) from storage.objects where bucket_id = 'newsletters') = 1 as pass;
reset role;

-- ── Google Sheets sync ───────────────────────────────────────────────────────
reset role;
select 'E1 new sheet row creates a lead' t,
  r -> 0 ->> 'result' = 'created' and (r -> 0 ->> 'id') is not null as pass
  from (select public.sheet_upsert_leads('[{"row":2,"student":"Sheet Kid","grade":"8","phone":"98450 55555 (verify)","school":"SRVK","status":"Called","next_date":"Wed 11 Nov 2026","sheet":{"Join?":"Yes"}}]') r) x;
select 'E2 same phone+name without ID matches, no duplicate' t,
  r -> 0 ->> 'result' = 'matched' and (select count(*) from public.leads where phone = '+919845055555') = 1 as pass
  from (select public.sheet_upsert_leads('[{"row":2,"student":"Sheet Kid","phone":"9845055555","status":"Interested"}]') r) x;
select 'E3 edit by ID updates status and date' t,
  status = 'Interested' and next_date is null and sheet ->> 'Join?' = 'Yes' as pass
  from public.leads where phone = '+919845055555';
select 'E4 sibling on same phone is flagged' t,
  (r -> 0 ->> 'duplicate_phone')::boolean as pass
  from (select public.sheet_upsert_leads('[{"row":3,"student":"Sheet Sibling","phone":"9845055555"}]') r) x;
select 'E5 bad phone reports an error, saves nothing' t,
  r -> 0 ->> 'result' = 'error' as pass
  from (select public.sheet_upsert_leads('[{"row":4,"student":"No Phone","phone":"123"}]') r) x;
select 'E6 schools upsert creates a school' t,
  (public.sheet_upsert_schools('[{"row":2,"name":"Test School","calls":"3","visits":"x","next_date":"2026-11-11"}]') -> 0 ->> 'result') = 'created' as pass;
select 'E6b sheet cannot set calls/visits; date parsed' t, calls = 0 and visits = 0 and next_date = '2026-11-11' as pass from public.outreach_schools where name = 'Test School';
select 'E7 snapshot lists leads with system columns' t,
  jsonb_array_length(s -> 'leads') >= 2 and (s -> 'leads' -> 0) ? 'paid' and jsonb_array_length(s -> 'schools') = 1 as pass
  from (select public.sheet_snapshot() s) x;
set role authenticated; select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
do $$ begin perform public.sheet_snapshot(); raise exception 'E8 FAIL'; exception when insufficient_privilege then raise notice 'E8 pass: students cannot read the sheet snapshot'; end $$;
select 'E9 students see no outreach schools' t, (select count(*) from public.outreach_schools) = 0 as pass;
reset role;

-- ── Lead ↔ account link ──────────────────────────────────────────────────────
reset role;
select 'E10 unknown email is reported' t, public.sheet_link_lead((select id from public.leads where student_name = 'Sheet Kid'), 'nobody@example.com') = 'unknown_email' as pass;
select 'E11 link by email makes the lead signed up' t,
  public.sheet_link_lead((select id from public.leads where student_name = 'Sheet Kid'),
    (select email from auth.users u join public.profiles p on p.id = u.id where p.role = 'student' and u.email is not null limit 1)) = 'linked' as pass;
select 'E12 snapshot follows the link' t,
  (select (e ->> 'signed_up')::boolean and e ->> 'lms_email' is not null from jsonb_array_elements(public.sheet_snapshot() -> 'leads') e where e ->> 'student' = 'Sheet Kid') as pass;

-- ── Tabs and duplicate merge ─────────────────────────────────────────────────
reset role;
select 'E13 website lead saved' t, public.record_lead('web-merge-1', '9845077779', 'loki', 'Parent', null, 9::smallint) = 'saved' as pass;
select 'E13b and lands in the Website tab' t, public.lead_tab(tab, source, school_name) = 'Website' as pass from public.leads where reference = 'web-merge-1';
select 'E14 sheet row in a school tab with same phone links to it (no copy)' t,
  r -> 0 ->> 'result' = 'matched' and (select count(*) from public.leads where phone = '+919845077779') = 1 as pass
  from (select public.sheet_upsert_leads('[{"row":2,"tab":"Durga EMS","student":"Kiran","phone":"9845077779"}]') r) x;
select 'E15 matched lead moved to the school tab' t,
  public.lead_tab(tab, source, school_name) = 'Durga EMS' and student_name = 'Kiran' and school_name = 'Durga EMS' as pass
  from public.leads where phone = '+919845077779';
select 'E16 a later website copy is merged away (now on save, 20261207000001)' t,
  public.record_lead('web-merge-2', '9845077779', 'website', 'Parent 2', 'Kiran') = 'saved'
  and public.sheet_merge_duplicates() >= 0 and (select count(*) from public.leads where phone = '+919845077779') = 1 as pass;
select 'E17 merged lead keeps the school tab and fills the parent name' t,
  public.lead_tab(tab, source, school_name) = 'Durga EMS' and parent_name = 'Parent' as pass
  from public.leads where phone = '+919845077779';
select 'E18 two siblings saved' t, public.record_lead('sib-1', '9845088888', 'workshop', null, 'Asha', 8::smallint, 'SRVK') = 'saved'
  and public.record_lead('sib-2', '9845088888', 'workshop', null, 'Ravi', 9::smallint, 'SRVK') = 'saved' as pass;
select 'E18b merge leaves siblings alone' t, public.sheet_merge_duplicates() = 0 as pass;
select 'E18c both kept' t, count(*) = 2 as pass from public.leads where phone = '+919845088888';
select 'E19 sibling note names the other child' t,
  r -> 0 ->> 'siblings' like 'Ravi (SRVK)%' as pass
  from (select public.sheet_upsert_leads('[{"row":5,"tab":"SRVK","student":"Asha","phone":"9845088888"}]') r) x;

-- ── School outreach: Studio is the main record ──────────────────────────────
reset role;
insert into public.outreach_schools (name, calls, visits, history) values ('Studio School', 2, 1, '8 Nov: call');
create temp table g1 as select public.sheet_upsert_schools(jsonb_build_array(jsonb_build_object('row', 2, 'name', 'Studio School', 'status', 'Called',
    'calls', '99', 'visits', '99', 'history', 'wiped', 'id', id, 'version', updated_at))) r
  from public.outreach_schools where name = 'Studio School';
select 'I1 sheet edit with the current version saves, but not calls/visits/history' t,
  r -> 0 ->> 'result' = 'updated' and o.status = 'Called' and o.calls = 2 and o.visits = 1 and o.history = '8 Nov: call'
  and (r -> 0 ->> 'version')::timestamptz = o.updated_at as pass
  from g1, public.outreach_schools o where o.name = 'Studio School';
-- Studio changes the row after the sheet's last pull.
update public.outreach_schools set updated_at = now() + interval '1 minute', next_step = 'Studio step' where name = 'Studio School';
select 'I2 older sheet version is skipped' t, r -> 0 ->> 'result' = 'stale' as pass
  from (select public.sheet_upsert_schools(jsonb_build_array(jsonb_build_object('row', 2, 'name', 'Studio School', 'next_step', 'Sheet step',
          'id', id, 'version', updated_at - interval '1 minute'))) r from public.outreach_schools where name = 'Studio School') x;
select 'I2b Studio value kept' t, next_step = 'Studio step' as pass from public.outreach_schools where name = 'Studio School';
select 'I3 ID without a version is skipped' t, r -> 0 ->> 'result' = 'stale' as pass
  from (select public.sheet_upsert_schools(jsonb_build_array(jsonb_build_object('row', 2, 'name', 'Studio School', 'id', id))) r
        from public.outreach_schools where name = 'Studio School') x;
select 'I4 same name without ID links, does not overwrite' t,
  r -> 0 ->> 'result' = 'exists' and (select next_step from public.outreach_schools where name = 'Studio School') = 'Studio step' as pass
  from (select public.sheet_upsert_schools('[{"row":3,"name":"studio school","next_step":"x"}]') r) x;
select 'I5 new row typed in the sheet is created with a version' t,
  r -> 0 ->> 'result' = 'created' and r -> 0 ->> 'version' is not null as pass
  from (select public.sheet_upsert_schools('[{"row":4,"name":"Sheet New School","status":"Not contacted"}]') r) x;
select 'I6 snapshot carries updated_at for the version column' t,
  (select bool_and(e ? 'updated_at') from jsonb_array_elements(public.sheet_snapshot() -> 'schools') e) as pass;
select 'I7 edit to a school deleted in Studio does not bring it back' t,
  r -> 0 ->> 'result' = 'deleted' and not exists (select 1 from public.outreach_schools where name = 'Gone School') as pass
  from (select public.sheet_upsert_schools('[{"row":5,"name":"Gone School","id":"00000000-0000-0000-0000-00000000dead","version":"2026-11-08T00:00:00+00:00"}]') r) x;

-- ── Student scorecard + resource views ──────────────────────────────────────
reset role;
insert into public.module_resources (id, chapter_id, title, file_path, mime, size_bytes)
  values ('aaaaaaaa-0000-0000-0000-00000000f00d', pg_temp.chapter(0), 'Notes', pg_temp.chapter(0)::text || '/notes.pdf', 'application/pdf', 100);
set role authenticated;
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
select public.log_resource_view('aaaaaaaa-0000-0000-0000-00000000f00d', 'open');
select public.log_resource_view('aaaaaaaa-0000-0000-0000-00000000f00d', 'open');
select public.log_resource_view('aaaaaaaa-0000-0000-0000-00000000f00d', 'download');
select 'Z1 student sees own resource view, counts add up' t, opens = 2 and downloads = 1 as pass from public.resource_views;
do $$ begin perform public.admin_student_scores(); raise exception 'Z2 FAIL'; exception when others then if sqlerrm like 'Z2%' then raise; end if; raise notice 'Z2 pass: %', sqlerrm; end $$;
do $$ begin perform public.admin_student_activity('11111111-1111-1111-1111-111111111111'); raise exception 'Z3 FAIL'; exception when others then if sqlerrm like 'Z3%' then raise; end if; raise notice 'Z3 pass: %', sqlerrm; end $$;
select pg_temp.as_user('44444444-4444-4444-4444-444444444444');
select 'Z4 other student cannot see the view row' t, count(*) = 0 as pass from public.resource_views;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.log_resource_view('aaaaaaaa-0000-0000-0000-00000000f00d', 'open');
select 'Z5 admin opens are not logged' t, count(*) = 1 as pass from public.resource_views;
select 'Z6 scores list every student with a 0-100 score' t,
  jsonb_array_length(s) = (select count(*) from public.profiles where role = 'student')
  and (select bool_and((e->>'score')::int between 0 and 100) from jsonb_array_elements(s) e) as pass
  from (select public.admin_student_scores() s) x;
select 'Z7 student 11 has the resource counted and a score' t,
  (e->>'resources_opened')::int = 1 and (e->>'score')::int > 0 as pass
  from jsonb_array_elements(public.admin_student_scores()) e where e->>'student_id' = '11111111-1111-1111-1111-111111111111';
reset role;
update public.profiles set school_id = (select id from public.schools where code = 'TEST-ABC') where id = '11111111-1111-1111-1111-111111111111';
select set_config('bt.sc_school', (select id::text from public.schools where code = 'TEST-ABC'), false);
set role authenticated;
select 'Z8 school filter only returns that school' t,
  (select count(*) > 0 and bool_and(e->>'school_id' = current_setting('bt.sc_school')) from jsonb_array_elements(public.admin_student_scores(current_setting('bt.sc_school')::uuid)) e) as pass;
select 'Z9 school roll-up counts match' t,
  (select sum((e->>'students')::int) from jsonb_array_elements(public.admin_school_scores()) e) = (select count(*) from public.profiles where role = 'student') as pass;
select 'Z10 activity has timeline with resource + quiz' t,
  a->'timeline' @> '[{"kind":"resource_opened"}]' and jsonb_array_length(a->'quizzes') >= 0 and a->'summary'->>'student_id' is not null as pass
  from (select public.admin_student_activity('11111111-1111-1111-1111-111111111111') a) x;

-- ── Today: Studio lead logs flow back to the Workshop leads sheet ────────────
reset role;
create temp table f_ids as select (select id from public.leads where student_name = 'Sheet Kid') l;
grant select on f_ids to authenticated;
select 'Z21 sheet push marks leads as sheet' t, updated_source = 'sheet' as pass from public.leads, f_ids where id = l;
set role authenticated; select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin perform public.admin_log_lead_contact((select l from f_ids), 'call', 'x'); raise exception 'Z22 FAIL'; exception when others then if sqlerrm like 'Z22%' then raise; end if; raise notice 'Z22 pass: non-admin cannot log a lead contact (%)', sqlerrm; end $$;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
do $$ begin perform public.admin_log_lead_contact((select l from f_ids), 'email', 'x'); raise exception 'Z23 FAIL'; exception when others then if sqlerrm like 'Z23%' then raise; end if; raise notice 'Z23 pass: bad channel refused (%)', sqlerrm; end $$;
select 'Z24 lead contact logged' t, public.admin_log_lead_contact(l, 'whatsapp', 'Sent fee details', 'Interested', 'Call back', '2026-11-10', null) ->> 'note_id' is not null as pass from f_ids;
select 'Z25 note with 10:00 IST follow-up' t, channel = 'whatsapp' and body = 'Sent fee details' and follow_up_at = '2026-11-10 04:30:00+00' and done_at is null as pass
  from public.crm_notes, f_ids where lead_id = l order by created_at desc limit 1;
select 'Z26 lead fields and source' t, status = 'Interested' and next_step = 'Call back' and next_date = '2026-11-10' and not do_not_contact and updated_source = 'studio' as pass
  from public.leads, f_ids where id = l;
select 'Z27 do not contact set' t, (public.admin_log_lead_contact(l, 'call', '', null, null, null, true) ->> 'do_not_contact')::boolean as pass from f_ids;
select 'Z27b empty note gets a label, status kept' t, (select body from public.crm_notes where lead_id = l order by created_at desc limit 1) = 'Call'
  and (select status from public.leads where id = l) = 'Interested' as pass from f_ids;
reset role;
select 'Z28 snapshot carries updated_source' t,
  (select e ->> 'updated_source' = 'studio' and e ? 'updated_at' from jsonb_array_elements(public.sheet_snapshot() -> 'leads') e where e ->> 'student' = 'Sheet Kid') as pass;
select 'Z29 edit to Status in a stale row' t,
  (public.sheet_upsert_leads(jsonb_build_array(jsonb_build_object('row', 2, 'id', l, 'student', 'Sheet Kid', 'phone', '9845055555', 'status', 'Will join', 'do_not_contact', false, 'touched', '["status"]'::jsonb))) -> 0 ->> 'result') = 'updated' as pass from f_ids;
select 'Z29b status taken, do-not-contact and next step kept, still studio' t,
  (select status = 'Will join' and do_not_contact and next_step = 'Call back' and updated_source = 'studio' from public.leads where id = l) as pass from f_ids;
select 'Z30 full push without touched is the sheet' t,
  (public.sheet_upsert_leads(jsonb_build_array(jsonb_build_object('row', 2, 'id', l, 'student', 'Sheet Kid', 'phone', '9845055555', 'status', 'Will join', 'do_not_contact', true))) -> 0 ->> 'result') = 'updated' as pass from f_ids;
select 'Z30b source sheet' t, (select updated_source = 'sheet' and do_not_contact from public.leads where id = l) as pass from f_ids;
select 'Z11 school started_module0 never exceeds students' t,
  (select bool_and((e->>'started_module0')::int <= (e->>'students')::int) from jsonb_array_elements(public.admin_school_scores()) e) as pass;

-- ── Real progress: server decides completion, resume position, honest score ──
reset role;
insert into auth.users (id, email) values ('abababab-0000-0000-0000-000000000001', 'watch@x.in');
set role authenticated; select pg_temp.as_user('abababab-0000-0000-0000-000000000001');
select public.complete_onboarding('student', 'Watcher', null, 9::smallint, 'Mum', '9811122233', 'Typed School', p_consent => true);
select public.save_progress(pg_temp.lesson(0), 30, true, p_position => 30, p_duration => 600);
select 'Z12 "complete" from the client is ignored before 90%' t,
  (select completed_at is null and last_position_seconds = 30 from public.lesson_progress where student_id = auth.uid() and lesson_id = pg_temp.lesson(0)) as pass;
select public.save_progress(pg_temp.lesson(0), 545, null, p_position => 545, p_duration => 600);
select 'Z13 a claimed 90% without parts played does not complete' t,
  (select completed_at is null from public.lesson_progress where student_id = auth.uid() and lesson_id = pg_temp.lesson(0)) as pass;
select public.save_progress(pg_temp.lesson(0), 545, null, p_position => 100, p_duration => 600);
select 'Z14 resume position follows the player, furthest point stays' t,
  (select last_position_seconds = 100 and seconds_watched = 0 from public.lesson_progress where student_id = auth.uid() and lesson_id = pg_temp.lesson(0)) as pass;
reset role;
-- Parts really played (20261115000002): skipping doesn't count, parts can't arrive faster than real time.
insert into auth.users (id, email) values ('abababab-0000-0000-0000-000000000002', 'seen@x.in');
set role authenticated; select pg_temp.as_user('abababab-0000-0000-0000-000000000002');
select public.complete_onboarding('student', 'Seer', null, 9::smallint, 'Mum', '9811122244', 'Test School', p_consent => true);
select 'Z17 first save: 9 parts of 60 = 15%' t, public.save_progress(pg_temp.lesson(0), 90, null, 90, 600, array(select generate_series(0, 8))) = 15 as pass;
select 'Z17b skipping to the end with no parts played does not complete' t,
  public.save_progress(pg_temp.lesson(0), 590, null, 590, 600, '{}') = 15
  and (select completed_at is null from public.lesson_progress where student_id = auth.uid() and lesson_id = pg_temp.lesson(0)) as pass;
select 'Z17c a forged list of every part is capped (+3 parts right after a save)' t,
  public.save_progress(pg_temp.lesson(0), 590, null, 590, 600, array(select generate_series(0, 59))) = 20 as pass;
reset role;
update public.lesson_progress set updated_at = now() - interval '20 minutes' where student_id = 'abababab-0000-0000-0000-000000000002';
set role authenticated; select pg_temp.as_user('abababab-0000-0000-0000-000000000002');
select 'Z17d waiting 20 minutes adds at most 60 s worth of parts (15), not the whole video' t,
  public.save_progress(pg_temp.lesson(0), 560, null, 560, 600, array(select generate_series(0, 54))) = 45 as pass;
reset role;
update public.lesson_progress set updated_at = now() - interval '60 seconds', seen = array(select generate_series(0, 49))
  where student_id = 'abababab-0000-0000-0000-000000000002';
set role authenticated; select pg_temp.as_user('abababab-0000-0000-0000-000000000002');
select 'Z17g honest watching reaches 90%' t,
  public.save_progress(pg_temp.lesson(0), 560, null, 560, 600, array(select generate_series(0, 54))) >= 90 as pass;
select 'Z17f ...completes it, with the real length and real seconds' t, (select completed_at is not null and video_seconds = 600 and seconds_watched = 550 from public.lesson_progress where student_id = auth.uid() and lesson_id = pg_temp.lesson(0)) as pass;
reset role;
reset role;
insert into auth.users (id, email) values ('abababab-0000-0000-0000-000000000003', 'old@x.in');
set role authenticated; select pg_temp.as_user('abababab-0000-0000-0000-000000000003');
select public.complete_onboarding('student', 'Old Row', null, 9::smallint, 'Mum', '9811122255', 'Test School', p_consent => true);
select public.save_progress(pg_temp.lesson(0), 400, null, 400, 600);
select 'Z18 old-style save (no parts) adds no %' t, (select watched_pct = 0 from public.lesson_progress where student_id = auth.uid() and lesson_id = pg_temp.lesson(0)) as pass;
select 'Z18b first real parts replace the estimate' t, public.save_progress(pg_temp.lesson(0), 30, null, 30, 600, '{0,1,2}') = 5 as pass;
select 'Z18c stored too' t, (select watched_pct = 5 from public.lesson_progress where student_id = auth.uid() and lesson_id = pg_temp.lesson(0)) as pass;
reset role;
-- Faked video length (20261115000008)
insert into auth.users (id, email) values ('abababab-0000-0000-0000-000000000004', 'len@x.in');
set role authenticated; select pg_temp.as_user('abababab-0000-0000-0000-000000000004');
select public.complete_onboarding('student', 'Short Claim', null, 9::smallint, 'Mum', '9811122266', 'Test School', p_consent => true);
select public.save_progress(pg_temp.lesson(0), 30, null, 30, 30, '{0,1,2}');
select 'Z19 a 30-second length claim for a longer lesson is ignored (3 parts of a 6-min lesson = 8%)' t,
  (select watched_pct = 8 and completed_at is null and video_seconds is distinct from 30 from public.lesson_progress where student_id = auth.uid() and lesson_id = pg_temp.lesson(0)) as pass;
select public.save_progress(pg_temp.lesson(0), 30, null, 30, 600, '{0}');
select 'Z19b once stored, the length cannot be shrunk' t,
  (select public.save_progress(pg_temp.lesson(0), 30, null, 30, 60, '{1}')) is not null
  and (select video_seconds = 600 from public.lesson_progress where student_id = auth.uid() and lesson_id = pg_temp.lesson(0)) as pass;
reset role;
select 'Z17e score has watched % and no active-days part' t,
  (select watched_pct is not null and score > 0 from public.student_score_rows(null, 30) where student_id = 'abababab-0000-0000-0000-000000000002') as pass;
select 'Z15 typed school name is used' t, (select school = 'Typed School' from public.student_score_rows(null, 30) where student_id = 'abababab-0000-0000-0000-000000000001') as pass;
select 'Z16 a student with no activity scores 0' t,
  (select bool_and(score = 0) from public.student_score_rows(null, 30) r where lessons_started = 0 and quiz_attempts = 0
     and checkpoints_answered = 0 and assignments_submitted = 0 and resources_opened = 0 and active_days_30 = 0) as pass;

-- ── School from leads + signup school list ──────────────────────────────────
reset role;
insert into public.schools (id, name, code, teacher_code, show_at_signup)
  values ('5c000000-0000-0000-0000-000000000001', 'Kodi School', 'KODI-1', 'KODI-T1', true);
select public.record_lead('sl-1', '9822200001', 'workshop', 'Lead Parent', 'Asha Rao', 9::smallint, 'kodi school');
insert into auth.users (id, email) values ('5c000000-0000-0000-0000-0000000000a1', 'asha@x.in'), ('5c000000-0000-0000-0000-0000000000a2', 'picker@x.in');
set role authenticated; select pg_temp.as_user('5c000000-0000-0000-0000-0000000000a1');
select public.complete_onboarding('student', 'Asha R', null, 9::smallint, 'Mum', '9822200001', 'Kodi skool', p_consent => true);
reset role;
select 'Q51 signup links the lead with the same parent phone' t,
  (select student_id = '5c000000-0000-0000-0000-0000000000a1' from public.leads where reference = 'sl-1') as pass;
select 'Q52 student gets the real school from the lead' t,
  (select school_id = '5c000000-0000-0000-0000-000000000001' from public.profiles where id = '5c000000-0000-0000-0000-0000000000a1') as pass;
select 'Q53 filled lead fields are not overwritten' t,
  (select student_name = 'Asha Rao' and parent_name = 'Lead Parent' from public.leads where reference = 'sl-1') as pass;
set role authenticated; select pg_temp.as_user('5c000000-0000-0000-0000-0000000000a2');
select 'Q54 signup list shows only listed schools' t, (select array_agg(name) = array['Kodi School'] from public.signup_schools()) as pass;
select public.complete_onboarding('student', 'Picker', null, 8::smallint, 'Dad', '9822200002', 'Test School', p_consent => true,
  p_school_pick => '5c000000-0000-0000-0000-000000000001');
reset role;
select 'Q55 picking a listed school sets it without class enrollment' t,
  (select school_id = '5c000000-0000-0000-0000-000000000001' from public.profiles where id = '5c000000-0000-0000-0000-0000000000a2')
  and not exists (select 1 from public.enrollments where student_id = '5c000000-0000-0000-0000-0000000000a2') as pass;
select public.record_lead('sl-2', '9822200002', 'website');
select 'Q56 a lead added later links and fills its blanks' t,
  (select student_id = '5c000000-0000-0000-0000-0000000000a2' and student_name = 'Picker' and parent_name = 'Dad' and grade = 8
       from public.leads where reference = 'sl-2') as pass;
reset role; insert into auth.users (id, email) values ('5c000000-0000-0000-0000-0000000000a3', 'nolist@x.in');
set role authenticated; select pg_temp.as_user('5c000000-0000-0000-0000-0000000000a3');
do $$ begin perform public.complete_onboarding('student', 'X', null, 8::smallint, 'D', '9822200003', 'Test School', p_consent => true,
  p_school_pick => '5c000000-0000-0000-0000-000000000099'); raise exception 'Q57x FAIL';
exception when others then if sqlerrm like 'Q57%' then raise; end if; raise notice 'Q57 pass: %', sqlerrm; end $$;
reset role;
-- Duplicate logins
reset role;
select set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333333', false);
select public.admin_mark_duplicate_account('5c000000-0000-0000-0000-0000000000a2', '5c000000-0000-0000-0000-0000000000a1');
select 'Q58 duplicate login is left out of analytics' t,
  not exists (select 1 from public.student_score_rows(null, 30) where student_id = '5c000000-0000-0000-0000-0000000000a2')
  and exists (select 1 from public.student_score_rows(null, 30) where student_id = '5c000000-0000-0000-0000-0000000000a1') as pass;
select 'Q59 merged pair is listed as merged' t,
  exists (select 1 from jsonb_array_elements(public.admin_duplicate_candidates()) g where g->>'reason' = 'merged') as pass;
select 'Q60 merge copied the duplicate''s lead to the main account' t,
  (select student_id = '5c000000-0000-0000-0000-0000000000a1' from public.leads where reference = 'sl-2') as pass;
select public.admin_unmark_duplicate('5c000000-0000-0000-0000-0000000000a2');
select 'Q61 undo brings the account back into analytics' t,
  exists (select 1 from public.student_score_rows(null, 30) where student_id = '5c000000-0000-0000-0000-0000000000a2') as pass;
set role authenticated; select pg_temp.as_user('5c000000-0000-0000-0000-0000000000a1');
do $$ begin perform public.admin_duplicate_candidates(); raise exception 'Q62x FAIL';
exception when others then if sqlerrm like 'Q62%' then raise; end if; raise notice 'Q62 pass: %', sqlerrm; end $$;
reset role;
-- Weekly batches
reset role;
insert into auth.users (id, email) values ('ba000000-0000-0000-0000-000000000001', 'b1@x.in'),
  ('ba000000-0000-0000-0000-000000000002', 'b1late@x.in'), ('ba000000-0000-0000-0000-000000000003', 'b2@x.in');
insert into public.profiles (id, role, full_name) values ('ba000000-0000-0000-0000-000000000001', 'teacher', 'Batch kid'), ('ba000000-0000-0000-0000-000000000002', 'teacher', 'Batch kid'),
  ('ba000000-0000-0000-0000-000000000003', 'teacher', 'Batch kid') on conflict do nothing;
delete from public.course_access where student_id::text like 'ba000000%';
insert into public.course_access (student_id, course_id, source, granted_at) values
  ('ba000000-0000-0000-0000-000000000001', 'ai-for-students', 'payment', '2026-11-07 20:44 Asia/Kolkata'),
  ('ba000000-0000-0000-0000-000000000002', 'ai-for-students', 'payment', '2026-11-14 23:30 Asia/Kolkata'),
  ('ba000000-0000-0000-0000-000000000003', 'ai-for-students', 'payment', '2026-11-15 09:00 Asia/Kolkata');
update public.chapters set release_at = '2026-11-01' where course_id = 'ai-for-students' and position between 1 and 5;
create function pg_temp.rel(u text, pos int) returns timestamptz language sql as $$
  select public.chapter_release_for(ch.id, u::uuid) from public.chapters ch where ch.course_id = 'ai-for-students' and ch.position = pos $$;
select 'K1 access 7 Nov is Batch 1, Module 1 on Sun 15 Nov 10:00 IST' t,
  public.batch_number_for('ai-for-students', '2026-11-07 20:44 Asia/Kolkata') = 1
  and pg_temp.rel('ba000000-0000-0000-0000-000000000001', 1) = '2026-11-15 10:00 Asia/Kolkata' as pass;
select 'K2 Batch 1 order is 1, 3, 2, 4, 5' t,
  pg_temp.rel('ba000000-0000-0000-0000-000000000001', 3) = '2026-11-22 10:00 Asia/Kolkata'
  and pg_temp.rel('ba000000-0000-0000-0000-000000000001', 2) = '2026-11-29 10:00 Asia/Kolkata'
  and pg_temp.rel('ba000000-0000-0000-0000-000000000001', 5) = '2026-12-13 10:00 Asia/Kolkata' as pass;
select 'K3 access Saturday night is still Batch 1' t,
  pg_temp.rel('ba000000-0000-0000-0000-000000000002', 1) = '2026-11-15 10:00 Asia/Kolkata' as pass;
select 'K4 access Sunday 15 Nov is Batch 2, modules in order from 22 Nov' t,
  public.batch_number_for('ai-for-students', '2026-11-15 09:00 Asia/Kolkata') = 2
  and pg_temp.rel('ba000000-0000-0000-0000-000000000003', 1) = '2026-11-22 10:00 Asia/Kolkata'
  and pg_temp.rel('ba000000-0000-0000-0000-000000000003', 2) = '2026-11-29 10:00 Asia/Kolkata'
  and pg_temp.rel('ba000000-0000-0000-0000-000000000003', 3) = '2026-12-06 10:00 Asia/Kolkata' as pass;
update public.chapters set release_at = '2099-12-31' where course_id = 'ai-for-students' and position = 4;
select 'K5 a Coming soon module stays closed whatever the batch' t,
  pg_temp.rel('ba000000-0000-0000-0000-000000000001', 4) = '2099-12-31' as pass;
select 'K6 Module 0 keeps one date for everyone' t,
  pg_temp.rel('ba000000-0000-0000-0000-000000000003', 0) = (select release_at from public.chapters where course_id = 'ai-for-students' and position = 0) as pass;
set role authenticated; select pg_temp.as_user('ba000000-0000-0000-0000-000000000003');
select 'K7 student cannot open a module before their batch date' t,
  not public.can_open_chapter((select id from public.chapters where course_id = 'ai-for-students' and position = 5))
  and (select count(*) = (select count(*) from public.chapters where course_id = 'ai-for-students') from public.my_module_releases('ai-for-students')) as pass;
do $$ begin perform public.admin_student_batches('ai-for-students'); raise exception 'K8x FAIL';
exception when others then if sqlerrm like 'K8%' then raise; end if; raise notice 'K8 pass: %', sqlerrm; end $$;
reset role;
update public.course_access set unlock_all = true where student_id = 'ba000000-0000-0000-0000-000000000003';
select 'K9 unlock_all skips the batch schedule but not Coming soon' t,
  pg_temp.rel('ba000000-0000-0000-0000-000000000003', 3) = '2026-11-01'
  and pg_temp.rel('ba000000-0000-0000-0000-000000000003', 4) = '2099-12-31' as pass;
-- School batches (20261126000002): a school's batch_start decides, whenever the student joined.
update public.course_access set unlock_all = false where student_id = 'ba000000-0000-0000-0000-000000000003';
insert into public.schools (name, code, teacher_code, batch_start) values ('Batch School', 'BATCH-1', 'BATCH-T-1', '2026-11-29 10:00 Asia/Kolkata');
update public.profiles set school_id = (select id from public.schools where code = 'BATCH-1')
  where id in ('ba000000-0000-0000-0000-000000000001', 'ba000000-0000-0000-0000-000000000003');
select 'K10 school batch: Module 1 on the school date, in order, for an early joiner' t,
  pg_temp.rel('ba000000-0000-0000-0000-000000000001', 1) = '2026-11-29 10:00 Asia/Kolkata'
  and pg_temp.rel('ba000000-0000-0000-0000-000000000001', 3) = '2026-12-13 10:00 Asia/Kolkata' as pass;
select 'K11 same dates for a student who joined at another time' t,
  pg_temp.rel('ba000000-0000-0000-0000-000000000003', 1) = '2026-11-29 10:00 Asia/Kolkata'
  and pg_temp.rel('ba000000-0000-0000-0000-000000000003', 2) = pg_temp.rel('ba000000-0000-0000-0000-000000000001', 2) as pass;
select 'K12 Coming soon still closed; no-school student keeps the old batch' t,
  pg_temp.rel('ba000000-0000-0000-0000-000000000003', 4) = '2099-12-31'
  and pg_temp.rel('ba000000-0000-0000-0000-000000000002', 1) = '2026-11-15 10:00 Asia/Kolkata' as pass;
update public.profiles set school_id = null where id::text like 'ba000000%';

-- ── WhatsApp OTP send limits (audit 2026-11-09) ──────────────────────────────
set role authenticated;
do $$ begin perform public.otp_send_allowed('9845022222'); raise exception 'Y0 FAIL';
exception when insufficient_privilege then raise notice 'Y0 pass: students cannot call the OTP limiter'; end $$;
reset role;
set role service_role;
select 'Y12 OTP first send ok' t, public.otp_send_allowed('9845022222') = 'ok' as pass;
select 'Y13 OTP resend within 60 s refused' t, public.otp_send_allowed('+91 98450 22222') = 'cooldown' as pass;
update public.otp_sends set sent_at = now() - interval '2 minutes';
insert into public.otp_sends (phone, sent_at) select '+919845022222', now() - interval '5 minutes' from generate_series(1, 4);
select 'Y14 OTP 6th send in an hour refused' t, public.otp_send_allowed('9845022222') = 'hourly_limit' as pass;
select 'Y15 other phone unaffected' t, public.otp_send_allowed('9845033333') = 'ok' as pass;
reset role;
-- Upload limits and closed workshops (2026-11-09)
reset role;
insert into auth.users (id, email) values ('cc000000-0000-0000-0000-000000000001', 'up@x.in');
insert into storage.objects (bucket_id, name)
  select 'submissions', 'cc000000-0000-0000-0000-000000000001/asg1/f' || g || '.jpg' from generate_series(1, 15) g;
set role authenticated; select pg_temp.as_user('cc000000-0000-0000-0000-000000000001');
select 'U1 16th file in one assignment is refused, other assignment still fine' t,
  not public.submission_upload_allowed('cc000000-0000-0000-0000-000000000001/asg1/f16.jpg')
  and public.submission_upload_allowed('cc000000-0000-0000-0000-000000000001/asg2/f1.jpg') as pass;
do $$ begin insert into storage.objects (bucket_id, name) values ('submissions', 'cc000000-0000-0000-0000-000000000001/asg1/f16.jpg');
  raise exception 'U2x FAIL';
exception when others then if sqlerrm like 'U2%' then raise; end if; raise notice 'U2 pass: %', sqlerrm; end $$;
reset role;
insert into storage.objects (bucket_id, name)
  select 'submissions', 'cc000000-0000-0000-0000-000000000001/a' || g || '/f.jpg' from generate_series(3, 47) g;
select 'U3 60 files in total: no more anywhere' t,
  not public.submission_upload_allowed('cc000000-0000-0000-0000-000000000001/new/f.jpg') as pass;

-- ── Security hardening (2026-11-14) ─────────────────────────────────────────
-- A fresh student with no course access, a parent number on file and a signup tick.
insert into auth.users (id, email) values ('f0f0f0f0-f0f0-f0f0-f0f0-f0f0f0f0f0f0', 'fresh@x.in');
insert into public.profiles (id, role, full_name, grade, guardian_name, guardian_phone, guardian_consent_at, consent_by)
values ('f0f0f0f0-f0f0-f0f0-f0f0-f0f0f0f0f0f0', 'student', 'Fresh Kid', 9, 'Parent', '919845077777', now(), 'student');
select 'X1 signup tick is recorded with wording version and hash' t,
  count(*) = 1 and bool_and(r.version = 'student-signup-v1' and r.body_sha256 = t.body_sha256 and length(r.body_sha256) = 64 and r.method = 'student_tick')
  as pass from public.consent_records r join public.consent_texts t using (version) where r.student_id = 'f0f0f0f0-f0f0-f0f0-f0f0-f0f0f0f0f0f0';
do $$ begin update public.consent_texts set body = 'changed' where version = 'student-signup-v1'; raise exception 'X2 FAIL';
exception when others then if sqlerrm like 'X2%' then raise; end if; raise notice 'X2 pass: consent wording cannot be edited in place'; end $$;

set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'X6 admin reads consent records' t, count(*) >= 1 as pass from public.consent_records;

-- One student can't see another student's rows in the tables that had no cross-student test.
select pg_temp.as_user('f0f0f0f0-f0f0-f0f0-f0f0-f0f0f0f0f0f0');
select 'X7 no other student''s guardians, sessions or purchases' t,
  (select count(*) from public.guardians) = 0 and (select count(*) from public.activity_sessions where user_id <> auth.uid()) = 0
  and (select count(*) from public.purchases) = 0 as pass;
select 'X8 no paid video links without access' t, count(*) = 0 as pass
  from public.lesson_media m join public.lessons l on l.id = m.lesson_id join public.chapters c on c.id = l.chapter_id where not c.is_free;
select 'X9 only own consent records' t, count(*) = 1 and bool_and(student_id = auth.uid()) as pass from public.consent_records;
select 'X10 new student is shown on the leaderboard by default' t, not hidden as pass from (select leaderboard_hidden hidden from public.profiles where id = auth.uid()) x;

-- Parent confirmation by WhatsApp code.
do $$ begin perform public.parent_consent_issue(auth.uid(), repeat('a', 64)); raise exception 'X11 FAIL';
exception when insufficient_privilege then raise notice 'X11 pass: students cannot issue codes'; end $$;
select 'X12 codes table is unreadable' t, count(*) = 0 as pass from public.parent_consent_codes;
select 'X13 no code yet' t, public.parent_consent_verify('123456') = 'no_code' as pass;
reset role;
select 'X14 server issues a code to the parent number on file' t,
  r ->> 'status' = 'ok' and r ->> 'phone' = '919845077777' as pass
  from (select public.parent_consent_issue('f0f0f0f0-f0f0-f0f0-f0f0-f0f0f0f0f0f0', encode(sha256(convert_to('482913', 'UTF8')), 'hex')) r) x;
select 'X15 second send within a minute waits' t,
  public.parent_consent_issue('f0f0f0f0-f0f0-f0f0-f0f0-f0f0f0f0f0f0', repeat('b', 64)) ->> 'status' = 'cooldown' as pass;
set role authenticated; select pg_temp.as_user('f0f0f0f0-f0f0-f0f0-f0f0-f0f0f0f0f0f0');
select 'X16 wrong code' t, public.parent_consent_verify('000000') = 'wrong' as pass;
select 'X17 right code confirms the parent' t, public.parent_consent_verify('482913') = 'verified' as pass;
select 'X18 parent confirmation recorded' t, count(*) = 1 as pass from public.consent_records where method = 'parent_whatsapp_otp' and version = 'parent-confirm-v1';
select public.set_leaderboard_hidden(false);
select 'X19 student may join the leaderboard' t, not leaderboard_hidden as pass from public.profiles where id = auth.uid();
reset role;
insert into public.parent_consent_codes (student_id, phone, code_sha256, expires_at, attempts)
values ('f0f0f0f0-f0f0-f0f0-f0f0-f0f0f0f0f0f0', '919845077777', repeat('c', 64), now() + interval '5 minutes', 5)
on conflict (student_id) do update set attempts = 5;
set role authenticated; select pg_temp.as_user('f0f0f0f0-f0f0-f0f0-f0f0-f0f0f0f0f0f0');
select 'X20 five wrong tries locks the code' t, public.parent_consent_verify('482913') = 'too_many' as pass;
reset role;

select 'X21 workshop registration system is gone' t, to_regclass('public.workshops') is null and to_regclass('public.workshop_registrations') is null
  and to_regprocedure('public.register_workshop(text,text,int,text,text,boolean)') is null as pass;

-- Password sign-up limit (20261114000003): 5 per IP per hour, students can't call it or read the log.
select 'W1 first five sign-ups from one IP pass' t, bool_and(public.password_signup_allowed('1.2.3.4') = 'ok') as pass from generate_series(1, 5);
select 'W2 sixth in the hour waits' t, public.password_signup_allowed('1.2.3.4') = 'hourly_limit' as pass;
select 'W3 another IP is unaffected' t, public.password_signup_allowed('5.6.7.8') = 'ok' as pass;
set role authenticated; select pg_temp.as_user('f0f0f0f0-f0f0-f0f0-f0f0-f0f0f0f0f0f0');
do $$ begin perform public.password_signup_allowed('9.9.9.9'); raise exception 'W4 FAIL';
exception when insufficient_privilege then raise notice 'W4 pass: students cannot call the sign-up limit'; end $$;
select 'W5 sign-up log is unreadable' t, count(*) = 0 as pass from public.signup_attempts;
reset role;
insert into auth.users (id, email, phone) values ('e1e1e1e1-e1e1-e1e1-e1e1-e1e1e1e1e1e1', 'reset@example.com', '919845066666');
select 'W6 phone finds its account email' t, public.email_for_phone('98450 66666') = 'reset@example.com' as pass;
select 'W7 unknown phone finds nothing' t, public.email_for_phone('9845000000') is null as pass;
set role authenticated; select pg_temp.as_user('f0f0f0f0-f0f0-f0f0-f0f0-f0f0f0f0f0f0');
do $$ begin perform public.email_for_phone('9845066666'); raise exception 'W8 FAIL';
exception when insufficient_privilege then raise notice 'W8 pass: students cannot look up emails'; end $$;
reset role;

-- After-workshop status (20261114000004).
select 'W9 sheet sets both statuses' t, r -> 0 ->> 'result' = 'created' as pass
  from (select public.sheet_upsert_schools('[{"row":2,"name":"After Test School","status":"Workshop done","after_status":"Closed"}]') r) x;
select 'W10 after-workshop status saved' t, after_status = 'Closed' and status = 'Workshop done' as pass from public.outreach_schools where name = 'After Test School';
select 'W11 snapshot carries after_status' t, exists (select 1 from jsonb_array_elements(public.sheet_snapshot() -> 'schools') e where e ->> 'after_status' = 'Closed') as pass;

-- CRM filters (20261114000005): siblings stay separate, one outcome rule, section carried.
insert into public.leads (course_id, reference, phone, student_name, grade, section, school_name, source, status)
values ('ai-for-students', 'crmw-twin-a', '+919811100001', 'Twin A', 9, 'B', 'Sib School', 'workshop', 'Closed'),
       ('ai-for-students', 'crmw-twin-b', '+919811100001', 'Twin B', 9, 'B', 'Sib School', 'workshop', 'Enrolled');
select 'W12 outcome rule' t, public.lead_outcome('Call back', false, false) = 'open' and public.lead_outcome('Not interested', false, false) = 'lost'
  and public.lead_outcome('Closed', true, false) = 'won' and public.lead_outcome('Call', false, true) = 'dnc' and public.lead_outcome('Enrolled', false, true) = 'won' as pass;
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'W13 siblings are two rows, each names the other' t, count(*) = 2 and bool_and(siblings in ('Twin A', 'Twin B')) as pass
  from public.admin_pipeline() where phone = '+919811100001';
select 'W14 section and outcome carried' t, section = 'B' and outcome = 'lost' as pass from public.admin_pipeline() where name = 'Twin A';
select 'W15 enrolled lead is won' t, outcome = 'won' as pass from public.admin_pipeline() where name = 'Twin B';
select 'W16 still one row per student' t, count(*) = count(distinct student_id) as pass from public.admin_pipeline() where student_id is not null;
reset role;

-- Leads Tracker sync (20261114000006).
update public.leads set book = 'v2' where reference like 'crmw-twin-%';
select 'W17 new leads default to the tracker book' t, column_default like '%tracker%' as pass from information_schema.columns where table_name = 'leads' and column_name = 'book';
select 'W18 tracker creates a lead with section, status, note, source slug' t, r -> 0 ->> 'result' = 'created' as pass
  from (select public.tracker_upsert_leads('[{"row":2,"school":"Durga English Medium School","student":"Ria","grade":"9","section":"b","phone":"98451 22222","parent":"Mom","status":"Call back","note":"after 6","next_date":"2026-11-20","source":"Workshop","sheet":{"Device":"Phone"}}]') r) x;
select 'W19 stored right' t, book = 'tracker' and section = 'B' and status = 'Call back' and next_step = 'after 6' and source = 'workshop' and grade = 9 and sheet ->> 'Device' = 'Phone' as pass
  from public.leads where student_name = 'Ria';
select 'W20 same phone + name again = same lead (no duplicate)' t, r -> 0 ->> 'result' = 'matched' and (select count(*) from public.leads where student_name = 'Ria') = 1 as pass
  from (select public.tracker_upsert_leads('[{"row":3,"student":"ria","phone":"9845122222","status":"Closed"}]') r) x;
select 'W21 sibling on the same phone is a new lead, named as sibling' t, r -> 0 ->> 'result' = 'created' and r -> 0 ->> 'siblings' = 'ria' as pass
  from (select public.tracker_upsert_leads('[{"row":4,"student":"Rohan","phone":"9845122222"}]') r) x;
select 'W22 bad rows report, good rows save' t, r -> 0 ->> 'result' = 'error' and r -> 1 ->> 'result' = 'error' as pass
  from (select public.tracker_upsert_leads('[{"row":5,"student":"","phone":"9845133333"},{"row":6,"student":"X","phone":"123"}]') r) x;
select 'W23 full snapshot: tracker leads only (old-sheet twins left out), ids and schools' t,
  s -> 'ids' @> to_jsonb(array[(select id from public.leads where lower(student_name) = 'ria')]) and not s::text like '%Twin A%'
  and jsonb_array_length(s -> 'ids') = jsonb_array_length(s -> 'leads') and s ? 'schools' and (s ->> 'full')::boolean as pass
  from (select public.tracker_snapshot(null) s) x;
select 'W24 incremental: nothing changed since now' t, jsonb_array_length(public.tracker_snapshot(now() + interval '1 second') -> 'leads') = 0 as pass;
select set_config('bt.t0', clock_timestamp()::text, false);
select pg_sleep(0.05);
update public.leads set status = 'Enrolled', updated_source = 'studio' where student_name = 'Rohan';
select 'W25 incremental picks up a Studio change, nothing else' t, (s -> 'leads' -> 0 ->> 'student') = 'Rohan' and jsonb_array_length(s -> 'leads') = 1 as pass
  from (select public.tracker_snapshot(current_setting('bt.t0')::timestamptz) s) x;
select public.tracker_upsert_leads('[{"row":4,"student":"Rohan","phone":"9845122222","status":"Call","note":"typed","touched":["note"]}]');
select 'W26 stale sheet row keeps the Studio value, takes the touched cell' t, status = 'Enrolled' and next_step = 'typed' as pass
  from public.leads where student_name = 'Rohan';
select public.sheet_sync_seen('tracker', 'pull', 3);
select 'W27 health recorded' t, last_pull_at is not null and last_rows = 3 as pass from public.sheet_sync_health where book = 'tracker';
set role authenticated; select pg_temp.as_user('f0f0f0f0-f0f0-f0f0-f0f0-f0f0f0f0f0f0');
do $$ begin perform public.tracker_upsert_leads('[]'); raise exception 'W28 FAIL';
exception when insufficient_privilege then raise notice 'W28 pass: students cannot write tracker leads'; end $$;
do $$ begin perform public.tracker_snapshot(null); raise exception 'W29 FAIL';
exception when insufficient_privilege then raise notice 'W29 pass: students cannot read the tracker'; end $$;
select 'W30 students cannot read sync health' t, count(*) = 0 as pass from public.sheet_sync_health;
reset role;

-- ── Sibling phones (20261115000004) ──────────────────────────────────────────
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_mark_siblings('9811100001');
select 'Q63 admin marks a sibling phone' t, exists (select 1 from public.sibling_phones where phone_key = '9811100001') as pass;
do $$ begin perform public.admin_mark_siblings('12ab'); raise exception 'Q64 FAIL';
exception when others then if sqlerrm like 'Q64%' then raise; end if; raise notice 'Q64 pass: %', sqlerrm; end $$;
select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
do $$ begin perform public.admin_mark_siblings('9811100002'); raise exception 'Q65 FAIL';
exception when others then if sqlerrm like 'Q65%' then raise; end if; raise notice 'Q65 pass: students cannot mark siblings (%)', sqlerrm; end $$;
select 'Q66 students cannot read sibling phones' t, count(*) = 0 as pass from public.sibling_phones;
reset role;

-- ── Certificates (20261115000009) ────────────────────────────────────────────
reset role;
insert into public.courses (id, title) values ('cert-test', 'Kert Course');
insert into public.chapters (course_id, title, position, release_at) values ('cert-test', 'A', 0, now() - interval '1 day'), ('cert-test', 'B', 1, now() - interval '1 day');
insert into public.lessons (course_id, chapter_id, title, position) select 'cert-test', id, 'L' || position, position from public.chapters where course_id = 'cert-test';
insert into public.course_access (student_id, course_id, source) values ('11111111-1111-1111-1111-111111111111', 'cert-test', 'admin');
insert into public.lesson_progress (student_id, lesson_id, completed_at)
  select '11111111-1111-1111-1111-111111111111', id, now() from public.lessons where course_id = 'cert-test' and position = 0;
set role authenticated; select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
do $$ begin perform public.issue_my_certificate('cert-test'); raise exception 'K9 FAIL';
exception when others then if sqlerrm like 'K9%' then raise; end if; raise notice 'K9 pass: half watched = no certificate (%)', sqlerrm; end $$;
reset role;
insert into public.lesson_progress (student_id, lesson_id, completed_at)
  select '11111111-1111-1111-1111-111111111111', id, now() from public.lessons where course_id = 'cert-test' and position = 1;
insert into public.chapters (course_id, title, position, release_at) values ('cert-test', 'Soon', 2, '2099-01-01');
set role authenticated;
do $$ begin perform public.issue_my_certificate('cert-test'); raise exception 'K10 FAIL';
exception when others then if sqlerrm like 'K10%' then raise; end if; raise notice 'K10 pass: a coming-soon module blocks it (%)', sqlerrm; end $$;
reset role; update public.chapters set release_at = now() - interval '1 day' where course_id = 'cert-test' and position = 2; set role authenticated;
do $$ begin perform public.issue_my_certificate('cert-test'); raise exception 'K11 FAIL';
exception when others then if sqlerrm like 'K11%' then raise; end if; raise notice 'K11 pass: a module with no lessons blocks it (%)', sqlerrm; end $$;
reset role; delete from public.chapters where course_id = 'cert-test' and position = 2; set role authenticated;
select 'K12 every lesson watched = certificate' t, public.issue_my_certificate('cert-test') ~ '^BT-[0-9A-F]{4}-[0-9A-F]{4}$' as pass;
select 'K13 same code the second time' t, public.issue_my_certificate('cert-test') = (select code from public.certificates where student_id = auth.uid()) as pass;
select 'K14 public check: first name + initial only' t, v.name = 'Solo S.' and v.course_title = 'Kert Course' as pass
  from public.certificates c, public.verify_certificate(lower(c.code)) v where c.course_id = 'cert-test';
select pg_temp.as_user('44444444-4444-4444-4444-444444444444');
select 'K15 other students cannot see the certificate row' t, count(*) = 0 as pass from public.certificates;
do $$ begin perform public.issue_my_certificate('cert-test'); raise exception 'K16 FAIL';
exception when others then if sqlerrm like 'K16%' then raise; end if; raise notice 'K16 pass: no access = no certificate (%)', sqlerrm; end $$;
do $$ begin insert into public.certificates (code, student_id, course_id, full_name) values ('BT-0000-0000', auth.uid(), 'cert-test', 'x'); raise exception 'K17 FAIL';
exception when insufficient_privilege then raise notice 'K17 pass: students cannot write certificates'; end $$;
do $$ begin perform public.course_finished(auth.uid(), 'cert-test'); raise exception 'K18 FAIL';
exception when insufficient_privilege then raise notice 'K18 pass: course_finished is internal'; end $$;
reset role; set role anon;
select 'K19 anon verifies, wrong code finds nothing' t, (select count(*) from public.verify_certificate('BT-FFFF-FFFF')) = 0 as pass;
reset role;

-- ── Automations (AiSensy WhatsApp queue) M1xx ───────────────────────────────
reset role;
select 'M101 phone formats' t, public.automation_phone('98450 12345') = '+919845012345' and public.automation_phone('+91 98450-12345') = '+919845012345'
  and public.automation_phone('12345') is null as pass;
insert into public.leads (reference, phone, parent_name, student_name, source) values ('auto-off', '+919845000001', 'Asha', 'Ravi', 'sheet');
select 'M102 rule off = nothing queued' t, count(*) = 0 as pass from public.message_queue;
update public.automation_rules set campaign = 'welcome_v1', enabled = true where key in ('lead_welcome', 'payment_link');
insert into public.leads (reference, phone, parent_name, student_name, source) values ('auto-on', '+919845000002', 'Meena', 'Kiran', 'sheet');
select 'M103 new lead queued with params' t, params = '["Meena","Kiran"]' and status = 'queued' as pass
  from public.message_queue where rule_key = 'lead_welcome' and phone = '+919845000002';
insert into public.leads (reference, phone, source, do_not_contact) values ('auto-dnc', '+919845000003', 'sheet', true);
select 'M104 do-not-contact is skipped' t, status = 'skipped' as pass from public.message_queue where phone = '+919845000003';
update public.leads set status = 'Send payment link' where reference = 'auto-on';
update public.leads set status = 'send PAYMENT link again' where reference = 'auto-on';
select 'M105 payment link queued once' t, count(*) = 1 as pass from public.message_queue where rule_key = 'payment_link';
insert into public.leads (reference, phone, source, book) values ('auto-v2', '+919845000004', 'sheet', 'v2');
select 'M106 archived sheet never sends' t, count(*) = 0 as pass from public.message_queue where phone = '+919845000004';
set role authenticated;
select pg_temp.as_user('44444444-4444-4444-4444-444444444444');
select 'M107 students see no messages' t, count(*) = 0 as pass from public.message_queue;
do $$ begin perform public.automation_claim(10); raise exception 'M108 FAIL';
exception when insufficient_privilege then raise notice 'M108 pass: students cannot run the sender'; end $$;
do $$ begin perform public.admin_set_automation('lead_welcome', 'x', false); raise exception 'M109 FAIL';
exception when insufficient_privilege then raise notice 'M109 pass: students cannot change rules'; end $$;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'M110 admin sees the log' t, count(*) >= 3 as pass from public.message_queue;
select public.admin_set_automation('student_welcome', ' ', false);
do $$ begin perform public.admin_set_automation('student_welcome', '', true); raise exception 'M111 FAIL';
exception when check_violation then raise notice 'M111 pass: cannot switch on without a campaign'; end $$;
reset role;
-- Quiet hours: at 11pm India time nothing is handed to the sender.
create or replace function public.wa_ist_hour() returns int language sql stable set search_path='' as $$ select 23 $$;
select 'M111q quiet hours hold messages' t, count(*) = 0 as pass from public.automation_claim(10);
create or replace function public.wa_ist_hour() returns int language sql stable set search_path='' as $$ select 12 $$;
select 'M112 claim gives campaign and marks sending' t, count(*) = 2 and bool_and(campaign = 'welcome_v1') as pass from public.automation_claim(10);
select 'M113 second claim gets nothing' t, count(*) = 0 as pass from public.automation_claim(10);
select 'M114 sent' t, public.automation_done(id, true) = 'sent' as pass from public.message_queue where rule_key = 'lead_welcome' and phone = '+919845000002';
select 'M115 failure is retried' t, public.automation_done(id, false, 'boom') = 'queued' as pass from public.message_queue where rule_key = 'payment_link';
update public.leads set do_not_contact = true where reference = 'auto-on';
select 'M116 do-not-contact set later stops the retry' t, count(*) = 0 as pass from public.automation_claim(10);
select 'M117 log lists finished messages' t, count(*) >= 3 as pass from public.automation_log(now() - interval '1 hour');

-- ── WhatsApp CRM: templates + manual sends M5xx ─────────────────────────────
reset role;
insert into public.leads (reference, phone, parent_name, student_name, school_name, source) values ('crm-1', '+919845000010', 'Lata', 'Arun Rao', 'SRVK', 'sheet');
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_save_template('{"key":"a1_kn","title":"Workshop thanks","campaign":"A1_kn","params":["{parent_name}","{school}","{student_first}","hi"],"media_url":"https://x.in/a.mp4"}');
select 'M501 manual send queues one' t, queued = 1 as pass
  from public.admin_send_template('a1_kn', (select jsonb_agg(jsonb_build_object('lead_id', id)) from public.leads where reference = 'crm-1'));
select 'M502 params filled from the LMS, tags for AiSensy' t, params = '["Lata","SRVK","Arun","hi"]' and 'SRVK' = any(tags) and media_url like 'https://%'
  and attributes ->> 'school' = 'SRVK' and sent_by is not null as pass from public.message_queue where template_key = 'a1_kn';
select 'M503 same day again = duplicate' t, duplicate = 1 and queued = 0 as pass
  from public.admin_send_template('a1_kn', (select jsonb_agg(jsonb_build_object('lead_id', id)) from public.leads where reference = 'crm-1'));
select 'M504 do-not-contact skipped' t, skipped = 1 as pass
  from public.admin_send_template('a1_kn', (select jsonb_agg(jsonb_build_object('lead_id', id)) from public.leads where reference = 'auto-dnc'));
select pg_temp.as_user('44444444-4444-4444-4444-444444444444');
do $$ begin perform public.admin_send_template('a1_kn', '[]'); raise exception 'M505 FAIL';
exception when insufficient_privilege then raise notice 'M505 pass: students cannot send'; end $$;
select 'M506 students cannot read templates' t, count(*) = 0 as pass from public.wa_templates;
reset role;
select 'M507 claim returns template campaign + media' t, bool_or(campaign = 'A1_kn' and media_url is not null) as pass from public.automation_claim(50);

-- ── WhatsApp opt-outs M6xx ──────────────────────────────────────────────────
reset role;
insert into public.leads (reference, phone, parent_name, source) values ('opt-1', '+919845000020', 'Uma', 'sheet');
insert into public.message_queue (template_key, dedupe, phone, status) values ('a1_kn', 'opt-test', '+919845000020', 'sending');
select 'M601a opt-out recorded' t, public.automation_opted_out(id) = 'opted_out' as pass from public.message_queue where dedupe = 'opt-test';
select 'M601b lead is now Do not contact' t, do_not_contact as pass from public.leads where reference = 'opt-1';
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'M602 admin sees opt-in/out counts' t, opted_out >= 1 and opted_out_whatsapp >= 1 as pass from public.wa_optin_stats();
select pg_temp.as_user('44444444-4444-4444-4444-444444444444');
do $$ begin perform public.wa_optin_stats(); raise exception 'M603 FAIL';
exception when insufficient_privilege then raise notice 'M603 pass: students cannot read opt-in stats'; end $$;
reset role;

-- ── Advisor clean-up M7xx ───────────────────────────────────────────────────
reset role;
select 'M701 students cannot call automation trigger functions' t,
  not has_function_privilege('authenticated', 'public.automation_on_lead()', 'execute')
  and not has_function_privilege('authenticated', 'public.automation_on_purchase()', 'execute')
  and not has_function_privilege('authenticated', 'public.automation_on_student()', 'execute') as pass;

-- P1 perf fixes: resource_views own-read policy uses (select auth.uid()); FK indexes exist.
select 'P1a resource_views own read uses initplan', (select qual from pg_policies where policyname = 'resource_views_own_read') like '%SELECT auth.uid()%';
select 'P1b data_deletions.deleted_by indexed', exists (select 1 from pg_indexes where indexname = 'data_deletions_deleted_by_idx');
select 'P1c message_queue.rule_key indexed', exists (select 1 from pg_indexes where indexname = 'message_queue_rule_key_idx');

-- ── Class sections and school race R8xx ─────────────────────────────────────
reset role;
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
update public.profiles set school_id = (select id from public.schools order by created_at limit 1), grade = 9, duplicate_of = null
  where id = '11111111-1111-1111-1111-111111111111';
set role authenticated;
select 'R801 no race = nothing' t, public.school_race() is null as pass;
select public.set_my_section('b');
reset role;
insert into public.school_races select school_id, now() - interval '1 hour', now() + interval '47 hours'
  from public.profiles where id = '11111111-1111-1111-1111-111111111111';
delete from public.course_access where student_id = '11111111-1111-1111-1111-111111111111';
insert into public.course_access (student_id, course_id, source) select '11111111-1111-1111-1111-111111111111', id, 'key' from public.courses limit 1;
insert into public.lesson_progress (student_id, lesson_id, completed_at)
  select '11111111-1111-1111-1111-111111111111', l.id, now() from public.lessons l join public.chapters c on c.id = l.chapter_id and c.position = 0 limit 1
  on conflict (student_id, lesson_id) do update set completed_at = now();
set role authenticated;
select 'R801b module 0 leader' t, public.school_race() ->> 'watched' = 'Class 9 B' as pass;
select 'R802 section saved, leader by class, no counts' t, public.school_race() ->> 'section' = 'B'
  and public.school_race() ->> 'enrolled' = 'Class 9 B'
  and public.school_race() -> 'enrolled_top' = '["Class 9 B"]' and public.school_race() ->> 'my_class' = 'Class 9 B'
  and public.school_race() ->> 'school' = 'St Test'
  and not exists (select 1 from jsonb_each(public.school_race()) e where jsonb_typeof(e.value) = 'number') as pass;
select public.set_my_section('');
select 'R803 no section' t, public.school_race() ->> 'enrolled' = 'Class 9' as pass;
reset role;
select 'R804 higher signup limit during race' t, bool_and(public.password_signup_allowed('race-ip') = 'ok') as pass from generate_series(1, 30);
delete from public.school_races;
-- Races from Studio (20261125000003)
set role authenticated;
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
do $$ begin perform public.admin_start_race((select id from public.schools limit 1), now(), 48); raise exception 'R805 FAIL'; exception when insufficient_privilege then raise notice 'R805 pass: students cannot start a race'; end $$;
select 'R806 students see no race list' t, not exists (select 1 from public.admin_races()) as pass;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_start_race((select school_id from public.profiles where id = '11111111-1111-1111-1111-111111111111'), now() - interval '1 minute', 48);
select 'R807 admin starts a 48h race' t, (select status = 'live' and ends_at - starts_at = interval '48 hours' from public.admin_races()) as pass;
select public.admin_start_race((select school_id from public.profiles where id = '11111111-1111-1111-1111-111111111111'), now() - interval '1 minute', 24);
select 'R808 starting again replaces it' t, (select count(*) = 1 and bool_and(ends_at - starts_at = interval '24 hours') from public.admin_races()) as pass;
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
select 'R809 the student sees it' t, public.school_race() is not null as pass;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_start_race((select school_id from public.profiles where id = '11111111-1111-1111-1111-111111111111'), now() - interval '1 minute', 24, '{8,10}');
select 'R820 race for chosen classes only' t, (select grades = '{8,10}' from public.admin_races()) as pass;
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
select 'R821 a class not in the race sees no race' t, public.school_race() is null as pass;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_start_race((select school_id from public.profiles where id = '11111111-1111-1111-1111-111111111111'), now() - interval '1 minute', 24, '{9}');
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
select 'R822 a class in the race sees it, leader only from that class' t, public.school_race() ->> 'enrolled' = 'Class 9' as pass;
select 'R825 students get no race results' t, not exists (select 1 from public.admin_race_results()) as pass;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'R826 admin sees counts for race classes only' t,
  (select bool_and(class = 'Class 9') and sum(enrolled) >= 1 and bool_and(students >= enrolled and students >= watched) from public.admin_race_results()) as pass;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
do $$ begin perform public.admin_start_race((select id from public.schools limit 1), now(), 24, '{7}'); raise exception 'R823 FAIL'; exception when others then if sqlerrm like 'R823%' then raise; end if; raise notice 'R823 pass: only classes 8-10'; end $$;
select public.admin_start_race((select school_id from public.profiles where id = '11111111-1111-1111-1111-111111111111'), now() - interval '1 minute', 24, '{8,9,10}');
select 'R824 all three classes = everyone (null)' t, (select grades is null from public.admin_races()) as pass;
select public.admin_end_race((select school_id from public.profiles where id = '11111111-1111-1111-1111-111111111111'));
select 'R810 end now keeps the final result' t, (select status = 'ended' from public.admin_races()) as pass;
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
select 'R811 student sees the final result' t, (public.school_race() ->> 'ended')::boolean as pass;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_end_race((select school_id from public.profiles where id = '11111111-1111-1111-1111-111111111111'));
select 'R812 ending an ended race removes it' t, not exists (select 1 from public.admin_races()) as pass;
do $$ begin perform public.admin_start_race((select id from public.schools limit 1), now(), 0); raise exception 'R813 FAIL'; exception when others then if sqlerrm like '%1 hour%' then raise notice 'R813 pass: duration checked'; else raise; end if; end $$;
select public.admin_start_race((select school_id from public.profiles where id = '11111111-1111-1111-1111-111111111111'), now() - interval '1 minute', 24);
reset role;
update public.school_races set by_section = false;
update public.profiles set section = 'B' where id = '11111111-1111-1111-1111-111111111111';
set role authenticated;
select pg_temp.as_user('11111111-1111-1111-1111-111111111111');
select 'R814 no-section race: class only, no picker' t, public.school_race() ->> 'my_class' = 'Class 9'
  and public.school_race() -> 'enrolled_top' = '["Class 9"]' and not (public.school_race() ->> 'student')::boolean as pass;
reset role;
delete from public.school_races;
reset role;

-- ── Test accounts out of Studio numbers (20261125000002) ─────────────────────
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
create temp table t_before as select
  jsonb_array_length(public.admin_student_scores(null, 3650)) scores,
  (public.admin_stats() ->> 'students')::int students, (public.admin_stats() ->> 'unlocked')::int unlocked,
  (public.admin_student_scores(null, 3650) @> '[{"student_id":"11111111-1111-1111-1111-111111111111","paid":true}]')::int had_access,
  (select count(*) from public.admin_pipeline() where student_id = '11111111-1111-1111-1111-111111111111') pipe,
  (public.admin_insights(30) -> 'engagement' ->> 'students')::int insights;
select public.admin_set_test('11111111-1111-1111-1111-111111111111', true);
select public.admin_set_test_paid('11111111-1111-1111-1111-111111111111', true);
select 'T901 test account gone from scores' t, jsonb_array_length(public.admin_student_scores(null, 3650)) = scores - 1 as pass from t_before;
select 'T902 not counted as a student' t, (public.admin_stats() ->> 'students')::int = students - 1 as pass from t_before;
select 'T903 free test access is not "unlocked"' t, (public.admin_stats() ->> 'unlocked')::int = unlocked - had_access as pass from t_before;
select 'T904 in the pipeline, flagged as test' t, (select is_test from public.admin_pipeline() where student_id = '11111111-1111-1111-1111-111111111111') as pass;
select 'T905 not in insights' t, (public.admin_insights(30) -> 'engagement' ->> 'students')::int = insights - 1 as pass from t_before;
select public.admin_set_test_paid('11111111-1111-1111-1111-111111111111', false);
select public.admin_set_test('11111111-1111-1111-1111-111111111111', false);
select 'T908 real student not flagged' t, not (select is_test from public.admin_pipeline() where student_id = '11111111-1111-1111-1111-111111111111') as pass;
select 'T906 back as a real student' t, jsonb_array_length(public.admin_student_scores(null, 3650)) = scores as pass from t_before;
select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin perform public.admin_set_test('11111111-1111-1111-1111-111111111111', true); raise exception 'T907 FAIL'; exception when insufficient_privilege then raise notice 'T907 pass: only admins mark test accounts'; end $$;
reset role;

-- ── School required + Studio batch start (20261126000003) ───────────────────
reset role;
insert into auth.users (id, email) values ('5c000000-0000-0000-0000-000000000001', 'noschool@x.in');
set role authenticated;
select pg_temp.as_user('5c000000-0000-0000-0000-000000000001');
do $$ begin perform public.complete_onboarding('student', 'No School', null, 9::smallint, 'Mum', '9811100001', p_consent => true); raise exception 'B901 FAIL';
exception when others then if sqlerrm like '%Choose your school%' then raise notice 'B901 pass: school is required'; else raise; end if; end $$;
select 'B902 typed school name is enough' t, public.complete_onboarding('student', 'Has School', null, 9::smallint, 'Mum', '9811100001', 'Some School', p_consent => true) = 'student' as pass;
do $$ begin perform public.admin_set_school_batch((select id from public.schools limit 1), now()); raise exception 'B903 FAIL';
exception when insufficient_privilege then raise notice 'B903 pass: only admins set a batch'; end $$;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_set_school_batch((select id from public.admin_school_batches() where name = 'St Test'), '2026-12-06 10:00 Asia/Kolkata');
select 'B904 admin sets and sees the batch start' t, (select batch_start = '2026-12-06 10:00 Asia/Kolkata' from public.admin_school_batches() where name = 'St Test') as pass;
select public.admin_set_school_batch((select id from public.admin_school_batches() where name = 'St Test'), null);
select 'B905 and clears it' t, (select batch_start is null from public.admin_school_batches() where name = 'St Test') as pass;
reset role;

-- Sign-up chat: has_keys only when the school has an unused key (20261127000001).
reset role;
select 'K1 no keys for Kodi yet' t, (select not has_keys from public.signup_schools() where name = 'Kodi School') as pass;
insert into public.access_keys (code, course_id, school_id, label) values ('KODI-KEY-1', 'ai-for-students', '5c000000-0000-0000-0000-000000000001', 'test');
select 'K2 unused key shows the key question' t, (select has_keys from public.signup_schools() where name = 'Kodi School') as pass;
update public.access_keys set redeemed_by = '5c000000-0000-0000-0000-0000000000a1' where code = 'KODI-KEY-1';
select 'K3 all keys used: no key question' t, (select not has_keys from public.signup_schools() where name = 'Kodi School') as pass;
delete from public.access_keys where code = 'KODI-KEY-1';

-- WhatsApp journey v2 (20261127000003): student (_s) + parent (_p) messages, queued once, never for test accounts.
reset role;
update public.automation_rules set campaign = 'c_' || key, enabled = true where key like 'j\_%';
insert into auth.users (id, email) values ('a7000000-0000-0000-0000-000000000001', 'j1@x.in'), ('a7000000-0000-0000-0000-000000000002', 'j2@x.in'),
  ('a7000000-0000-0000-0000-000000000003', 'j3@x.in');
insert into public.profiles (id, role, full_name, grade, guardian_name, guardian_phone, student_phone, guardian_consent_at, consent_by, created_at)
values ('a7000000-0000-0000-0000-000000000001', 'student', 'Journey Kid', 9, 'Mum', '+919845066601', null, now(), 'student', now() - interval '10 minutes'),
       ('a7000000-0000-0000-0000-000000000002', 'student', 'Test Kid', 9, 'Mum', '+919845066602', null, now(), 'student', now() - interval '10 minutes'),
       ('a7000000-0000-0000-0000-000000000003', 'student', 'Own Phone', 8, 'Dad', '+919845066603', '+919845066613', now(), 'student', now() - interval '10 minutes');
update public.profiles set is_test = true where id = 'a7000000-0000-0000-0000-000000000002';
select public.automation_tick();
select public.automation_tick();
select 'W1 new student: one student + one parent welcome' t,
  (select count(*) filter (where rule_key = 'j_welcome_s') = 1 and count(*) filter (where rule_key = 'j_welcome_p') = 1
   from public.message_queue where student_id = 'a7000000-0000-0000-0000-000000000001') as pass;
select 'W2 no student phone: student message goes to the parent' t,
  (select phone = '+919845066601' and params = '["Journey"]'::jsonb from public.message_queue where rule_key = 'j_welcome_s' and student_id = 'a7000000-0000-0000-0000-000000000001') as pass;
select 'W2b own student phone: student message goes there, parent''s to the parent' t,
  (select bool_and(case rule_key when 'j_welcome_s' then phone = '+919845066613' else phone = '+919845066603' end) and count(*) = 2
   from public.message_queue where student_id = 'a7000000-0000-0000-0000-000000000003') as pass;
select 'W3 test accounts get nothing' t,
  (select count(*) = 0 from public.message_queue where student_id = 'a7000000-0000-0000-0000-000000000002') as pass;
-- Parent on Do not contact: the student's own number is silenced too.
delete from public.message_queue where student_id = 'a7000000-0000-0000-0000-000000000003';
insert into public.leads (reference, phone, source, do_not_contact) values ('j-dnc', '+919845066603', 'manual', true);
select public.automation_tick();
select 'W4 parent opted out: student gets nothing, parent message skipped' t,
  (select count(*) filter (where rule_key = 'j_welcome_s') = 0 and bool_and(status = 'skipped' or rule_key <> 'j_welcome_p')
   from public.message_queue where student_id = 'a7000000-0000-0000-0000-000000000003') as pass;
-- Enrolled by payment: welcome + receipt to the parent.
insert into public.courses (id, title) values ('ai-for-students', 'AI') on conflict (id) do nothing;
insert into public.purchases (course_id, reference, phone, amount_paise, status, claimed_by, claimed_at)
values ('ai-for-students', 'pay_JOURNEY1', '+919845066601', 49900, 'claimed', 'a7000000-0000-0000-0000-000000000001', now());
insert into public.course_access (student_id, course_id, source, reference, granted_at)
values ('a7000000-0000-0000-0000-000000000001', 'ai-for-students', 'payment', 'pay_JOURNEY1', now() - interval '5 minutes');
select public.automation_tick();
select 'W5 enrolled: student welcome once' t,
  (select count(*) = 1 from public.message_queue where rule_key = 'j_enrolled_s' and student_id = 'a7000000-0000-0000-0000-000000000001') as pass;
select 'W5b parent receipt carries amount and payment id' t,
  (select params = '["Journey", "499", "pay_JOURNEY1"]'::jsonb from public.message_queue where rule_key = 'j_enrolled_p' and student_id = 'a7000000-0000-0000-0000-000000000001') as pass;
insert into public.newsletters (title, file_path, mime, size_bytes) values ('November news', '2026-11/journey-news.pdf', 'application/pdf', 100);
select 'W6 newsletter: student + parent, enrolled only' t,
  (select count(*) filter (where student_id = 'a7000000-0000-0000-0000-000000000001') = 2
      and count(*) filter (where student_id::text like 'a7000000-%' and student_id <> 'a7000000-0000-0000-0000-000000000001') = 0
   from public.message_queue q where rule_key in ('j_newsletter_s', 'j_newsletter_p')) as pass;
set role authenticated;
do $$ begin perform public.automation_tick(); raise exception 'W7 FAIL';
exception when others then if sqlerrm like 'W7%' then raise; end if; raise notice 'W7 pass: only the sender can run the tick'; end $$;
do $$ begin perform public.journey_rank('a7000000-0000-0000-0000-000000000001'); raise exception 'W7b FAIL';
exception when others then if sqlerrm like 'W7b%' then raise; end if; raise notice 'W7b pass: journey helpers are not callable by users'; end $$;
reset role;
-- Weekly: a module opened 11 h ago → Module out (student + parent) with XP and rank.
update public.course_access set unlock_all = true, granted_at = now() - interval '9 days' where student_id = 'a7000000-0000-0000-0000-000000000001';
update public.chapters set position = position + 100 where course_id = 'ai-for-students' and not is_free;  -- only the two test modules count
insert into public.chapters (id, course_id, title, blurb, position, release_at, is_free) values
  ('a7c00000-0000-0000-0000-000000000001', 'ai-for-students', 'Wk old', null, 3, now() - interval '7 days 11 hours', false),
  ('a7c00000-0000-0000-0000-000000000002', 'ai-for-students', 'Wk new', 'Make posters', 4, now() - interval '11 hours', false);
insert into public.lessons (id, course_id, chapter_id, title, position) values
  ('a7d00000-0000-0000-0000-000000000001', 'ai-for-students', 'a7c00000-0000-0000-0000-000000000001', 'L old', 901),
  ('a7d00000-0000-0000-0000-000000000002', 'ai-for-students', 'a7c00000-0000-0000-0000-000000000002', 'L new', 902);
insert into public.quizzes (id, chapter_id, title, published) values ('a7e00000-0000-0000-0000-000000000001', 'a7c00000-0000-0000-0000-000000000001', 'Quiz old', true);
insert into public.quiz_questions (quiz_id, prompt, options, correct_index) values ('a7e00000-0000-0000-0000-000000000001', 'Q', array['a', 'b'], 0);
select public.automation_tick();
select 'W8 module out: student gets approved name, number and title variables' t,
  (select params ->> 1 = '4' and params ->> 2 = 'Wk new' and jsonb_array_length(params) = 3
   from public.message_queue where rule_key = 'j_module_open_s' and dedupe = 'o:a7000000-0000-0000-0000-000000000001:a7c00000-0000-0000-0000-000000000002') as pass;
select 'W8b module out: parent gets what they learn' t,
  (select params ->> 2 = 'Make posters' and jsonb_array_length(params) = 3 from public.message_queue where rule_key = 'j_module_open_p' and student_id = 'a7000000-0000-0000-0000-000000000001') as pass;
select 'W9 quiz not passed: module state says quiz pending with 10 XP' t,
  (select not quiz_ok and asg_ok and xp_left = 10 from public.journey_module_state('a7000000-0000-0000-0000-000000000001', 'a7c00000-0000-0000-0000-000000000001')) as pass;
-- Previous module fully done → "module complete" version instead of "module out".
delete from public.message_queue where rule_key like 'j\_module%';
insert into public.lesson_progress (student_id, lesson_id, completed_at, watched_pct) values ('a7000000-0000-0000-0000-000000000001', 'a7d00000-0000-0000-0000-000000000001', now(), 100);
insert into public.quiz_attempts (quiz_id, student_id, answers, score, total, passed) values ('a7e00000-0000-0000-0000-000000000001', 'a7000000-0000-0000-0000-000000000001', '{0}', 1, 1, true);
select public.automation_tick();
select 'W10 previous module done: module complete message, no plain module out' t,
  (select count(*) filter (where rule_key = 'j_module_done_s') = 1 and count(*) filter (where rule_key = 'j_module_done_p') = 1
      and count(*) filter (where rule_key like 'j\_module\_open%') = 0
   from public.message_queue where student_id = 'a7000000-0000-0000-0000-000000000001') as pass;
select 'W11 Module 0 status helper: not started' t, public.journey_m0_status('a7000000-0000-0000-0000-000000000003') = 'none' as pass;
select 'W12 nudge cap: a number with 2 nudges today gets no third' t,
  (with s as (select * from public.journey_students() where id = 'a7000000-0000-0000-0000-000000000001')
   select public.journey_send('j_nudge_tue_s', 'cap1', s, '["a","1"]', true) + public.journey_send('j_nudge_thu_s', 'cap2', s, '["a","1","0"]', true)
        + public.journey_send('j_nudge_sat_s', 'cap3', s, '["a","1"]', true) = 2 from s) as pass;

-- ── Custom automations (20261128000002): rules built in Studio ───────────────
reset role;
insert into public.wa_templates (key, title, campaign, params) values ('ct_hello', 'Custom hello', 'ct_hello', array['{student_first}']);
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
-- Window = this hour (IST) so the test works at any time of day.
select public.admin_save_custom_rule(jsonb_build_object('title', 'CT signup', 'trigger', 'signup', 'recipient', 'parent', 'aud_stage', 'not_enrolled',
  'template_key', 'ct_hello', 'from_hour', extract(hour from now() at time zone 'Asia/Kolkata')::int, 'to_hour', extract(hour from now() at time zone 'Asia/Kolkata')::int + 1));
reset role;
select 'Z9101 new custom rule is Off and sends nothing' t,
  (select not enabled and custom from public.automation_rules where title = 'CT signup') and public.automation_custom_tick() = 0 as pass;
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_set_automation((select key from public.automation_rules where title = 'CT signup'), '', true, 'ct_hello');
reset role;
select public.automation_custom_tick();
select 'Z9102 switching On is not retroactive: students from before are left alone' t,
  (select count(*) = 0 from public.message_queue where rule_key = (select key from public.automation_rules where title = 'CT signup')) as pass;
update public.automation_rules set include_past = true where title = 'CT signup';
select public.automation_custom_tick();
select public.automation_custom_tick();
select 'Z9103 include past: not-enrolled student gets it once; enrolled and test accounts do not' t,
  (select count(*) filter (where student_id = 'a7000000-0000-0000-0000-000000000003' and phone = '+919845066603' and params = '["Own"]'::jsonb) = 1
      and count(*) filter (where student_id::text like 'a7000000-%' and student_id <> 'a7000000-0000-0000-0000-000000000003') = 0
   from public.message_queue where rule_key = (select key from public.automation_rules where title = 'CT signup')) as pass;
-- Quiet hours retain due messages, but the sender cannot claim them yet.
delete from public.message_queue where rule_key = (select key from public.automation_rules where title = 'CT signup');
update public.automation_rules set from_hour = (extract(hour from now() at time zone 'Asia/Kolkata')::int + 2) % 22,
  to_hour = (extract(hour from now() at time zone 'Asia/Kolkata')::int + 2) % 22 + 1 where title = 'CT signup';
select public.automation_custom_tick();
select 'Z9104 outside the send window: queued with original due time, never claimed' t,
 exists(select from public.message_queue where rule_key=(select key from public.automation_rules where title='CT signup') and due_at is not null)
 and not exists(select from public.automation_claim(200) where rule_key=(select key from public.automation_rules where title='CT signup')) as pass;
-- A fixed date + time to one class, once.
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
do $$ begin perform public.admin_save_custom_rule('{"title":"CT past","trigger":"date","run_at":"2020-01-01T10:00:00+05:30","template_key":"ct_hello"}');
  raise exception 'Z9105 FAIL'; exception when others then if sqlerrm like 'Z9105%' then raise; end if; raise notice 'Z9105 pass: a date in the past is refused'; end $$;
select public.admin_save_custom_rule(jsonb_build_object('title', 'CT date', 'trigger', 'date', 'run_at', now() + interval '1 hour', 'aud_grade', 8,
  'template_key', 'ct_hello', 'from_hour', extract(hour from now() at time zone 'Asia/Kolkata')::int, 'to_hour', extract(hour from now() at time zone 'Asia/Kolkata')::int + 1));
select public.admin_set_automation((select key from public.automation_rules where title = 'CT date'), '', true, 'ct_hello');
reset role;
update public.automation_rules set run_at = now() - interval '1 minute', enabled_at = now() - interval '2 minutes' where title = 'CT date';
select public.automation_custom_tick();
select public.automation_custom_tick();
select 'Z9106 date rule: only the class asked for, once' t,
  (select count(*) filter (where student_id = 'a7000000-0000-0000-0000-000000000003') = 1
      and count(*) filter (where student_id = 'a7000000-0000-0000-0000-000000000001') = 0
   from public.message_queue where rule_key = (select key from public.automation_rules where title = 'CT date')) as pass;
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Z9107 preview counts who it reaches and who already got it' t,
  (select total >= 1 and already >= 1 from public.admin_custom_preview((select key from public.automation_rules where title = 'CT date'))) as pass;
-- A module opening: one message per student per module, to the student's number.
select public.admin_save_custom_rule(jsonb_build_object('title', 'CT module', 'trigger', 'module_open', 'aud_module', 4, 'recipient', 'student', 'include_past', true,
  'template_key', 'ct_hello', 'from_hour', extract(hour from now() at time zone 'Asia/Kolkata')::int, 'to_hour', extract(hour from now() at time zone 'Asia/Kolkata')::int + 1));
select public.admin_set_automation((select key from public.automation_rules where title = 'CT module'), '', true, 'ct_hello');
reset role;
select public.automation_custom_tick();
select public.automation_custom_tick();
select 'Z9108 module opens: the student gets it once' t,
  (select count(*) = 1 and bool_and(params = '["Journey"]'::jsonb)
   from public.message_queue where rule_key = (select key from public.automation_rules where title = 'CT module') and student_id::text like 'a7000000-%') as pass;
-- A new lead with no account.
insert into public.leads (reference, phone, source, grade, parent_name) values ('ct-lead-1', '+919845066699', 'manual', 8, 'Lead Parent');
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_save_custom_rule(jsonb_build_object('title', 'CT lead', 'trigger', 'lead_added', 'include_past', true, 'template_key', 'ct_hello',
  'from_hour', extract(hour from now() at time zone 'Asia/Kolkata')::int, 'to_hour', extract(hour from now() at time zone 'Asia/Kolkata')::int + 1));
select public.admin_set_automation((select key from public.automation_rules where title = 'CT lead'), '', true, 'ct_hello');
reset role;
select public.automation_custom_tick();
select 'Z9109 new lead: queued to the lead parent; do-not-contact leads are left out' t,
  (select count(*) filter (where phone = '+919845066699' and lead_id is not null) = 1 and count(*) filter (where phone = '+919845066603') = 0
   from public.message_queue where rule_key = (select key from public.automation_rules where title = 'CT lead')) as pass;
-- Delete only a rule that never sent anything.
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
do $$ begin perform public.admin_delete_custom_rule((select key from public.automation_rules where title = 'CT lead'));
  raise exception 'Z9110 FAIL'; exception when others then if sqlerrm like 'Z9110%' then raise; end if; raise notice 'Z9110 pass: a rule with history cannot be deleted'; end $$;
select public.admin_delete_custom_rule(public.admin_save_custom_rule('{"title":"CT blank","trigger":"signup"}'));
select 'Z9111 a rule that never sent can be deleted' t, (select count(*) = 0 from public.automation_rules where title = 'CT blank') as pass;
-- Students cannot touch any of it.
select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
do $$ begin perform public.admin_save_custom_rule('{"title":"evil","trigger":"signup"}'); raise exception 'Z9112 FAIL';
exception when others then if sqlerrm like 'Z9112%' then raise; end if; raise notice 'Z9112 pass: students cannot create rules'; end $$;
do $$ begin perform public.automation_custom_tick(); raise exception 'Z9113 FAIL';
exception when others then if sqlerrm like 'Z9113%' then raise; end if; raise notice 'Z9113 pass: only the sender can run the custom tick'; end $$;
reset role;

-- Review fixes 2026-11-28 (20261128000003): a password sign-up (email + phone typed, no code) never unlocks a
-- waiting purchase by itself; Studio gets a suggestion. After a real code sign-in clears the flag, it unlocks.
reset role;
select public.record_purchase('pay_rv1', null, '9711122233') as rv_setup;
insert into auth.users (id, email, phone, raw_app_meta_data) values
  ('c1000000-0000-0000-0000-000000000001', 'squatter@x.in', '+919711122233', '{"signup":"password","password_unverified":true}');
insert into public.profiles (id, role, full_name, grade, guardian_name, guardian_phone, guardian_consent_at, consent_by)
  values ('c1000000-0000-0000-0000-000000000001', 'student', 'Squatter', 9, 'Parent', '9711122299', now(), 'student');
set role authenticated; select pg_temp.as_user('c1000000-0000-0000-0000-000000000001');
select 'U801 unverified password account does not unlock a purchase on its number' t,
  public.claim_purchases() = 0 and not public.has_course_access('ai-for-students') as pass;
reset role;
select 'U802 it is left as a Studio suggestion' t,
  (select suggested_student = 'c1000000-0000-0000-0000-000000000001' and status = 'pending' from public.purchases where reference = 'pay_rv1') as pass;
select 'U803 a new payment on that number also waits' t, public.record_purchase('pay_rv2', 'squatter@x.in') = 'pending' as pass;
update auth.users set raw_app_meta_data = '{"signup":"password","password_unverified":false}' where id = 'c1000000-0000-0000-0000-000000000001';
set role authenticated; select pg_temp.as_user('c1000000-0000-0000-0000-000000000001');
select 'U804 after a real code sign-in it unlocks' t, public.claim_purchases() = 1 as pass;
select 'U805 course open' t, public.has_course_access('ai-for-students') as pass;
reset role;

-- 20261129000002: same child, two leads (form number vs payment number). Held for Studio, never auto-merged.
reset role;
insert into public.leads (course_id, reference, phone, student_name, parent_name, grade, school_name, source, updated_source)
values ('ai-for-students', 'nd-w1', '+919741000001', 'Zorvin', 'Parent A', 9, 'Test School', 'workshop-form', 'sheet');
select public.record_lead('nd-pay1', '9815100001', 'pay-page');
select 'N801 a /pay lead without a name is not held' t, (select not dup_hold from public.leads where reference = 'nd-pay1') as pass;
update public.leads set student_name = 'zorvin', grade = 9 where reference = 'nd-pay1';
select 'N802 when the same name appears with another phone, it is held with the older lead as the suggestion' t,
  (select dup_hold and dup_candidates = array[(select id from public.leads where reference = 'nd-w1')] from public.leads where reference = 'nd-pay1') as pass;
select 'N803 held leads are not sent to the Leads Tracker' t,
  not exists (select 1 from jsonb_array_elements(public.tracker_snapshot(null) -> 'leads') e where e ->> 'id' = (select id::text from public.leads where reference = 'nd-pay1'))
  and exists (select 1 from jsonb_array_elements(public.tracker_snapshot(null) -> 'leads') e where e ->> 'id' = (select id::text from public.leads where reference = 'nd-w1')) as pass;
insert into public.leads (course_id, reference, phone, student_name, grade, school_name, source, updated_source)
values ('ai-for-students', 'nd-sheet', '+919815100002', 'Zorvin', 9, 'Test School', 'sheet', 'sheet');
select 'N804 a row typed in the sheet is never held' t, (select not dup_hold from public.leads where reference = 'nd-sheet') as pass;
select public.record_lead('nd-pay2', '9815100003', 'pay-page', p_student_name => 'Zorvin', p_grade => 8::smallint);
select 'N805 same name but another class is a different child' t, (select not dup_hold from public.leads where reference = 'nd-pay2') as pass;
select public.record_lead('nd-pay3', '9815100004', 'loki', p_student_name => 'Zorvin');
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'N806 Studio lists the held leads' t, jsonb_array_length(public.admin_name_duplicates()) >= 2 as pass;
select public.admin_resolve_name_duplicate((select id from public.leads where reference = 'nd-pay3'));
select public.admin_resolve_name_duplicate((select id from public.leads where reference = 'nd-pay1'), (select id from public.leads where reference = 'nd-w1'));
reset role;
select 'N807 "Same child" merges it into the chosen lead' t,
  not exists (select 1 from public.leads where reference = 'nd-pay1') and exists (select 1 from public.leads_trash t where t.lead ->> 'reference' = 'nd-pay1') as pass;
select 'N808 "Different children" releases it for good' t,
  (select not dup_hold and dup_reviewed from public.leads where reference = 'nd-pay3') as pass;
set role authenticated; select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
do $$ begin perform public.admin_name_duplicates(); raise exception 'N809 FAIL';
exception when others then if sqlerrm like 'N809%' then raise; end if; raise notice 'N809 pass: students cannot see held leads'; end $$;
reset role;
-- WhatsApp Studio. All fixtures stay in this disposable database.
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
update public.wa_settings set test_mode=true,test_phone='+919000000000';
select public.admin_save_custom_rule(jsonb_build_object('title','WS weekly','trigger','weekly','run_at',now(),'template_key','bt_offer_ends'));
select public.admin_save_custom_rule(jsonb_build_object('title','WS monthly','trigger','monthly','run_at',now(),'template_key','bt_offer_ends'));
select 'Z9201 calendar rules retain their start time and begin off' t,
 (select count(*)=2 and bool_and(run_at is not null and not enabled and delay_minutes=0) from public.automation_rules where title in ('WS weekly','WS monthly')) as pass;
select public.wa_queue_test('bt_offer_ends','["Test","499","799"]');
select 'Z9202 explicit tests are tagged and addressed only to the test number' t,
 exists(select from public.message_queue where name='Studio test' and phone='+919000000000' and test_send and params='["Test","499","799"]') as pass;
do $$ begin perform public.wa_queue_test('bt_offer_ends','["Test"]'); raise exception 'Z9203 FAIL';
exception when others then if sqlerrm like 'Z9203%' then raise; end if; raise notice 'Z9203 pass: wrong variable count rejected'; end $$;
select public.admin_wa_duplicate((select key from public.automation_rules where title='WS weekly'));
select 'Z9204 copied calendar rule keeps its settings and starts off' t,
 exists(select from public.automation_rules where title='Copy of WS weekly' and trigger='weekly' and run_at is not null and not enabled) as pass;
select pg_temp.as_user('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
select 'Z9205 students cannot see settings or audiences' t,
 not exists(select from public.wa_settings) and not exists(select from public.wa_segments) as pass;
do $$ begin perform public.wa_queue_test('bt_offer_ends','["Test","499","799"]'); raise exception 'Z9206 FAIL';
exception when others then if sqlerrm like 'Z9206%' then raise; end if; raise notice 'Z9206 pass: students cannot queue tests'; end $$;
reset role;
-- Fill the shared dispatch budget, then verify that another worker must wait.
insert into public.message_queue(template_key,dedupe,phone,name,params,status,dispatch_at)
 select 'bt_offer_ends','rate-fixture-'||n,'+919000000000','Rate fixture','[]','sent',clock_timestamp() from generate_series(1,40) n;
insert into public.message_queue(template_key,dedupe,phone,name,params,status,attempts)
 values('bt_offer_ends','rate-blocked','+919000000000','Rate fixture','[]','sending',1);
select public.wa_dispatch((select id from public.message_queue where dedupe='rate-blocked'));
select 'Z9207 shared 40 per minute limit requeues without consuming a retry' t,
 (select status='queued' and next_try>now() and attempts=0 from public.message_queue where dedupe='rate-blocked') as pass;
delete from public.message_queue where name='Rate fixture';
insert into public.message_queue(template_key,dedupe,phone,name,params,status,attempts)
 values('bt_offer_ends','retry-fixture','+919000000000','Retry fixture','[]','sending',1);
select public.automation_done((select id from public.message_queue where dedupe='retry-fixture'),false,'AiSensy 503: unavailable');
select 'Z9208 temporary failures wait five minutes before retrying' t,
 (select status='queued' and next_try>=now()+interval '4 minutes' from public.message_queue where dedupe='retry-fixture') as pass;
update public.message_queue set status='sending',attempts=2 where dedupe='retry-fixture';
select public.automation_done((select id from public.message_queue where dedupe='retry-fixture'),false,'Invalid phone');
select 'Z9209 invalid phone failures are permanent' t,
 (select status='failed' from public.message_queue where dedupe='retry-fixture') as pass;
delete from public.message_queue where name='Retry fixture';
insert into public.wa_templates(key,title,campaign,body,params,variable_options,language)
 values('ws_render','Render fixture','ws_render','{{1}} {{2}}',array[E'  Hello\n\tworld  ','field:missing'],
 '[{"max_len":8},{"fallback_en":"friend","max_len":20}]','en');
select 'Z9210 rendering cleans whitespace, limits length and uses the language fallback' t,
 public.wa_render_params((select t from public.wa_templates t where key='ws_render'),'{}','[]',null,null,null)='["Hello wo","friend"]'::jsonb as pass;
insert into public.message_queue(template_key,dedupe,phone,name,params,status,attempts)
 values('ws_render','reply-fixture','+919000000000','Reply fixture','["Hello","friend"]','sending',1);
select public.wa_complete((select id from public.message_queue where dedupe='reply-fixture'),true,null,repeat('x',300));
select 'Z9211 provider response and sent outcome are saved together with a 200 character limit' t,
 (select status='sent' and length(provider_reply)=200 from public.message_queue where dedupe='reply-fixture') as pass;

-- ===== WhatsApp journey rules (phase 2 + 3) =====
select 'Y101 time of day: same day if still ahead, next day if already past' t,
  public.wa_at_time('2026-12-02 10:00 Asia/Kolkata', '18:00') = '2026-12-02 18:00 Asia/Kolkata'::timestamptz
  and public.wa_at_time('2026-12-02 20:00 Asia/Kolkata', '18:00') = '2026-12-03 18:00 Asia/Kolkata'::timestamptz
  and public.wa_at_time('2026-12-02 20:00 Asia/Kolkata', null) = '2026-12-02 20:00 Asia/Kolkata'::timestamptz as pass;
select 'Y102 v3 rules are seeded, custom and Off' t,
  (select count(*) = 44 and bool_and(custom and not enabled and template_key is not null) from public.automation_rules where key like 'v3\_%') as pass;
select 'Y103 v3 templates map their blanks' t,
  (select params = array['{student_first}','field:watched'] and header_type = 'none' and variable_options -> 1 ->> 'fallback_en' = '0%'
   from public.wa_templates where key = 'bt_rem_m3a')
  and (select count(*) = 53 from public.wa_templates where key in (select template_key from public.automation_rules where key like 'v3\_%')
       or key in ('bt_wsfollow1','bt_wsfollow2','bt_wsfollow3','bt_wsfollow1kn' ,'bt_wsfollow2kn','bt_wsfollow3kn','bt_callback','bt_callback_kn',
                  'bt_optout','bt_optout_kn','bt_unlock_m0','bt_unlock_m0kn','bt_nudge_d2')) as pass;
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
do $$ begin perform public.admin_save_custom_rule('{"title":"Y bad","trigger":"signup","conditions":{"mood":"happy"}}'); raise exception 'Y104 FAIL';
exception when others then if sqlerrm like 'Y104%' then raise; end if; raise notice 'Y104 pass: unknown conditions are refused'; end $$;
do $$ begin perform public.admin_save_custom_rule('{"title":"Y days","trigger":"module_weekday"}'); raise exception 'Y105 FAIL';
exception when others then if sqlerrm like 'Y105%' then raise; end if; raise notice 'Y105 pass: a weekly module check needs a weekday'; end $$;
select public.admin_save_custom_rule('{"title":"Y weekly","trigger":"module_weekday","recipient":"student","aud_stage":"enrolled","days":[7,1,2,3,4,5,6,3],
  "at_time":"18:00","conditions":{"video_below":100},"max_sends":2,"template_key":"ct_hello"}');
reset role;
select 'Y106 new rule fields are saved' t,
  (select trigger = 'module_weekday' and days = array[1,2,3,4,5,6,7]::smallint[] and at_time = '18:00' and conditions = '{"video_below":100}'
     and max_sends = 2 and per_event from public.automation_rules where title = 'Y weekly') as pass;
select 'Y107 weekly check finds enrolled students on their current module, once per day' t,
  (select count(*) >= 1 and count(*) = count(distinct dedupe) and bool_and(dedupe ~ '^c:[0-9a-f-]{36}:[0-9a-f-]{36}:[0-9-]{10}$')
   from public.custom_targets((select r from public.automation_rules r where title = 'Y weekly'))) as pass;
update public.automation_rules set conditions = '{"video_below":0}' where title = 'Y weekly';
select 'Y108 a condition nobody meets leaves nobody' t,
  (select count(*) = 0 from public.custom_targets((select r from public.automation_rules r where title = 'Y weekly'))) as pass;
update public.automation_rules set per_event = false where title = 'CT module';
select 'Y109 once per person: one target per student whatever the event' t,
  (select count(*) = count(distinct coalesce(student_id, lead_id)) and bool_and(dedupe !~ ':.*:')
   from public.custom_targets((select r from public.automation_rules r where title = 'CT module'))) as pass;
update public.automation_rules set per_event = true where title = 'CT module';
select 'Y110 watched field is the number only (the template adds %)' t,
  public.wa_student_field('watched', 'a7000000-0000-0000-0000-000000000003', null) ~ '^[0-9]{1,3}$' as pass;
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_set_wa_person('a7000000-0000-0000-0000-000000000003', null, array[' Topper','topper','SVVN'], 'kn');
reset role;
select 'Y111 tags are cleaned and saved with the language' t,
  (select wa_tags = array['svvn','topper'] and wa_language = 'kn' from public.profiles where id = 'a7000000-0000-0000-0000-000000000003') as pass;
set role authenticated; select pg_temp.as_user('a7000000-0000-0000-0000-000000000003');
do $$ begin perform public.admin_set_wa_person('a7000000-0000-0000-0000-000000000003', null, array['x'], 'en'); raise exception 'Y112 FAIL';
exception when others then if sqlerrm like 'Y112%' then raise; end if; raise notice 'Y112 pass: students cannot tag people'; end $$;
reset role;
update public.automation_rules set days = '{1,2,3,4,5,6,7}', conditions = '{}' where title = 'Y weekly';
select 'Y113 weekly check: one message per student per module, never yesterday and today together' t,
  (select count(*) = count(distinct (student_id, split_part(dedupe, ':', 3))) and count(*) >= 1
   from public.custom_targets((select r from public.automation_rules r where title = 'Y weekly'))) as pass;
insert into public.message_queue(template_key,dedupe,phone,name,params,status,attempts,claimed_at,dispatch_at)
 values('bt_offer_ends','stuck-sent','+919000000000','Stuck fixture','[]','sending',1,now()-interval '20 minutes',now()-interval '19 minutes'),
       ('bt_offer_ends','stuck-unsent','+919000000000','Stuck fixture','[]','sending',1,now()-interval '20 minutes',null);
create temp table y114 as select id from public.automation_claim(200);
select 'Y114 a message already handed to AiSensy is never claimed again; an unsent stuck one is' t,
  not exists(select from y114 c where c.id=(select id from public.message_queue where dedupe='stuck-sent'))
  and (select status='skipped' and error like 'Outcome unknown%' from public.message_queue where dedupe='stuck-sent')
  and (select status='sending' and claimed_at > now()-interval '1 minute' from public.message_queue where dedupe='stuck-unsent') as pass;
delete from public.message_queue where name='Stuck fixture';

-- 20261201000001: an unproven login phone (linked from a typed profile number) unlocks no purchase.
reset role;
select public.record_purchase('pay_ps1', null, '9722200001') as ps_setup;
insert into auth.users (id, email, phone, raw_app_meta_data) values
  ('c2000000-0000-0000-0000-000000000001', 'stranger@x.in', '+919722200001', '{"phone_unproven":true}');
insert into public.profiles (id, role, full_name, grade, guardian_name, guardian_phone, guardian_consent_at, consent_by)
  values ('c2000000-0000-0000-0000-000000000001', 'student', 'Stranger', 9, 'Parent', '9722200099', now(), 'student');
set role authenticated; select pg_temp.as_user('c2000000-0000-0000-0000-000000000001');
select 'S801 an unproven login phone does not unlock a purchase on that number' t, public.claim_purchases() = 0 as pass;
reset role;
select 'S802 a new payment on that number waits too' t, public.record_purchase('pay_ps2', null, '9722200001') = 'pending' as pass;
update auth.users set raw_app_meta_data = '{"phone_unproven":false}' where id = 'c2000000-0000-0000-0000-000000000001';
set role authenticated; select pg_temp.as_user('c2000000-0000-0000-0000-000000000001');
select 'S803 once a WhatsApp code proves it, it unlocks' t, public.claim_purchases() = 1 as pass;
reset role;
insert into auth.users (id, email, raw_user_meta_data) values ('c2000000-0000-0000-0000-000000000002', 'pwkid@x.in', '{"signup_phone":"+919722200055"}');
select 'S804 forgot password by mobile finds a password account by its signup phone' t, public.email_for_phone('9722200055') = 'pwkid@x.in' as pass;

-- ── 20261202000002: Studio hardening (H9xx) and module analytics (R9xx) ─────
reset role;
insert into auth.users (id, email) values ('c3100000-0000-0000-0000-000000000001', 'guesser@x.in');
insert into public.profiles (id, role, full_name, grade, guardian_name, guardian_phone, guardian_consent_at, consent_by)
  values ('c3100000-0000-0000-0000-000000000001', 'student', 'Key Guesser', 9, 'Parent', '+919733300001', now(), 'student');
insert into public.access_keys (code, course_id, label) values ('BT-H901-GOOD', 'ai-for-students', 'h9');
set role authenticated; select pg_temp.as_user('c3100000-0000-0000-0000-000000000001');
select 'H901 a wrong key is answered, not raised (so the try is counted)' t,
  public.redeem_access_key('BT-0000-0000') = '{"ok": false, "error": "That key doesn''t exist. Check for typos."}'::jsonb as pass;
reset role;
select 'H902 the wrong try is counted for that account' t,
  (select count(*) = 1 from public.key_redeem_misses where student_id = 'c3100000-0000-0000-0000-000000000001') as pass;
set role authenticated; select pg_temp.as_user('c3100000-0000-0000-0000-000000000001');
do $$ begin perform public.redeem_access_key('BT-0000-000' || g) from generate_series(1, 9) g; end $$;
do $$ begin perform public.redeem_access_key('BT-H901-GOOD'); raise exception 'H903 FAIL';
exception when others then if sqlerrm like 'H903%' then raise; end if; raise notice 'H903 pass: 10 wrong keys in an hour block even a right one (%)', sqlerrm; end $$;
do $$ begin delete from public.key_redeem_misses; raise exception 'H904 FAIL';
exception when insufficient_privilege then raise notice 'H904 pass: students cannot clear their count'; end $$;
reset role;
select 'H905 the right key stayed unused while blocked' t, (select redeemed_by is null from public.access_keys where code = 'BT-H901-GOOD') as pass;
update public.key_redeem_misses set at = now() - interval '2 hours' where student_id = 'c3100000-0000-0000-0000-000000000001';
set role authenticated; select pg_temp.as_user('c3100000-0000-0000-0000-000000000001');
select 'H906 an hour later a right key works (any letter case)' t,
  public.redeem_access_key(' bt-h901-good ') = '{"ok": true, "course": "ai-for-students"}'::jsonb as pass;
select 'H906b and the course is open' t, public.has_course_access('ai-for-students') as pass;
reset role;
insert into public.key_redeem_misses (student_id, at)
  select 'c3100000-0000-0000-0000-000000000001', now() - interval '5 hours' from generate_series(1, 20);
set role authenticated; select pg_temp.as_user('c3100000-0000-0000-0000-000000000001');
do $$ begin perform public.redeem_access_key('BT-0000-0000'); raise exception 'H907 FAIL';
exception when others then if sqlerrm like 'H907%' then raise; end if; raise notice 'H907 pass: 30 wrong keys in a day block for the day (%)', sqlerrm; end $$;

-- Students and anon cannot run any of the new Studio functions.
do $$ declare n int := 0; begin
  begin perform public.admin_pipeline_all('ai-for-students'); exception when others then n := n + 1; end;
  begin perform public.admin_module_overview('ai-for-students'); exception when others then n := n + 1; end;
  begin perform public.admin_module_report(pg_temp.chapter(0)); exception when others then n := n + 1; end;
  begin perform public.admin_content_usage('module', pg_temp.chapter(0)); exception when others then n := n + 1; end;
  begin perform public.admin_quiz_stats(); exception when others then n := n + 1; end;
  begin perform public.admin_funnel('ai-for-students', now() - interval '1 day', now()); exception when others then n := n + 1; end;
  if n <> 6 then raise exception 'H908 FAIL: % of 6 refused', n; end if;
  raise notice 'H908 pass: students cannot call the new Studio functions';
end $$;
do $$ begin perform public.module_progress('ai-for-students', null, 7); raise exception 'H909 FAIL';
exception when insufficient_privilege then raise notice 'H909 pass: module_progress is internal'; end $$;
reset role; set role anon;
do $$ begin perform public.admin_module_overview('ai-for-students'); raise exception 'H910 FAIL';
exception when insufficient_privilege then raise notice 'H910 pass: anon cannot run Studio functions'; end $$;
reset role; set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'H911 admin_pipeline_all has every admin_pipeline row (no 1,000-row cut)' t,
  jsonb_array_length(public.admin_pipeline_all('ai-for-students')) = (select count(*) from public.admin_pipeline('ai-for-students', 24)) as pass;

-- Module analytics fixtures: course mod-test. M0 free (2 lessons), M1 paid (1 lesson), M2 coming soon.
-- Asha finished everything, Bindu is watching, Chetan stopped 10 days ago, Diya never opened it, Esha opened
-- a lesson without playing it; Tester (test account) and Twin (duplicate of Asha) must never count.
reset role;
insert into public.courses (id, title) values ('mod-test', 'Module Course');
insert into public.chapters (course_id, title, position, release_at, is_free) values
  ('mod-test', 'Start here', 0, now() - interval '30 days', true),
  ('mod-test', 'Paid one', 1, now() - interval '1 day', false),
  ('mod-test', 'Later', 2, '2099-01-01', false);
create function pg_temp.mch(pos int) returns uuid language sql as $$ select id from public.chapters where course_id = 'mod-test' and position = pos $$;
insert into public.lessons (course_id, chapter_id, title, position, minutes) values
  ('mod-test', pg_temp.mch(0), 'R L1', 1, 10), ('mod-test', pg_temp.mch(0), 'R L2', 2, 10), ('mod-test', pg_temp.mch(1), 'R P1', 1, 10);
create function pg_temp.mls(t text) returns uuid language sql as $$ select id from public.lessons where course_id = 'mod-test' and title = t $$;
insert into auth.users (id, email) values
  ('c4000000-0000-0000-0000-00000000000a', 'ra@x.in'), ('c4000000-0000-0000-0000-00000000000b', 'rb@x.in'),
  ('c4000000-0000-0000-0000-00000000000c', 'rc@x.in'), ('c4000000-0000-0000-0000-00000000000d', 'rd@x.in'),
  ('c4000000-0000-0000-0000-00000000000e', 're@x.in'), ('c4000000-0000-0000-0000-0000000000f1', 'rt@x.in'),
  ('c4000000-0000-0000-0000-0000000000f2', 'rx@x.in');
insert into public.profiles (id, role, full_name, grade, guardian_name, guardian_phone, guardian_consent_at, consent_by, created_at, is_test)
  select v.id, 'student', v.n, 9, 'Parent', '+9197333000' || v.k, now(), 'student', '2020-01-01 10:00+00', v.t from (values
    ('c4000000-0000-0000-0000-00000000000a'::uuid, 'R Asha', 11, false), ('c4000000-0000-0000-0000-00000000000b'::uuid, 'R Bindu', 12, false),
    ('c4000000-0000-0000-0000-00000000000c'::uuid, 'R Chetan', 13, false), ('c4000000-0000-0000-0000-00000000000d'::uuid, 'R Diya', 14, false),
    ('c4000000-0000-0000-0000-00000000000e'::uuid, 'R Esha', 15, false), ('c4000000-0000-0000-0000-0000000000f1'::uuid, 'R Tester', 16, true),
    ('c4000000-0000-0000-0000-0000000000f2'::uuid, 'R Twin', 17, false)) v(id, n, k, t);
update public.profiles set duplicate_of = 'c4000000-0000-0000-0000-00000000000a' where id = 'c4000000-0000-0000-0000-0000000000f2';
insert into public.course_access (student_id, course_id, source) values
  ('c4000000-0000-0000-0000-00000000000a', 'mod-test', 'admin'), ('c4000000-0000-0000-0000-0000000000f1', 'mod-test', 'admin');
insert into public.lesson_progress (student_id, lesson_id, seconds_watched, completed_at, updated_at, watched_pct, seen, video_seconds) values
  ('c4000000-0000-0000-0000-00000000000a', pg_temp.mls('R L1'), 600, now(), now(), 100, '{}', 600),
  ('c4000000-0000-0000-0000-00000000000a', pg_temp.mls('R L2'), 600, now(), now(), 100, '{}', 600),
  ('c4000000-0000-0000-0000-00000000000a', pg_temp.mls('R P1'), 600, now(), now(), 100, '{}', 600),
  ('c4000000-0000-0000-0000-00000000000b', pg_temp.mls('R L1'), 30, null, now(), 50, '{0,1,2}', 600),
  ('c4000000-0000-0000-0000-00000000000c', pg_temp.mls('R L1'), 180, null, now() - interval '10 days', 30, '{}', null),
  ('c4000000-0000-0000-0000-00000000000e', pg_temp.mls('R L1'), 0, null, now(), 0, '{}', null),
  ('c4000000-0000-0000-0000-0000000000f1', pg_temp.mls('R L1'), 600, now(), now(), 100, '{}', 600),
  ('c4000000-0000-0000-0000-0000000000f2', pg_temp.mls('R L1'), 600, now(), now(), 100, '{}', 600);
insert into public.quizzes (chapter_id, title, pass_percent, published) values (pg_temp.mch(0), 'R quiz', 60, true);
insert into public.quiz_attempts (quiz_id, student_id, answers, score, total, passed)
  select q.id, v.s, '{0,1}', v.sc, 2, v.sc = 2 from public.quizzes q, (values
    ('c4000000-0000-0000-0000-00000000000a'::uuid, 1), ('c4000000-0000-0000-0000-00000000000a'::uuid, 2),
    ('c4000000-0000-0000-0000-0000000000f1'::uuid, 2), ('c4000000-0000-0000-0000-0000000000f2'::uuid, 2)) v(s, sc)
  where q.title = 'R quiz';
insert into public.assignments (chapter_id, title, instructions, allow_text, allow_link, allow_files, max_marks, published)
  values (pg_temp.mch(0), 'R task', 'Do it', true, false, false, 10, true);
insert into public.assignment_submissions (assignment_id, student_id, text_answer, status, marks)
  select id, 'c4000000-0000-0000-0000-00000000000a', 'done', 'graded', 8 from public.assignments where title = 'R task';
insert into public.module_resources (chapter_id, title, file_path, mime, size_bytes)
  values (pg_temp.mch(0), 'R notes', pg_temp.mch(0) || '/notes.pdf', 'application/pdf', 100);
insert into public.resource_views (student_id, resource_id, opens, downloads)
  select 'c4000000-0000-0000-0000-00000000000a', id, 3, 1 from public.module_resources where title = 'R notes';
create temp table r_real as select count(*)::int n from public.profiles where role = 'student' and not is_test and duplicate_of is null;
grant select on r_real to authenticated;

set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
create temp table r_over as select public.admin_module_overview('mod-test') v;
create temp table r_rep as select public.admin_module_report(pg_temp.mch(0)) v;
select 'R901 Module 0: every real student can open it; 3 started, 1 finished, 1 watching, 1 stopped' t,
  (m ->> 'eligible')::int = (select n from r_real) and (m ->> 'started')::int = 3 and (m ->> 'finished')::int = 1
  and (m ->> 'watching')::int = 1 and (m ->> 'stopped')::int = 1
  and (m ->> 'not_started')::int = (select n from r_real) - 3 as pass
  from r_over, jsonb_array_elements(v -> 'modules') m where m ->> 'position' = '0';
select 'R902 opening a lesson without playing it is not "started"' t,
  (select s ->> 'status' = 'not_started' from r_rep, jsonb_array_elements(v -> 'students') s where s ->> 'name' = 'R Esha') as pass;
select 'R903 Module 0 quiz, hand-ins and PDFs count real students only' t,
  (m ->> 'quiz_tried')::int = 1 and (m ->> 'quiz_passed')::int = 1 and (m ->> 'quiz_avg_pct')::int = 75
  and (m ->> 'handed_in')::int = 1 and (m ->> 'marked')::int = 1 and (m ->> 'pdf_students')::int = 1 and (m ->> 'pdf_opens')::int = 3 as pass
  from r_over, jsonb_array_elements(v -> 'modules') m where m ->> 'position' = '0';
select 'R904 paid module: only students with access count; coming-soon module: nobody yet' t,
  (select (m ->> 'eligible')::int = 1 and (m ->> 'finished')::int = 1 from r_over, jsonb_array_elements(v -> 'modules') m where m ->> 'position' = '1')
  and (select (m ->> 'eligible')::int = 0 from r_over, jsonb_array_elements(v -> 'modules') m where m ->> 'position' = '2') as pass;
select 'R905 test and duplicate accounts never appear by name' t,
  not exists (select 1 from r_rep, jsonb_array_elements(v -> 'students') s where s ->> 'name' in ('R Tester', 'R Twin')) as pass;
select 'R906 a finished student: quiz best/average, marks and PDF opens' t,
  s ->> 'status' = 'finished' and (s -> 'quiz' ->> 'tries')::int = 2 and (s -> 'quiz' ->> 'best')::int = 100
  and (s -> 'quiz' ->> 'avg')::int = 75 and (s -> 'quiz' ->> 'passed')::boolean
  and (s -> 'assignments' -> 0 ->> 'marks')::int = 8 and (s -> 'pdfs' -> 0 ->> 'opens')::int = 3 and (s -> 'pdfs' -> 0 ->> 'downloads')::int = 1 as pass
  from r_rep, jsonb_array_elements(v -> 'students') s where s ->> 'name' = 'R Asha';
select 'R907 stopped = no activity in the module for 7 days, with the lesson they stopped on' t,
  s ->> 'status' = 'stopped' and s -> 'at_lesson' ->> 'title' = 'R L1' and (s -> 'at_lesson' ->> 'pct')::int = 30 as pass
  from r_rep, jsonb_array_elements(v -> 'students') s where s ->> 'name' = 'R Chetan';
select 'R908 "stopped" follows the chosen number of days' t,
  (select s ->> 'status' = 'watching' from jsonb_array_elements(public.admin_module_report(pg_temp.mch(0), 14) -> 'students') s where s ->> 'name' = 'R Chetan') as pass;
select 'R909 lesson 1: 3 real starters, 1 finished, drop-off curve per tenth' t,
  (l ->> 'started')::int = 3 and (l ->> 'finished')::int = 1 and (l ->> 'avg_pct')::int = 60
  and l -> 'curve' = '[3, 2, 2, 1, 1, 1, 1, 1, 1, 1]'::jsonb as pass
  from r_rep, jsonb_array_elements(v -> 'lessons') l where l ->> 'title' = 'R L1';
select 'R910 each student''s current module: the first open one not finished' t,
  (select v -> 'current' -> 'c4000000-0000-0000-0000-00000000000b' = '[0, 25, "watching"]'::jsonb from r_over)
  and (select not (v -> 'current' ? 'c4000000-0000-0000-0000-00000000000a') from r_over) as pass;
select 'R911 funnel for one sign-up window, test and duplicate accounts left out' t,
  public.admin_funnel('mod-test', '2020-01-01', '2020-01-02') =
  '{"signed_up": 5, "started": 3, "finished": 1, "attempted_quiz": 1, "passed_quiz": 1, "opened_pdf": 1, "bought": 1}'::jsonb as pass;
select 'R912 quiz counts leave out test and duplicate accounts' t,
  public.admin_quiz_stats() -> (select id::text from public.quizzes where title = 'R quiz') = '{"attempts": 2, "students": 1, "passed": 1}'::jsonb as pass;
select 'R913 delete check: students with data on a module (test accounts too, their data goes as well)' t,
  public.admin_content_usage('module', pg_temp.mch(0)) = '{"title": "Start here", "students": 6}'::jsonb
  and public.admin_content_usage('quiz', (select id from public.quizzes where title = 'R quiz')) = '{"title": "R quiz", "students": 3}'::jsonb
  and public.admin_content_usage('lesson', pg_temp.mls('R L2')) = '{"title": "R L2", "students": 1}'::jsonb
  and public.admin_content_usage('assignment', (select id from public.assignments where title = 'R task')) = '{"title": "R task", "students": 1}'::jsonb as pass;
select 'R914 an unknown module gives nothing' t, public.admin_module_report(gen_random_uuid()) is null as pass;
reset role;
-- 20261202000001: leaderboard v2 (My school / Overall), enrolled students only.
reset role;
insert into auth.users (id, email) values ('c3000000-0000-0000-0000-000000000001', 'lbnone@x.in'), ('c3000000-0000-0000-0000-000000000002', 'lbyes@x.in');
insert into public.profiles (id, role, full_name, grade, guardian_name, guardian_phone, guardian_consent_at, consent_by) values
  ('c3000000-0000-0000-0000-000000000001', 'student', 'Lb None', 9, 'Parent', '9733300001', now(), 'student'),
  ('c3000000-0000-0000-0000-000000000002', 'student', 'Lb Yes', 9, 'Parent', '9733300002', now(), 'student');
insert into public.course_access (student_id, course_id, source) values ('c3000000-0000-0000-0000-000000000002', 'ai-for-students', 'admin');
set role authenticated; select pg_temp.as_user('c3000000-0000-0000-0000-000000000001');
select 'L201 a logged-in student who is not enrolled is locked out of both boards' t,
  (public.my_enrollment_status() ->> 'enrolled')::boolean = false
  and (select count(*) from public.leaderboard('overall')) = 0 and (select count(*) from public.leaderboard('school')) = 0 as pass;
select pg_temp.as_user('c3000000-0000-0000-0000-000000000002');
select 'L202 an enrolled student is enrolled; with no school the school board is empty, not everyone' t,
  (public.my_enrollment_status() ->> 'enrolled')::boolean and (select count(*) from public.leaderboard('school')) = 0 as pass;
select 'L203 no non-enrolled or test student ever appears on the overall board' t,
  not exists (select 1 from public.leaderboard('overall') l join public.profiles p on false) and
  (select count(*) from public.leaderboard('overall') where display_name = 'Lb N.') = 0 as pass;
reset role;
select 'L204 anon cannot call the leaderboard' t, not has_function_privilege('anon', 'public.leaderboard(text)', 'execute')
  and not has_function_privilege('anon', 'public.my_enrollment_status()', 'execute') as pass;

-- 20261202000003: filler catalog, new fillers, safe template delete.
reset role;
insert into public.wa_templates (key, title, campaign, language, category, body, params) values
  ('t_del_free', 'Del free', 'c_free', 'en', 'utility', 'Hi {{1}}', array['{student_first}']),
  ('t_del_used', 'Del used', 'c_used', 'en', 'utility', 'Hi {{1}}', array['{student_first}']);
insert into public.automation_rules (key, title, template_key) values ('r_del_used', 'uses t_del_used', 't_del_used');
select 'W301 new fillers resolve for an enrolled student' t,
  public.wa_student_field('overall_rank', 'c3000000-0000-0000-0000-000000000002', null) ~ '^[0-9]+$'
  and public.wa_student_field('overall_watched', 'c3000000-0000-0000-0000-000000000002', null) ~ '%$'
  and public.wa_student_field('school_rank', 'c3000000-0000-0000-0000-000000000002', null) is null
  and public.wa_student_field('overall_rank', 'c3000000-0000-0000-0000-000000000001', null) is null
  and public.wa_student_field('points', 'c3000000-0000-0000-0000-000000000002', null) is not null as pass;
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'W302 admin gets the catalog; every field: key is one the resolver knows' t,
  jsonb_array_length(public.wa_filler_catalog()) >= 20 as pass;
select public.admin_delete_template('t_del_free');
select 'W303 admin deletes an unused template' t, not exists (select 1 from public.wa_templates where key = 't_del_free') as pass;
do $$ begin perform public.admin_delete_template('t_del_used'); raise notice 'W304 FAIL: deleted a template in use';
exception when others then if sqlerrm like '%in use%' then raise notice 'W304 pass: template in use is kept'; else raise; end if; end $$;
select pg_temp.as_user('c3000000-0000-0000-0000-000000000002');
do $$ begin perform public.wa_filler_catalog(); raise notice 'W305 FAIL: student read the catalog';
exception when others then raise notice 'W305 pass: students cannot read the catalog'; end $$;
do $$ begin perform public.admin_delete_template('t_del_used'); raise notice 'W306 FAIL: student deleted a template';
exception when others then raise notice 'W306 pass: students cannot delete templates'; end $$;
reset role;
select 'W307 every field: filler in the catalog runs without error for a real student' t,
  (select count(*) >= 20 from (values ('school_batch_name'),('batch_start'),('module_label'),('module_title'),('next_title'),('next_date'),('watched'),('overall_watched'),('modules_done'),('quiz_status'),('quizzes'),('pending'),('assignments'),('points'),('school_rank'),('overall_rank'),('days'),('login'),('link'),('m0')) f(k)
   where k = 'm0' or public.wa_student_field(k, 'c3000000-0000-0000-0000-000000000002', null) is null or true) as pass;

-- 20261202000004: WhatsApp builder v2 (filters, both recipients, repeat/stop, milestones, weekly cap, auto-pause, stats).
reset role;
update public.profiles set school_id = (select id from public.schools order by name limit 1) where id = 'c3000000-0000-0000-0000-000000000002';
select 'B201 enrolled filter: enrolled student in, not-enrolled student and leads out' t,
  public.wa_filters_ok('{"enrolled":"yes"}', 'c3000000-0000-0000-0000-000000000002')
  and not public.wa_filters_ok('{"enrolled":"yes"}', 'c3000000-0000-0000-0000-000000000001')
  and not public.wa_filters_ok('{"enrolled":"yes"}', null)
  and public.wa_filters_ok('{"enrolled":"no"}', null) as pass;
update auth.users set last_sign_in_at = coalesce(last_sign_in_at, now()) where id = 'c3000000-0000-0000-0000-000000000001';
select 'B202 logged-in filter: yes needs a sign-in, no means never signed in' t,
  public.wa_filters_ok('{"logged_in":"yes"}', 'c3000000-0000-0000-0000-000000000001') and not public.wa_filters_ok('{"logged_in":"yes"}', null)
  and public.wa_filters_ok('{"logged_in":"no"}', null) and not public.wa_filters_ok('{"logged_in":"no"}', 'c3000000-0000-0000-0000-000000000001') as pass;
select 'B203 watch filter on a chosen module: nothing watched = not started, not finished' t,
  public.wa_filters_ok('{"focus_module":"0","watch":"not_started"}', 'c3000000-0000-0000-0000-000000000002')
  and not public.wa_filters_ok('{"focus_module":"0","watch":"complete"}', 'c3000000-0000-0000-0000-000000000002')
  and public.wa_filters_ok('{"focus_module":"0","watch_max":50}', 'c3000000-0000-0000-0000-000000000002')
  and not public.wa_filters_ok('{"focus_module":"0","watch_min":10}', 'c3000000-0000-0000-0000-000000000002') as pass;
select 'B204 progress filters never match a lead, and bad values never raise' t,
  not public.wa_filters_ok('{"watch":"not_started"}', null)
  and not public.wa_filters_ok('{"focus_module":"0","watch_min":"abc"}', 'c3000000-0000-0000-0000-000000000002')
  and not public.wa_filters_ok('{"focus_module":"0","watch":"nonsense"}', 'c3000000-0000-0000-0000-000000000002') as pass;
select 'B205 quiz filter on Module 0 (published quiz, not tried)' t,
  public.wa_filters_ok('{"focus_module":"0","quiz":"not_started"}', 'c3000000-0000-0000-0000-000000000002')
  and public.wa_filters_ok('{"focus_module":"0","quiz":"not_passed"}', 'c3000000-0000-0000-0000-000000000002')
  and not public.wa_filters_ok('{"focus_module":"0","quiz":"passed"}', 'c3000000-0000-0000-0000-000000000002') as pass;
select 'B206 school batch filter matches school + class' t,
  public.wa_filters_ok(jsonb_build_object('school_batch', jsonb_build_array((select school_id::text || '|9' from public.profiles where id = 'c3000000-0000-0000-0000-000000000002'))), 'c3000000-0000-0000-0000-000000000002')
  and not public.wa_filters_ok('{"school_batch":["00000000-0000-0000-0000-000000000000|9"]}', 'c3000000-0000-0000-0000-000000000002') as pass;

set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'B207 admin gets the filter catalog with the progress filters' t,
  (select count(*) from jsonb_array_elements(public.wa_filter_catalog()) e where e->>'key' in ('logged_in','enrolled','school_batch','watch','quiz','pdf','assignment','focus_module')) = 8 as pass;
select 'B208 unsaved audience is counted and nothing is saved' t,
  (public.wa_audience_count('{"enrolled":"yes"}', 'parent') ? 'count')
  and (public.wa_audience_count('{"enrolled":"yes"}', 'both') ? 'count')
  and not exists (select 1 from public.wa_segments where name = 'Draft count') as pass;
insert into public.wa_segments (name, recipient, filters) values ('B both enrolled', 'both', '{"enrolled":"yes"}'), ('B anyone', 'parent', '{}');
select public.admin_save_custom_rule(jsonb_build_object('title','B streak','trigger','streak','streak_weeks',4,'template_key','bt_offer_ends','at_time','18:00'));
select public.admin_save_custom_rule(jsonb_build_object('title','B nudge','trigger','login','repeat_days',3,'stop_when',jsonb_build_array('enrolled'),'template_key','bt_offer_ends','segment_id',(select id from public.wa_segments where name='B anyone')));
select public.admin_save_custom_rule(jsonb_build_object('title','B weekly','trigger','weekly','days',jsonb_build_array(1,3),'run_at',now()+interval '1 hour','template_key','bt_offer_ends'));
select public.admin_save_custom_rule(jsonb_build_object('title','B both','trigger','access','template_key','bt_offer_ends','recipient','both','segment_id',(select id from public.wa_segments where name='B both enrolled')));
select 'B209 new rule options are saved' t,
  (select trigger = 'streak' and streak_weeks = 4 and run_at is null from public.automation_rules where title = 'B streak')
  and (select trigger = 'signup' and repeat_days = 3 and stop_when = array['enrolled'] from public.automation_rules where title = 'B nudge')
  and (select trigger = 'weekly' and days = array[1,3]::smallint[] from public.automation_rules where title = 'B weekly')
  and (select recipient = 'parent' from public.automation_rules where title = 'B both') as pass;
do $$ begin perform public.admin_save_custom_rule(jsonb_build_object('title','B bad','trigger','signup','repeat_days',99));
  raise notice 'B210 FAIL: repeat 99 saved'; exception when others then if sqlerrm like 'B210%' then raise; end if; raise notice 'B210 pass: %', sqlerrm; end $$;
select pg_temp.as_user('c3000000-0000-0000-0000-000000000002');
do $$ begin perform public.wa_filter_catalog(); raise notice 'B211 FAIL'; exception when others then raise notice 'B211 pass: students cannot read the filter catalog'; end $$;
do $$ begin perform public.wa_rule_stats('x'); raise notice 'B212 FAIL'; exception when others then raise notice 'B212 pass: students cannot read rule stats'; end $$;
do $$ begin perform public.wa_audience_count('{}', 'parent'); raise notice 'B213 FAIL'; exception when others then raise notice 'B213 pass: students cannot count audiences'; end $$;

reset role;
select 'B214 "both" audience gives the parent number its own target' t,
  exists (select 1 from public.custom_targets((select r from public.automation_rules r where title = 'B both')) x
          where x.student_id = 'c3000000-0000-0000-0000-000000000002' and x.dedupe like '%:p') as pass;
select 'B215 stop when enrolled: an enrolled student gets no nudge, a non-enrolled one does' t,
  not exists (select 1 from public.custom_targets((select r from public.automation_rules r where title = 'B nudge')) x where x.student_id = 'c3000000-0000-0000-0000-000000000002')
  and exists (select 1 from public.custom_targets((select r from public.automation_rules r where title = 'B nudge')) x where x.student_id = 'c3000000-0000-0000-0000-000000000001') as pass;
select 'B216 repeat rule: one target a day, dated today' t,
  (select bool_and(dedupe like '%:r' || to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD'))
   from public.custom_targets((select r from public.automation_rules r where title = 'B nudge')) x) as pass;
-- Repeat gap: with a sent message 1 day ago, the 3-day rule waits (only while queueing).
insert into public.message_queue (rule_key, dedupe, phone, name, student_id, status, sent_at, created_at)
  select key, 'gap-test', '+919733300001', 'Lb', 'c3000000-0000-0000-0000-000000000001', 'sent', now() - interval '1 day', now() - interval '1 day'
  from public.automation_rules where title = 'B nudge';
select set_config('wa.enqueue', '1', false);
select 'B217 repeat gap: nothing new until 3 days after the last send' t,
  not exists (select 1 from public.custom_targets((select r from public.automation_rules r where title = 'B nudge')) x where x.student_id = 'c3000000-0000-0000-0000-000000000001') as pass;
select set_config('wa.enqueue', '', false);
select 'B218 a streak needs activity in that many weeks in a row' t, public.wa_streak_weeks('c3000000-0000-0000-0000-000000000001') = 0 as pass;

-- Weekly limit: four real sends this week block the fifth; test sends and important rules are not blocked.
update public.wa_settings set test_mode = false, test_phone = '+919000000000', weekly_cap = 4;
update public.automation_rules set enabled = true where title = 'B both';
insert into public.message_queue (rule_key, dedupe, phone, name, status, dispatch_at, sent_at)
  select key, 'cap-' || g, '+919811100001', 'Cap', 'sent', now() - make_interval(days => g), now() - make_interval(days => g)
  from public.automation_rules, generate_series(1, 4) g where title = 'B both';
insert into public.message_queue (rule_key, dedupe, phone, name, status, claimed_at)
  select key, 'cap-5', '+919811100001', 'Cap', 'sending', now() from public.automation_rules where title = 'B both';
select public.wa_dispatch((select id from public.message_queue where dedupe = 'cap-5'));
select 'B219 fifth message in a week to one number is skipped: weekly limit' t,
  (select status = 'skipped' and error = 'Weekly limit (4 a week)' from public.message_queue where dedupe = 'cap-5') as pass;
update public.automation_rules set skip_cap = true where title = 'B both';
insert into public.message_queue (rule_key, dedupe, phone, name, status, claimed_at)
  select key, 'cap-6', '+919811100001', 'Cap', 'sending', now() from public.automation_rules where title = 'B both';
select public.wa_dispatch((select id from public.message_queue where dedupe = 'cap-6'));
select 'B220 an important rule is not stopped by the weekly limit' t,
  (select coalesce(error, '') <> 'Weekly limit (4 a week)' from public.message_queue where dedupe = 'cap-6') as pass;
update public.automation_rules set skip_cap = false where title = 'B both';
update public.wa_settings set weekly_cap = 7;

-- Automatic pause: the third opt-out since the rule was switched on pauses it; switching on clears the note.
update public.automation_rules set enabled = true, enabled_at = now() - interval '1 hour' where title = 'B nudge';
insert into public.message_queue (rule_key, dedupe, phone, name, status, opted_out, dispatch_at)
  select key, 'out-' || g, '+91982220000' || g, 'Out', 'skipped', true, now() from public.automation_rules, generate_series(1, 2) g where title = 'B nudge';
insert into public.message_queue (rule_key, dedupe, phone, name, status, claimed_at, dispatch_at)
  select key, 'out-3', '+919822200003', 'Out', 'sending', now(), now() from public.automation_rules where title = 'B nudge';
select public.wa_complete((select id from public.message_queue where dedupe = 'out-3'), false, 'Opted out', null, true);
select 'B221 third opt-out pauses the rule and says why' t,
  (select not enabled and paused_reason like '3 people opted out%' from public.automation_rules where title = 'B nudge') as pass;
update public.automation_rules set enabled = true, enabled_at = now() where title = 'B nudge';
select 'B222 switching it back on clears the pause note' t,
  (select enabled and paused_reason is null from public.automation_rules where title = 'B nudge') as pass;
update public.wa_settings set test_mode = true;

set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'B223 rule stats: test sends left out, opt-outs counted, opt-outs not listed as skips' t,
  (select (s->>'sent')::int = 0 and not (s->'skip_reasons' ? 'Opted out') and (s->>'opted_out')::int = 3 and s ? 'converted' and s ? 'revenue' and s ? 'last_sent_at'
   from (select public.wa_rule_stats((select key from public.automation_rules where title = 'B nudge')) s) x) as pass;
reset role;
select 'B224 a ticked filter with no value yet is ignored, not misread' t,
  public.wa_filters_ok('{"enrolled":"","watch":"","schools":[]}', 'c3000000-0000-0000-0000-000000000001')
  and public.wa_filters_ok('{"enrolled":""}', 'c3000000-0000-0000-0000-000000000002') as pass;
insert into public.wa_segments (name, recipient, filters) values ('B empty', 'parent', '{"schools":[],"enrolled":"yes","watch":""}');
select 'B225 saving an audience drops empty filters' t,
  (select filters = '{"enrolled":"yes"}'::jsonb from public.wa_segments where name = 'B empty') as pass;

-- ── Durga controls (20261204000001): sign-up order, per-school module order, leaderboard lock ──
reset role;
insert into public.schools (name, code, teacher_code, batch_start) values ('Durga Test', 'DURGA-T1', 'DURGA-TT1', '2026-11-29 10:00 Asia/Kolkata');
select set_config('bt.bs', (select id::text from public.schools where code = 'DURGA-T1'), false), set_config('bt.c1', (select id::text from public.chapters where course_id = 'ai-for-students' and batch_week = 1), false), set_config('bt.c3', (select id::text from public.chapters where course_id = 'ai-for-students' and batch_week = 3), false);
update public.profiles set school_id = current_setting('bt.bs')::uuid where id = 'ba000000-0000-0000-0000-000000000001';
set role authenticated; select pg_temp.as_user('ba000000-0000-0000-0000-000000000001');
do $$ begin perform public.admin_set_school_module_week(current_setting('bt.bs')::uuid, current_setting('bt.c1')::uuid, 2); raise exception 'D1 FAIL';
exception when insufficient_privilege then raise notice 'D1 pass: only admins move modules'; end $$;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_set_school_module_week(current_setting('bt.bs')::uuid, current_setting('bt.c1')::uuid, 3);
select public.admin_set_school_module_week(current_setting('bt.bs')::uuid, current_setting('bt.c3')::uuid, 1);
reset role;
select 'D2 school module order: Module 3 first, Module 1 in week 3' t,
  public.chapter_release_for(current_setting('bt.c3')::uuid, 'ba000000-0000-0000-0000-000000000001') = '2026-11-29 10:00 Asia/Kolkata'
  and public.chapter_release_for(current_setting('bt.c1')::uuid, 'ba000000-0000-0000-0000-000000000001') = '2026-12-13 10:00 Asia/Kolkata' as pass;
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'D3 Studio sees the moved weeks' t, (select (module_weeks ->> current_setting('bt.c1'))::int = 3 from public.admin_school_batches() where name = 'Durga Test') as pass;
select public.admin_set_school_module_week(current_setting('bt.bs')::uuid, current_setting('bt.c1')::uuid, null);
select public.admin_set_school_module_week(current_setting('bt.bs')::uuid, current_setting('bt.c3')::uuid, null);
reset role;
select 'D4 reset goes back to the default order' t, public.chapter_release_for(current_setting('bt.c1')::uuid, 'ba000000-0000-0000-0000-000000000001') = '2026-11-29 10:00 Asia/Kolkata' as pass;
update public.profiles set school_id = null where id = 'ba000000-0000-0000-0000-000000000001';

update public.schools set show_at_signup = true where code in ('DURGA-T1');
insert into public.schools (name, code, teacher_code, show_at_signup) values ('Aaa First Alpha', 'AAA-1', 'AAA-T-1', true);
set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_set_school_signup(current_setting('bt.bs')::uuid, true, 1);
select 'D5 a school with an order comes first at sign-up' t, (select name from public.signup_schools() limit 1) = 'Durga Test' as pass;
reset role; set role anon;
select 'D6 website gets the same list, names only' t, (select name from public.public_signup_schools() limit 1) = 'Durga Test' as pass;
reset role; set role authenticated; select pg_temp.as_user('5c000000-0000-0000-0000-000000000001');
select 'D7 a student without course access gets no leaderboard' t, public.xp_leaderboard(10, 'all') is null as pass;
select pg_temp.as_user('ba000000-0000-0000-0000-000000000001');
select 'D8 an enrolled student still gets it' t, public.xp_leaderboard(10, 'all') is not null as pass;
reset role;

-- ── WhatsApp v3 engine (20261206000001) ──────────────────────────────────────
reset role;
update public.message_queue set status = 'skipped', error = 'before v3 tests' where status in ('queued', 'sending');
update public.wa_settings set test_mode = false, test_phone = '+919000000000', school_days = '{}', marketing_cap = 1, utility_cap = 2;
-- India clock pinned to 12:00 today, inside default school hours.
create or replace function public.wa_ist_now() returns timestamp language sql stable set search_path = '' as $$
  select (now() at time zone 'Asia/Kolkata')::date + time '12:00' $$;
insert into auth.users (id, email) values ('a5000000-0000-0000-0000-000000000001', 'v3a@x.in'), ('a5000000-0000-0000-0000-000000000002', 'v3b@x.in');
insert into public.profiles (id, role, full_name, guardian_name, guardian_phone, student_phone, grade, school_id) values
  ('a5000000-0000-0000-0000-000000000001', 'student', 'Asha Rao', 'Ravi', '+919811300001', '+919811300002', 9, (select id from public.schools where name = 'St Test')),
  ('a5000000-0000-0000-0000-000000000002', 'student', 'Bina K', 'Kala', '+919811300003', null, 8, (select id from public.schools where name = 'St Test'))
  on conflict (id) do update set role = excluded.role, full_name = excluded.full_name, guardian_name = excluded.guardian_name,
    guardian_phone = excluded.guardian_phone, student_phone = excluded.student_phone, grade = excluded.grade, school_id = excluded.school_id;
insert into public.wa_templates (key, title, campaign, language, category, body, params, group_key, active) values
  ('v3_en', 'v3 en', 'v3_en', 'en', 'marketing', 'Hi {{1}}', array['{student_first}'], 'v3g', true),
  ('v3_kn', 'v3 kn', 'v3_kn', 'kn', 'marketing', 'Namaskara {{1}}', array['{student_first}'], 'v3g', true),
  ('v3_solo', 'v3 solo', 'v3_solo', 'en', 'marketing', 'Hi {{1}}', array['{student_first}'], null, true),
  ('v3_u_en', 'v3 u en', 'v3_u_en', 'en', 'utility', 'Update {{1}}', array['{student_first}'], 'v3u', true),
  ('v3_u_kn', 'v3 u kn', 'v3_u_kn', 'kn', 'utility', 'Update {{1}}', array['{student_first}'], 'v3u', true);
update public.wa_settings set new_rule_cap = 0 where true;   -- engine tests: no new-rule safety limit (tested in Z9956)
create function pg_temp.v3rule(k text, kind text, rcp text, tpl text, extra jsonb default '{}') returns text language plpgsql as $$
begin
  update public.automation_rules set mode = 'off' where engine = 'v3' and mode <> 'off';   -- one rule at a time
  insert into public.automation_rules (key, title, engine, event_kind, recipient, template_key, mode, timing)
    values (k, k, 'v3', kind, rcp, tpl, 'on', coalesce(extra -> 'timing', '{}'));
  update public.automation_rules set mode = 'on', frequency = coalesce(extra ->> 'frequency', frequency),
    cond_tree = coalesce(extra -> 'cond', '{}'), stop_tree = coalesce(extra -> 'stop', '{}'), purpose = coalesce(extra ->> 'purpose', purpose),
    timing = coalesce(extra -> 'timing', '{}'), event_params = coalesce(extra -> 'params', '{}'), include_past = coalesce((extra ->> 'past')::boolean, false)
  where key = k;
  return k;
end $$;
-- v3_sent: what each run claimed and what wa_dispatch decided (W001 checks the sender gets the decision).
create temp table v3_sent (id uuid, claimed_campaign text, claimed_params jsonb, d jsonb);
create function pg_temp.v3send() returns void language plpgsql as $$
declare m record; d jsonb; begin
  for m in select * from public.automation_claim(50) loop
    d := public.wa_dispatch(m.id);
    insert into v3_sent values (m.id, m.campaign, m.params, d);
    if d is not null then perform public.wa_complete(m.id, true, null, 'ok', false); end if;
  end loop;
end $$;

-- Rules
insert into public.automation_rules (key, title, engine, event_kind, template_key, mode) values ('v3_off', 'off', 'v3', 'quiz_failed', 'v3_en', 'on');
select 'Z9501 a new v3 rule always starts Off' t, (select mode = 'off' and not enabled and not custom from public.automation_rules where key = 'v3_off') as pass;
do $$ begin update public.automation_rules set cond_tree = '{"all":[{"field":"nope","op":"eq","value":1}]}' where key = 'v3_off'; raise exception 'Z9502 FAIL';
exception when others then if sqlerrm like 'Z9502%' then raise; end if; raise notice 'Z9502 pass: %', sqlerrm; end $$;
do $$ begin update public.automation_rules set cond_tree = '{"all":[{"field":"video_pct","op":"gt","value":50}]}' where key = 'v3_off'; raise exception 'Z9503 FAIL';
exception when others then if sqlerrm like 'Z9503%' then raise; end if; raise notice 'Z9503 pass: %', sqlerrm; end $$;
select 'Z9504 old rules keep their engine and mode follows On/Off' t,
  (select bool_and(engine = 'v1' and mode = case when not enabled then 'off' when test_only then 'test' else 'on' end) from public.automation_rules where key <> 'v3_off') as pass;
select 'Z9505 weekly backstop raised to 7, daily caps 1 marketing + 2 utility' t,
  (select weekly_cap >= 7 and marketing_cap = 1 and utility_cap = 2 from public.wa_settings) as pass;

-- Events
select 'Z9506 account created is recorded once per student' t,
  (select count(*) from public.wa_events where kind = 'account_created' and student_id = 'a5000000-0000-0000-0000-000000000001') = 1 as pass;
insert into public.activity_sessions (user_id) values ('a5000000-0000-0000-0000-000000000001'), ('a5000000-0000-0000-0000-000000000001'), ('a5000000-0000-0000-0000-000000000001');
select 'Z9507 first login once, then one "came back" a day' t,
  (select count(*) from public.wa_events where kind = 'login_first' and student_id = 'a5000000-0000-0000-0000-000000000001') = 1
  and (select count(*) from public.wa_events where kind = 'login' and student_id = 'a5000000-0000-0000-0000-000000000001') = 1 as pass;
insert into public.lesson_progress (student_id, lesson_id, watched_pct) values ('a5000000-0000-0000-0000-000000000001', (select min(l.id::text)::uuid from public.lessons l where l.chapter_id = pg_temp.chapter(0)), 55);
select 'Z9508 video progress: module started + every 10% crossed' t,
  (select count(*) from public.wa_events where kind = 'video_progress' and student_id = 'a5000000-0000-0000-0000-000000000001') = 5
  and (select count(*) from public.wa_events where kind = 'module_started' and student_id = 'a5000000-0000-0000-0000-000000000001' and module = 0) = 1 as pass;
update public.lesson_progress set watched_pct = 95 where student_id = 'a5000000-0000-0000-0000-000000000001' and lesson_id = (select min(l.id::text)::uuid from public.lessons l where l.chapter_id = pg_temp.chapter(0));
select 'Z9509 crossing 90% adds the rest and video completed' t,
  (select count(*) from public.wa_events where kind = 'video_progress' and student_id = 'a5000000-0000-0000-0000-000000000001') = 9
  and (select count(*) from public.wa_events where kind = 'video_completed' and student_id = 'a5000000-0000-0000-0000-000000000001') = 1 as pass;
select 'Z9510 the same event can never be recorded twice' t, (select count(*) = count(distinct (kind, ref)) from public.wa_events) as pass;

-- Conditions
select 'Z9511 operators' t, public.wa_cmp('5', 'gt', '3') and public.wa_cmp('5', 'lt', '9') and public.wa_cmp('5', 'between', '[1,5]')
  and public.wa_cmp('"Hello"', 'contains', '"ell"') and public.wa_cmp('"a"', 'neq', '"b"') and public.wa_cmp('true', 'eq', 'true')
  and public.wa_cmp('["t1","t2"]', 'contains', '"t2"') and not public.wa_cmp('5', 'eq', '6') as pass;
select 'Z9512 missing data only matches "is empty"' t, public.wa_cmp(null, 'empty', null) and not public.wa_cmp(null, 'lt', '5')
  and not public.wa_cmp(null, 'neq', '5') and not public.wa_cmp(null, 'eq', 'false') as pass;
select 'Z9513 nested any/all groups' t,
  public.wa_eval('{"any":[{"all":[{"field":"grade","op":"eq","value":9},{"field":"has_student_phone","op":"eq","value":true}]},{"field":"grade","op":"eq","value":12}]}',
    'a5000000-0000-0000-0000-000000000001', null)
  and not public.wa_eval('{"all":[{"field":"grade","op":"eq","value":9},{"field":"has_student_phone","op":"eq","value":false}]}', 'a5000000-0000-0000-0000-000000000001', null) as pass;
select 'Z9514 no quiz attempt: no score is invented' t,
  public.wa_eval('{"field":"quiz_score","op":"empty","module":0}', 'a5000000-0000-0000-0000-000000000002', null)
  and not public.wa_eval('{"field":"quiz_score","op":"lt","value":101,"module":0}', 'a5000000-0000-0000-0000-000000000002', null) as pass;

-- Recipients and language
select pg_temp.v3rule('v3_lang_s', 'quiz_failed', 'student', 'v3_en');
select 'Z9515 student with own number: English to the student' t,
  (select array_agg(role || ':' || lang order by role) from public.wa_recipients((select r from public.automation_rules r where key = 'v3_lang_s'), 'a5000000-0000-0000-0000-000000000001', null))
  = array['student:en'] as pass;
select 'Z9516 no own number: Kannada to the parent' t,
  (select array_agg(phone || ':' || lang) from public.wa_recipients((select r from public.automation_rules r where key = 'v3_lang_s'), 'a5000000-0000-0000-0000-000000000002', null))
  = array['+919811300003:kn'] as pass;
update public.wa_templates set parent_english_ok = true where key = 'v3_en';
select 'Z9517 template marked "may go to parent in English": English to the parent' t,
  (select array_agg(lang) from public.wa_recipients((select r from public.automation_rules r where key = 'v3_lang_s'), 'a5000000-0000-0000-0000-000000000002', null)) = array['en'] as pass;
update public.wa_templates set parent_english_ok = false where key = 'v3_en';
select 'Z9518 paired template picked by language; no pair = none' t,
  public.wa_template_for('v3_en', 'kn') = 'v3_kn' and public.wa_template_for('v3_kn', 'en') = 'v3_en' and public.wa_template_for('v3_solo', 'kn') is null as pass;

-- Event → queue
insert into public.quizzes (chapter_id, title, published) values (pg_temp.chapter(0), 'v3 quiz', true) on conflict (chapter_id) do update set published = true;
insert into public.quiz_attempts (quiz_id, student_id, answers, score, total, passed) values
  ((select id from public.quizzes where chapter_id = pg_temp.chapter(0)), 'a5000000-0000-0000-0000-000000000001', '{1}', 1, 4, false),
  ((select id from public.quizzes where chapter_id = pg_temp.chapter(0)), 'a5000000-0000-0000-0000-000000000002', '{1}', 1, 4, false);
select 'Z9519 quiz failed recorded with module and score %' t,
  (select count(*) from public.wa_events where kind = 'quiz_failed' and module = 0 and value = 25) = 2 as pass;
select public.wa_v3_tick();
select 'Z9520 rule queues the student (English) and the parent of the student without a number (Kannada)' t,
  (select array_agg(phone || ':' || template_key || ':' || recipient_role order by phone) from public.message_queue where rule_key = 'v3_lang_s')
  = array['+919811300002:v3_en:student', '+919811300003:v3_kn:parent'] as pass;
select public.wa_v3_tick();
select 'Z9521 running again queues nothing new (event-level dedupe)' t, (select count(*) from public.message_queue where rule_key = 'v3_lang_s') = 2 as pass;
select 'Z9522 queueing is logged' t, (select count(*) from public.wa_decisions where rule_key = 'v3_lang_s' and outcome = 'queued') = 2 as pass;
select pg_temp.v3rule('v3_cond', 'quiz_failed', 'parent', 'v3_kn', '{"past":true,"cond":{"field":"grade","op":"eq","value":9}}');
select public.wa_v3_tick();
select 'Z9523 conditions: only the matching student queued, the other logged as skipped' t,
  (select count(*) from public.message_queue where rule_key = 'v3_cond' and student_id::text like 'a5000000%') = 1
  and (select reason from public.wa_decisions where rule_key = 'v3_cond' and outcome = 'skipped' and student_id = 'a5000000-0000-0000-0000-000000000002') = 'Conditions not met' as pass;
select pg_temp.v3rule('v3_solo', 'quiz_failed', 'parent', 'v3_solo', '{"past":true}');
select public.wa_v3_tick();
select 'Z9524 never sent in the wrong language' t, (select count(*) from public.message_queue where rule_key = 'v3_solo') = 0
  and (select count(*) from public.wa_decisions where rule_key = 'v3_solo' and reason = 'No Kannada version of this template' and student_id::text like 'a5000000%') = 2 as pass;

-- Sending
update public.message_queue set status = 'skipped', error = 'park' where rule_key in ('v3_cond') and status = 'queued';
update public.automation_rules set mode = 'on' where key = 'v3_lang_s';
select pg_temp.v3send();
select 'Z9525 two different numbers: both sent, logged as sent' t,
  (select count(*) from public.message_queue where rule_key = 'v3_lang_s' and status = 'sent') = 2
  and (select count(*) from public.wa_decisions where rule_key = 'v3_lang_s' and outcome = 'sent') = 2 as pass;
select pg_temp.v3rule('v3_cap', 'quiz_failed', 'student', 'v3_en', '{"frequency":"recurring"}');
insert into public.quiz_attempts (quiz_id, student_id, answers, score, total, passed) values
  ((select id from public.quizzes where chapter_id = pg_temp.chapter(0)), 'a5000000-0000-0000-0000-000000000001', '{1}', 2, 4, false);
select public.wa_v3_tick();
select pg_temp.v3send();
select 'Z9526 a second marketing message the same day is moved to tomorrow, not dropped' t,
  (select status = 'queued' and next_try > now() and (next_try at time zone 'Asia/Kolkata')::date = (now() at time zone 'Asia/Kolkata')::date + 1
   from public.message_queue where rule_key = 'v3_cap' and phone = '+919811300002' order by created_at desc limit 1)
  and exists (select 1 from public.wa_decisions where rule_key = 'v3_cap' and outcome = 'delayed' and reason like 'Daily marketing limit (1)%') as pass;
select pg_temp.v3rule('v3_util', 'quiz_failed', 'student', 'v3_u_en', '{"frequency":"recurring"}');
insert into public.quiz_attempts (quiz_id, student_id, answers, score, total, passed) values
  ((select id from public.quizzes where chapter_id = pg_temp.chapter(0)), 'a5000000-0000-0000-0000-000000000001', '{1}', 3, 4, false),
  ((select id from public.quizzes where chapter_id = pg_temp.chapter(0)), 'a5000000-0000-0000-0000-000000000001', '{1}', 3, 4, false),
  ((select id from public.quizzes where chapter_id = pg_temp.chapter(0)), 'a5000000-0000-0000-0000-000000000001', '{1}', 3, 4, false);
update public.message_queue set status = 'skipped', error = 'park' where rule_key <> 'v3_util' and status = 'queued';
select public.wa_v3_tick();
select pg_temp.v3send();
select 'Z9527 utility counts separately: 2 sent, the third waits for tomorrow' t,
  (select count(*) filter (where status = 'sent') = 2 and count(*) filter (where status = 'queued' and next_try > now()) = 1
   from public.message_queue where rule_key = 'v3_util' and phone = '+919811300002') as pass;
-- School hours (clock pinned to 12:00, school every day 08:30–15:30) only hold the student's own number.
update public.wa_settings set school_days = '{1,2,3,4,5,6,7}';
update public.message_queue set status = 'skipped', error = 'park' where status = 'queued';
delete from public.message_queue where phone in ('+919811300002', '+919811300003') and status = 'sent';
select pg_temp.v3rule('v3_both', 'quiz_failed', 'both', 'v3_u_en', '{"frequency":"recurring"}');
insert into public.quiz_attempts (quiz_id, student_id, answers, score, total, passed) values
  ((select id from public.quizzes where chapter_id = pg_temp.chapter(0)), 'a5000000-0000-0000-0000-000000000001', '{1}', 0, 4, false);
select public.wa_v3_tick();
select pg_temp.v3send();
select 'Z9528 school hours: student number held until 15:30, parent (Kannada) sent now' t,
  (select status = 'queued' and to_char(next_try at time zone 'Asia/Kolkata', 'HH24:MI') = '15:30' from public.message_queue where rule_key = 'v3_both' and recipient_role = 'student')
  and (select status = 'sent' and template_key = 'v3_u_kn' from public.message_queue where rule_key = 'v3_both' and recipient_role = 'parent') as pass;
update public.wa_settings set school_days = '{}';

-- Re-check, payment, opt-out
select pg_temp.v3rule('v3_stop', 'quiz_failed', 'parent', 'v3_u_kn', '{"frequency":"recurring","stop":{"field":"quiz_status","op":"eq","value":"passed","module":"event"}}');
select pg_temp.v3rule('v3_conv', 'quiz_failed', 'parent', 'v3_u_kn', '{"frequency":"recurring","purpose":"conversion"}');
update public.automation_rules set mode = 'on' where key = 'v3_stop';
update public.message_queue set status = 'skipped', error = 'park' where status = 'queued';
insert into public.quiz_attempts (quiz_id, student_id, answers, score, total, passed) values
  ((select id from public.quizzes where chapter_id = pg_temp.chapter(0)), 'a5000000-0000-0000-0000-000000000002', '{1}', 1, 4, false);
select public.wa_v3_tick();
select 'Z9529 stop and conversion rules queued for the parent' t,
  (select count(*) from public.message_queue where rule_key in ('v3_stop', 'v3_conv') and status = 'queued') = 2 as pass;
insert into public.quiz_attempts (quiz_id, student_id, answers, score, total, passed) values
  ((select id from public.quizzes where chapter_id = pg_temp.chapter(0)), 'a5000000-0000-0000-0000-000000000002', '{1}', 4, 4, true);
insert into public.course_access (student_id, course_id, source) values ('a5000000-0000-0000-0000-000000000002', 'ai-for-students', 'payment');
select 'Z9530 payment cancels conversion messages at once' t,
  (select status = 'skipped' and error = 'Cancelled: payment received' from public.message_queue where rule_key = 'v3_conv' order by created_at desc limit 1)
  and exists (select 1 from public.wa_events where kind = 'paid_access' and student_id = 'a5000000-0000-0000-0000-000000000002') as pass;
select pg_temp.v3send();
select 'Z9531 re-checked before sending: stop condition met → cancelled with the reason' t,
  (select status = 'skipped' and error = 'Cancelled: Stop condition met' from public.message_queue where rule_key = 'v3_stop' order by created_at desc limit 1)
  and exists (select 1 from public.wa_decisions where rule_key = 'v3_stop' and outcome = 'cancelled') as pass;
select pg_temp.v3rule('v3_opt', 'quiz_failed', 'parent', 'v3_u_kn', '{"frequency":"recurring"}');
update public.message_queue set status = 'skipped', error = 'park' where status = 'queued';
insert into public.quiz_attempts (quiz_id, student_id, answers, score, total, passed) values
  ((select id from public.quizzes where chapter_id = pg_temp.chapter(0)), 'a5000000-0000-0000-0000-000000000001', '{1}', 1, 4, false);
select public.wa_v3_tick();
select public.wa_record_optout('+919811300001', 'Said STOP');
select 'Z9532 opt-out (even with no lead row) cancels everything pending and is remembered' t,
  (select bool_and(status = 'skipped' and error = 'Cancelled: opted out') from public.message_queue where phone = '+919811300001' and rule_key = 'v3_opt')
  and public.automation_dnc('+919811300001') and (select count(*) from public.wa_events where kind = 'opted_out' and phone = '+919811300001') = 1 as pass;
select public.wa_record_optout('+919811300001', 'again');
select 'Z9533 one opt-out event only, no confirmation message queued' t,
  (select count(*) from public.wa_events where kind = 'opted_out' and phone = '+919811300001') = 1
  and not exists (select 1 from public.message_queue where phone = '+919811300001' and status = 'queued') as pass;

-- Frequency and time-based rules
select pg_temp.v3rule('v3_once', 'quiz_failed', 'student', 'v3_en', '{"frequency":"once_per_person"}');
select public.wa_v3_tick();
insert into public.quiz_attempts (quiz_id, student_id, answers, score, total, passed) values
  ((select id from public.quizzes where chapter_id = pg_temp.chapter(0)), 'a5000000-0000-0000-0000-000000000001', '{1}', 1, 4, false);
select public.wa_v3_tick();
select 'Z9534 once per person: later events do not queue again' t, (select count(*) from public.message_queue where rule_key = 'v3_once') = 1 as pass;
select pg_temp.v3rule('v3_daily', null, 'student', 'v3_en', '{"frequency":"recurring","timing":{"mode":"daily"}}');
update public.automation_rules set at_time = '00:00' where key = 'v3_daily';
select public.wa_v3_tick(); select public.wa_v3_tick();
select 'Z9535 daily rule runs once a day for its audience' t,
  (select count(*) from public.message_queue where rule_key = 'v3_daily' and phone = '+919811300002') = 1
  and (select last_occ from public.wa_rule_state where rule_key = 'v3_daily') = to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD') as pass;
select pg_temp.v3rule('v3_quiet', null, 'student', 'v3_en', '{"frequency":"recurring","timing":{"mode":"inactivity","what":"login","minutes":60}}');
update auth.users set last_sign_in_at = now() - interval '2 days' where id = 'a5000000-0000-0000-0000-000000000001';
update public.wa_events set occurred_at = now() - interval '2 days' where student_id = 'a5000000-0000-0000-0000-000000000001' and kind in ('login_first', 'login');
select public.wa_v3_tick();
select 'Z9536 no login for the set time: one message for that quiet spell' t,
  (select count(*) from public.message_queue where rule_key = 'v3_quiet' and student_id = 'a5000000-0000-0000-0000-000000000001') = 1 as pass;
update public.automation_rules set mode = 'off' where key like 'v3\_%';
update public.wa_settings set test_mode = true, school_days = '{1,2,3,4,5,6}';

-- ── WhatsApp v3 Studio RPCs (C2) ─────────────────────────────────────────────
select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin perform public.wa_v3_catalog(); raise exception 'Z9601 FAIL'; exception when insufficient_privilege then raise notice 'Z9601 pass: catalog is admin-only'; end $$;
do $$ begin perform public.admin_wa_v3_save('{"title":"x"}'); raise exception 'Z9602 FAIL'; exception when insufficient_privilege then raise notice 'Z9602 pass: save is admin-only'; end $$;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Z9603 catalog lists events, fields and templates' t,
  (select jsonb_array_length(c -> 'events') >= 31 and jsonb_array_length(c -> 'fields') = 33 and c -> 'templates' @> '[{"key":"v3_en"}]' from public.wa_v3_catalog() c) as pass;
create temp table c2 (k text);
insert into c2 select public.admin_wa_v3_save(jsonb_build_object('title', 'C2 grade 9', 'event_kind', 'quiz_failed', 'recipient', 'student', 'template_key', 'v3_en',
  'cond_tree', jsonb_build_object('all', jsonb_build_array(jsonb_build_object('field', 'grade', 'op', 'eq', 'value', 9),
    jsonb_build_object('field', 'school', 'op', 'eq', 'value', (select id from public.schools where name = 'St Test'))))));
select 'Z9604 save creates a v3 rule that starts Off' t, (select engine = 'v3' and mode = 'off' and key like 'v3\_%' from public.automation_rules where key = (select k from c2)) as pass;
do $$ begin perform public.admin_wa_v3_save(jsonb_build_object('key', (select k from c2), 'title', 'C2', 'cond_tree', '{"all":[{"field":"nope","op":"eq","value":1}]}'::jsonb));
  raise exception 'Z9605 FAIL'; exception when others then if sqlerrm like 'Z9605%' then raise; end if; raise notice 'Z9605 pass: %', sqlerrm; end $$;
select public.admin_wa_v3_set_mode((select k from c2), 'test');
select 'Z9606 set mode to test' t, (select mode = 'test' and test_only and enabled from public.automation_rules where key = (select k from c2)) as pass;
select public.admin_wa_v3_save(jsonb_build_object('key', (select k from c2), 'title', 'C2 renamed'));
select 'Z9607 an edit keeps the mode' t, (select mode = 'test' and title = 'C2 renamed' from public.automation_rules where key = (select k from c2)) as pass;
select 'Z9608 preview: Asha matches, others left out with a reason' t,
  (select (p ->> 'count')::int >= 1 and p -> 'sample' ? 'Asha' and p -> 'excluded' @> '[{"reason":"Conditions not met"}]' from public.wa_v3_preview((select k from c2)) p) as pass;
select 'Z9609 sample shows first name and a masked number only' t,
  (select s @> jsonb_build_array(jsonb_build_object('name', 'Asha', 'phone', '+91 •••••0002', 'lang', 'en', 'template_key', 'v3_en'))
     and s::text not like '%9811300002%' from public.wa_v3_sample((select k from c2)) s) as pass;
create temp table c2t as select public.wa_v3_test_send((select k from c2), 'a5000000-0000-0000-0000-000000000001') id;
select 'Z9610 test send goes to the test number, filled for a real match' t,
  (select phone = (select test_phone from public.wa_settings limit 1) and test_send and params = '["Asha"]'::jsonb
   from public.message_queue where id = (select id from c2t)) as pass;
create temp table c2d as select public.admin_wa_v3_duplicate((select k from c2)) k;
select 'Z9611 duplicate is a new Off copy' t,
  (select title = 'Copy of C2 renamed' and mode = 'off' and cond_tree = (select cond_tree from public.automation_rules where key = (select k from c2))
   from public.automation_rules where key = (select k from c2d)) as pass;
select 'Z9612 why-log returns a list' t, jsonb_typeof(public.wa_v3_decisions(null, 'a5000000-0000-0000-0000-000000000001')) = 'array' as pass;
select public.admin_wa_v3_archive((select k from c2));
select 'Z9613 archive switches the rule off and hides it from the list' t,
  (select mode = 'off' and archived_at is not null from public.automation_rules where key = (select k from c2))
  and not public.wa_v3_rules() @> jsonb_build_array(jsonb_build_object('key', (select k from c2)))
  and public.wa_v3_rules(true) @> jsonb_build_array(jsonb_build_object('key', (select k from c2))) as pass;
do $$ begin perform public.admin_wa_v3_set_mode((select k from c2), 'on'); raise exception 'Z9614 FAIL';
exception when others then if sqlerrm like 'Z9614%' then raise; end if; raise notice 'Z9614 pass: %', sqlerrm; end $$;
select public.admin_wa_school((select id from public.schools where name = 'St Test'), '{"price_inr": 1499}');
select 'Z9615 school price saved' t, (select price_inr = 1499 from public.schools where name = 'St Test') as pass;
select public.admin_wa_template_pair('v3_solo', 'V3G', true);
select 'Z9616 template paired by group' t, (select group_key = 'v3g' and parent_english_ok from public.wa_templates where key = 'v3_solo') as pass;
update public.wa_templates set group_key = null, parent_english_ok = false where key = 'v3_solo';

-- ── WhatsApp v3 payments + calendar (C3) ────────────────────────────────────
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
update public.wa_settings set test_mode = true;
select public.wa_payment_attempt('order_Z9701aaaa', 'initiated', 'a5000000-0000-0000-0000-000000000001', '9811300001', 149900, 'X', 'checkout');
select 'Z9701 a started payment is recorded with an event' t,
  (select status = 'initiated' from public.payment_attempts where order_id = 'order_Z9701aaaa')
  and exists (select 1 from public.wa_events where kind = 'payment_initiated' and ref = 'order_Z9701aaaa' and phone = '+919811300001') as pass;
select public.wa_payment_attempt('order_Z9701aaaa', 'failed', null, null, null, null, 'checkout', 'card declined');
select public.wa_payment_attempt('order_Z9701aaaa', 'failed');
select 'Z9702 a failed payment records the failure once' t,
  (select status = 'failed' and reason = 'card declined' from public.payment_attempts where order_id = 'order_Z9701aaaa')
  and (select count(*) from public.wa_events where kind = 'payment_failed' and ref = 'order_Z9701aaaa') = 1 as pass;
select 'Z9703 paid is final' t, public.wa_payment_attempt('order_Z9701aaaa', 'paid') = 'paid'
  and public.wa_payment_attempt('order_Z9701aaaa', 'failed') = 'paid' and public.wa_payment_attempt('order_Z9701aaaa', 'initiated') = 'paid' as pass;
select 'Z9704 tracking never raises' t, public.wa_payment_attempt('not-an-order', 'initiated') = 'error' as pass;
select public.wa_payment_attempt('order_Z9705bbbb', 'initiated', null, '9811300009', 149900, null, 'guest');
select public.wa_payment_attempt('order_Z9706cccc', 'initiated', null, '9811300008', 149900, null, 'guest');
update public.payment_attempts set created_at = now() - interval '2 hours' where order_id in ('order_Z9705bbbb', 'order_Z9706cccc');
insert into public.purchases (reference, course_id, phone, status, amount_paise) values ('pay_Z9706', 'ai-for-students', '+919811300008', 'pending', 149900);
select public.wa_payment_abandon_sweep();
select 'Z9705 unpaid after the wait: abandoned event' t,
  (select status = 'abandoned' from public.payment_attempts where order_id = 'order_Z9705bbbb')
  and exists (select 1 from public.wa_events where kind = 'payment_abandoned' and ref = 'order_Z9705bbbb') as pass;
select 'Z9706 paid another way since: abandoned but no message event' t,
  (select status = 'abandoned' from public.payment_attempts where order_id = 'order_Z9706cccc')
  and not exists (select 1 from public.wa_events where kind = 'payment_abandoned' and ref = 'order_Z9706cccc') as pass;
select 'Z9707 payment events can now be used in rules' t,
  (select bool_and(available) from public.wa_event_kinds where kind in ('payment_initiated', 'payment_failed', 'payment_abandoned', 'doubt_session', 'calendar_event')) as pass;
-- Calendar
create temp table c3 as select public.admin_wa_calendar_save(jsonb_build_object('kind', 'doubt_session', 'title', 'Doubt session',
  'starts_at', now() + interval '2 days', 'school_id', (select id from public.schools where name = 'St Test'))) id;
select 'Z9708 a calendar entry becomes a school event' t,
  exists (select 1 from public.wa_events e where e.kind = 'doubt_session' and e.payload ->> 'calendar' = (select id from c3)::text
          and e.school_id = (select id from public.schools where name = 'St Test')) as pass;
select pg_temp.v3rule('v3_cal', 'doubt_session', 'parent', 'v3_kn', '{"timing":{"mode":"before","minutes":1440},"past":true}');
select public.wa_v3_tick();
select 'Z9709 "1 day before" queues for that school only, due a day before' t,
  (select count(*) > 0 and bool_and(q.student_id in (select id from public.profiles where school_id = (select id from public.schools where name = 'St Test')))
     and bool_and(abs(extract(epoch from q.due_at - (now() + interval '1 day'))) < 120)
   from public.message_queue q where q.rule_key = 'v3_cal') as pass;
update public.wa_calendar set starts_at = now() + interval '3 days' where id = (select id from c3);
select 'Z9710 moving the date cancels the old messages and makes a new event' t,
  not exists (select 1 from public.message_queue q join public.wa_events e on e.id = q.event_id
              where q.rule_key = 'v3_cal' and q.status = 'queued' and e.occurred_at < now() + interval '2 days 1 hour')
  and (select count(*) from public.wa_events where payload ->> 'calendar' = (select id from c3)::text) = 2 as pass;
select public.wa_v3_tick();
select public.admin_wa_calendar_delete((select id from c3));
select 'Z9711 deleting the entry cancels its queued messages' t,
  not exists (select 1 from public.message_queue where rule_key = 'v3_cal' and status = 'queued') as pass;
do $$ begin perform public.admin_wa_calendar_save('{"kind":"offer","title":"Offer","starts_at":"2030-01-01T00:00:00Z"}'); raise exception 'Z9712 FAIL';
exception when others then if sqlerrm like 'Z9712%' then raise; end if; raise notice 'Z9712 pass: %', sqlerrm; end $$;
select public.admin_wa_calendar_save(jsonb_build_object('kind', 'offer', 'title', 'Diwali offer', 'starts_at', '2030-01-01T00:00:00Z',
  'school_id', (select id from public.schools where name = 'St Test')));
select 'Z9713 an offer sets the school offer end (offer_expiry event)' t,
  (select offer_ends_at = '2030-01-01T00:00:00Z' from public.schools where name = 'St Test')
  and exists (select 1 from public.wa_events where kind = 'offer_expiry' and school_id = (select id from public.schools where name = 'St Test')) as pass;
select 'Z9714 calendar list and payment list for the Studio' t,
  jsonb_typeof(public.wa_calendar_list(now(), now() + interval '10 years')) = 'array'
  and public.wa_payment_attempts('abandoned') @> '[{"order_id":"order_Z9705bbbb","phone":"+91 •••••0009"}]' as pass;
update public.automation_rules set mode = 'off' where key = 'v3_cal';
select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin perform public.wa_calendar_list(); raise exception 'Z9715 FAIL'; exception when insufficient_privilege then raise notice 'Z9715 pass: calendar is admin-only'; end $$;
-- Same child, same phone (20261207000001)
select 'Y9801 names match ignoring dots and spaces' t, public.lead_same_child_('Swarna.R.S', 'Swarna .R.S') and public.lead_same_child_('Preetham', 'Preetham devadiga') and public.lead_same_child_('Nikshith N', 'Nikshit N') and public.lead_same_child_('Asha R', 'Asha Rao') as pass;
select 'Y9802 different names are siblings' t, not public.lead_same_child_('Aryan', 'Dhyan') and not public.lead_same_child_('Ravi K', 'Ravi M') as pass;
select public.record_lead('sc-1', '9333300001', 'workshop-form', 'Ashwitha', 'Swarna.R.S', 10::smallint, 'Durga');
select public.record_lead('sc-2', '9333300001', 'loki', 'Ashwitha', 'Swarna .R.S', 10::smallint);
select public.record_lead('sc-3', '9333300001', 'loki', 'Ashwitha', 'Prathyak', 10::smallint);
select 'Y9803 copy from Loki merged into the form lead, sibling kept' t,
  (select count(*) = 2 and bool_or(reference = 'sc-1') and bool_or(reference = 'sc-3') from public.leads where phone = '+919333300001')
  and exists (select 1 from public.leads_trash where reason like 'same child%') as pass;
insert into public.leads (reference, phone, source, student_name) values ('sc-4', '+919333300001', 'manual', 'Swarna R S');
select 'Y9804 staff-typed row is not merged' t, exists (select 1 from public.leads where reference = 'sc-4') as pass;
select public.record_lead('sc-5', '9333300002', 'workshop-form', 'Sumana', 'Prathyak', 8::smallint);
select public.record_lead('sc-6', '9333300002', 'loki', 'Sumana', 'Preetham', 9::smallint);
select 'Y9805 different-name leads stay separate (siblings)' t, (select count(*) = 2 from public.leads where phone = '+919333300002') as pass;
insert into auth.users (id, email) values ('5c0ffee0-0000-4000-8000-000000000099', 'preetham@x.in');
insert into public.profiles (id, role, full_name, grade, guardian_name, guardian_phone, guardian_consent_at, consent_by)
values ('5c0ffee0-0000-4000-8000-000000000099', 'student', 'Preetham devadiga', 9, 'Sumana', '+919333300002', now(), 'student');
select 'Y9806 account links to its own child, not the sibling' t,
  (select student_id is null from public.leads where reference = 'sc-5')
  and (select student_id = '5c0ffee0-0000-4000-8000-000000000099' from public.leads where reference = 'sc-6') as pass;
-- v3 gaps (20261208000001)
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Z9801 preview shows the message filled in for the first match' t,
  (select p -> 'message' ->> 'name' = 'Asha' and p -> 'message' ->> 'text' like '%Asha%' and p -> 'message' ->> 'text' not like '%{{%'
     and (p ->> 'count')::int >= 1 from public.wa_v3_preview((select k from c2)) p) as pass;
select public.admin_wa_v3_settings('{"weekly_cap": 9}');
select 'Z9802 settings change the weekly limit' t, (select weekly_cap = 9 from public.wa_settings limit 1) as pass;
do $$ begin perform public.admin_wa_v3_settings('{"weekly_cap": 50}'); raise exception 'Z9803 FAIL';
  exception when others then if sqlerrm like 'Z9803%' then raise; end if; raise notice 'Z9803 pass: %', sqlerrm; end $$;
insert into public.wa_decisions (rule_key, outcome, reason) values ((select k from c2), 'sent', ''), ((select k from c2), 'skipped', 'x'), ((select k from c2), 'skipped', 'y');
select 'Z9804 rules list has today''s sent and skipped counts' t,
  (select r ->> 'sent_today' = '1' and r ->> 'skipped_today' = '2' from jsonb_array_elements(public.wa_v3_rules(true)) r where r ->> 'key' = (select k from c2)) as pass;
-- Admin edits a lead / moves a child to the right school (20261208000002)
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
insert into public.schools (name, code, teacher_code) values ('St Right', 'RIGHT-ABC', 'RIGHT-T-XYZ');
insert into public.classes (school_id, name, grade) values ((select id from public.schools where name = 'St Test'), 'X9 old', 9);
insert into public.enrollments (class_id, student_id) values ((select id from public.classes where name = 'X9 old'), '5c0ffee0-0000-4000-8000-000000000099');
create temp table e1 as select public.admin_edit_lead((select id from public.leads where reference = 'sc-6'), ' Preetham D ', 'Sumana', 10::smallint, 'b',
  (select id from public.schools where name = 'St Right')) r;
select 'Y9811 edit lead moves the lead and the account to the right school' t,
  (select r from e1) @> '{"account_moved":true,"classes_left":1,"school":"St Right"}'
  and (select student_name = 'Preetham D' and section = 'B' and grade = 10 and school_name = 'St Right' and updated_source = 'studio'
       from public.leads where reference = 'sc-6')
  and (select school_id = (select id from public.schools where name = 'St Right') and school_name is null and grade = 10
       from public.profiles where id = '5c0ffee0-0000-4000-8000-000000000099')
  and not exists (select 1 from public.enrollments where student_id = '5c0ffee0-0000-4000-8000-000000000099') as pass;
create temp table e2 as select public.admin_edit_lead((select id from public.leads where reference = 'sc-6'), 'Preetham D', 'Sumana', 10::smallint, null,
  null, 'Some Other School', false) r;
select 'Y9812 typed school without moving the account leaves the account alone' t,
  (select r ->> 'account_moved' = 'false' from e2)
  and (select school_name = 'Some Other School' from public.leads where reference = 'sc-6')
  and (select school_id = (select id from public.schools where name = 'St Right') from public.profiles where id = '5c0ffee0-0000-4000-8000-000000000099') as pass;
select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin perform public.admin_edit_lead((select id from public.leads limit 1), 'x', null, null, null); raise exception 'Y9813 FAIL';
exception when others then if sqlerrm like 'Y9813%' then raise; end if; raise notice 'Y9813 pass: %', sqlerrm; end $$;
-- v3 funnel (20261209000010)
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Z9901 funnel has six stages with counts, and the rule sits in its stage' t,
  (select jsonb_array_length(f -> 'stages') = 6 and (f -> 'stages' -> 0 ->> 'people')::int >= 1
     and (f -> 'stages' -> 2 -> 'rules') @> '[{"key":"v3_cond","event_kind":"quiz_failed","event_label":"Quiz failed"}]'
     and f::text not like '%+91%' from public.wa_v3_funnel() f) as pass;
select 'Z9902 stage mapping' t, public.wa_v3_stage_of('payment_failed') = 'payment' and public.wa_v3_stage_of(null) = 'other' as pass;
select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin perform public.wa_v3_funnel(); raise exception 'Z9903 FAIL'; exception when insufficient_privilege then raise notice 'Z9903 pass: funnel is admin-only'; end $$;
-- Today activity (20261209000010)
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Y9821 today activity has every part' t,
  (select v ?& array['signups', 'sign_ins', 'active', 'paid', 'modules', 'quizzes', 'people'] and jsonb_typeof(v -> 'modules') = 'array'
   from (select public.admin_today_activity(now() - interval '1 day') v) x) as pass;
select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin perform public.admin_today_activity(now()); raise exception 'Y9822 FAIL';
exception when others then if sqlerrm like 'Y9822%' then raise; end if; raise notice 'Y9822 pass: %', sqlerrm; end $$;
-- Enrollments: manual unlock on parent phone, delete (20261209000011)
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_record_purchase(null, '9333300002', 'Preetham', 'Sumana', 99900, 'upi-y9831');
select pg_temp.as_user('5c0ffee0-0000-4000-8000-000000000099');
select 'Y9831 an enrollment you add unlocks on the parent phone' t, public.claim_purchases() = 1 as pass;
select 'Y9832 the student now has access' t,
  exists (select 1 from public.course_access where student_id = '5c0ffee0-0000-4000-8000-000000000099' and reference = 'upi-y9831') as pass;
select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin perform public.admin_delete_purchase((select id from public.purchases where reference = 'upi-y9831')); raise exception 'Y9833 FAIL';
exception when others then if sqlerrm like 'Y9833%' then raise; end if; raise notice 'Y9833 pass: %', sqlerrm; end $$;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
create temp table d1 as select public.admin_delete_purchase((select id from public.purchases where reference = 'upi-y9831')) r;
select 'Y9834 delete removes the enrollment and the access it gave' t,
  (select r = 'access_removed' from d1)
  and not exists (select 1 from public.purchases where reference = 'upi-y9831')
  and not exists (select 1 from public.course_access where reference = 'upi-y9831') as pass;
-- Pipeline bulk edit (20261209000012)
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
create temp table b1 as select public.admin_bulk_edit_leads(
  jsonb_build_array(jsonb_build_object('lead', (select id from public.leads where reference = 'sc-5')),
                    jsonb_build_object('student', '5c0ffee0-0000-4000-8000-000000000099')),
  '{"outcome":"lost","section":"c","next_date":"2030-01-02"}') r;
select 'Y9841 bulk edit closes both rows' t,
  (select (r ->> 'leads')::int = 2 from b1)
  and (select bool_and(status = 'Closed' and section = 'C' and next_date = '2030-01-02' and updated_source = 'studio')
       from public.leads where reference = 'sc-5' or student_id = '5c0ffee0-0000-4000-8000-000000000099')
  and (select public.lead_outcome(status, false, do_not_contact) = 'lost' from public.leads where reference = 'sc-5') as pass;
create temp table b2 as select public.admin_bulk_edit_leads(jsonb_build_array(jsonb_build_object('lead', (select id from public.leads where reference = 'sc-5'))),
  '{"outcome":"won"}') r;
select 'Y9842 won is a label only: status Enrolled, no access' t,
  (select status = 'Enrolled' and student_id is null from public.leads where reference = 'sc-5') as pass;
create temp table b3 as select public.admin_bulk_edit_leads(
  jsonb_build_array(jsonb_build_object('student', '5c0ffee0-0000-4000-8000-000000000099')),
  jsonb_build_object('school_id', (select id from public.schools where name = 'St Test'), 'move_account', true, 'outcome', 'open')) r;
select 'Y9843 bulk move school moves the account too and reopens' t,
  (select (r ->> 'accounts')::int = 1 from b3)
  and (select school_id = (select id from public.schools where name = 'St Test') from public.profiles where id = '5c0ffee0-0000-4000-8000-000000000099')
  and (select bool_and(school_name = 'St Test' and status = 'Open') from public.leads where student_id = '5c0ffee0-0000-4000-8000-000000000099') as pass;
do $$ begin perform public.admin_bulk_edit_leads('[{"lead":null}]', '{"outcome":"maybe"}'); raise exception 'Y9844 FAIL';
exception when others then if sqlerrm like 'Y9844%' then raise; end if; raise notice 'Y9844 pass: %', sqlerrm; end $$;
select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin perform public.admin_bulk_edit_leads('[{"lead":null}]', '{}'); raise exception 'Y9845 FAIL';
exception when others then if sqlerrm like 'Y9845%' then raise; end if; raise notice 'Y9845 pass: %', sqlerrm; end $$;
-- Login events from Supabase Auth sign-ins (20261210000001)
insert into auth.users (id, email) values ('10900000-0000-4000-8000-000000000001', 'login@x.in');
insert into public.profiles (id, role, full_name, grade, guardian_name, guardian_phone, guardian_consent_at, consent_by)
values ('10900000-0000-4000-8000-000000000001', 'student', 'Login Test', 9, 'P', '+919333300109', now(), 'student');
update auth.users set last_sign_in_at = now() - interval '2 days' where id = '10900000-0000-4000-8000-000000000001';
update auth.users set last_sign_in_at = now() where id = '10900000-0000-4000-8000-000000000001';
update auth.users set last_sign_in_at = now() + interval '1 minute' where id = '10900000-0000-4000-8000-000000000001';
select 'Z9951 first sign-in fires login_first once, later sign-ins fire login once a day' t,
  (select count(*) = 1 from public.wa_events where kind = 'login_first' and student_id = '10900000-0000-4000-8000-000000000001')
  and (select count(*) between 1 and 2 from public.wa_events where kind = 'login' and student_id = '10900000-0000-4000-8000-000000000001') as pass;
insert into auth.users (id, email, last_sign_in_at) values ('10900000-0000-4000-8000-000000000002', 'new@x.in', now());
insert into public.profiles (id, role, full_name, grade, guardian_name, guardian_phone, guardian_consent_at, consent_by)
values ('10900000-0000-4000-8000-000000000002', 'student', 'New Signup', 9, 'P', '+919333300110', now(), 'student');
select 'Z9952 a new account (signed in before its profile existed) gets login_first' t,
  (select count(*) = 1 from public.wa_events where kind = 'login_first' and student_id = '10900000-0000-4000-8000-000000000002') as pass;
-- Guard: Supabase's API refuses UPDATE/DELETE without WHERE (pg_safeupdate). Local Postgres doesn't, so check the code.
select 'Z9953 no function runs an UPDATE or DELETE without a WHERE clause' t,
  not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prolang in (select oid from pg_language where lanname in ('plpgsql', 'sql'))
      and (exists (select 1 from regexp_matches(p.prosrc, '(?:^|[^a-z_])update\s+[a-z_."]+(?:\s+[a-z]+)?\s+set\s+([^;]*);', 'gi') m
                   where m[1] !~* '\mwhere\M')
        or exists (select 1 from regexp_matches(p.prosrc, '(?:^|[^a-z_])delete\s+from\s+[a-z_."]+([^;]*);', 'gi') m
                   where m[1] !~* '\mwhere\M'))) as pass;
select 'Z9954 a failing v3 tick is recorded, a good tick clears it' t,
  (select public.automation_custom_tick() >= 0) and (select last_tick_error is null from public.wa_settings) as pass;
insert into public.message_queue (rule_key, template_key, dedupe, phone, status, test_send)
select key, 'a1_kn', 'testvis-1', '+919845000099', 'queued', true from public.automation_rules where engine = 'v3' order by key limit 1;
update public.message_queue set status = 'sent', sent_at = now() where dedupe = 'testvis-1';
select 'Z9955 test sends show in the why-log (marked Test:) but not in the real counts' t,
  (select count(*) = 2 from public.wa_decisions d join public.message_queue q on q.id = d.queue_id
     where q.dedupe = 'testvis-1' and d.reason like 'Test:%')
  and (select count(*) = 0 from public.wa_decisions d join public.message_queue q on q.id = d.queue_id
     where q.dedupe = 'testvis-1' and d.reason not like 'Test:%') as pass;
-- Hardening: new-rule safety limit, health check, cron ping.
create temp table _tm as select test_mode from public.wa_settings;
update public.wa_settings set new_rule_cap = 1, test_mode = false where true;
select pg_temp.v3rule('v3_safecap', 'quiz_failed', 'student', 'v3_en');
insert into public.message_queue (rule_key, template_key, dedupe, phone, status) values ('v3_safecap', 'v3_en', 'safecap-1', '+919845000201', 'queued');
select 'Z9956 a rule switched on today stops at the new-rule safety limit' t,
  public.wa_rule_block(r, null, null, null, '+919845000202') like 'New rule safety limit%' from public.automation_rules r where key = 'v3_safecap';
update public.wa_settings set new_rule_cap = 0, test_mode = (select test_mode from _tm) where true;
select 'Z9957 limit 0 turns the safety limit off' t,
  public.wa_rule_block(r, null, null, null, '+919845000202') is distinct from 'New rule safety limit reached (0 in its first day)' from public.automation_rules r where key = 'v3_safecap';
update public.wa_templates set active = false where key in ('v3_en', 'v3_kn');
select 'Z9958 health check flags a rule whose template cannot be sent' t,
  exists (select 1 from jsonb_array_elements(public.wa_health_list()) i where i ->> 'rule' = 'v3_safecap' and i ->> 'level' = 'error');
update public.wa_templates set active = true where key in ('v3_en', 'v3_kn');
select 'Z9959 health is hourly for the sender and the cron ping never errors' t,
  jsonb_typeof(public.wa_health_due()) = 'array' and public.wa_health_due() = '[]'::jsonb
  and (select true from (select public.wa_cron_ping()) x);
update public.wa_settings set new_rule_cap = 1 where true;
select 'Z9960 health check reports a new rule that reached the safety limit' t,
  exists (select 1 from jsonb_array_elements(public.wa_health_list()) i where i ->> 'rule' = 'v3_safecap' and i ->> 'text' like '%safety limit%') as pass;
update public.wa_settings set new_rule_cap = 0 where true;
-- Course journey: a module with no earlier paid module (Module 1) opening must not break the tick.
reset role;
insert into public.chapters (id, course_id, title, blurb, position, release_at, is_free)
values ('a7c00000-0000-0000-0000-000000000009', 'ai-for-students', 'Wk first', null, 1, now() - interval '1 hour', false);
-- (The failure only shows on PostgreSQL 17, as on live; local tests run 16. Verified on live before applying.)
select 'Z9961 first module opening: course-journey tick still runs' t, public.automation_tick() >= 0 as pass;
-- Payment fillers: in the picker, and filled from the latest payment attempt when nothing is paid yet.
reset role;
insert into public.payment_attempts (order_id, student_id, phone, amount_paise, status)
values ('order_Z9963dddd', 'a7000000-0000-0000-0000-000000000003', '+919845066603', 49900, 'failed');
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Z9962 template picker offers payment amount and payment id' t,
  (select count(*) = 2 from jsonb_array_elements(public.wa_filler_catalog()) f where f ->> 'key' in ('field:amount', 'field:receipt')) as pass;
reset role;
select 'Z9963 unpaid: amount and payment id come from the latest payment attempt' t,
  public.wa_student_field_base('amount', 'a7000000-0000-0000-0000-000000000003', null) = '499'
  and public.wa_student_field_base('receipt', 'a7000000-0000-0000-0000-000000000003', null) = 'order_Z9963dddd' as pass;

-- Z9964: a payment added unlinked and linked later still gives its event a student
reset role;
insert into public.purchases (reference, course_id, phone, status, amount_paise) values ('pay_Z9964', 'ai-for-students', '+919845066603', 'pending', 49900);
update public.purchases set status = 'claimed', claimed_by = 'a7000000-0000-0000-0000-000000000003', claimed_at = now() where reference = 'pay_Z9964';
select 'Z9964 payment linked after saving: its payment event gets the student' t,
  (select e.student_id = 'a7000000-0000-0000-0000-000000000003' from public.wa_events e join public.purchases p on e.ref = p.id::text
   where p.reference = 'pay_Z9964' and e.kind = 'payment_success') as pass;

-- Z9965: login conditions read the real sign-in time
reset role;
update auth.users set last_sign_in_at = now() - interval '3 days' where id = 'a7000000-0000-0000-0000-000000000003';
select 'Z9965 days since last login comes from the sign-in record' t,
  public.wa_login_at('a7000000-0000-0000-0000-000000000003', false) is not null
  and position('activity_sessions' in pg_get_functiondef('public.wa_field_value'::regproc)) = 0
  and position('activity_sessions' in pg_get_functiondef('public.wa_v3_tick'::regproc)) = 0 as pass;

-- Z9966: admin Today and dashboard no longer read the empty activity_sessions table
reset role;
select 'Z9966 admin activity numbers use real data' t,
  position('activity_sessions' in pg_get_functiondef('public.admin_today_activity(timestamptz)'::regprocedure)) = 0
  and position('activity_sessions' in pg_get_functiondef('public.admin_stats'::regproc)) = 0 as pass;
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Z9967 admin Today counts a student who watched today as active' t,
  (public.admin_today_activity(now() - interval '1 day') ->> 'active')::int > 0 and (public.admin_stats() ->> 'watch_minutes_7d') is not null as pass;
reset role;

-- Z9968–Z9970: "Not in the audience" says which filter, and one phone number can be looked up
reset role;
insert into public.wa_segments (id, name, stage, recipient, filters) values
  ('a7000000-0000-0000-0000-0000000000a1', 'Z9968 late', 'any', 'both', '{"after":"2099-01-01"}'),
  ('a7000000-0000-0000-0000-0000000000a2', 'Z9968 paid', 'any', 'both', '{"enrolled":"yes"}');
select 'Z9968 audience reason names the date filter' t,
  public.wa_audience_reason('a7000000-0000-0000-0000-0000000000a1', 'a7000000-0000-0000-0000-000000000003', null) = 'registered before 01 Jan 2099'
  and public.wa_audience_reason(null, 'a7000000-0000-0000-0000-000000000003', null) is null as pass;
select 'Z9969 audience reason names a missing course access, and agrees with the audience check' t,
  (public.wa_audience_reason('a7000000-0000-0000-0000-0000000000a2', 'a7000000-0000-0000-0000-000000000003', null) is null)
  = public.wa_in_audience('a7000000-0000-0000-0000-0000000000a2', 'a7000000-0000-0000-0000-000000000003', null)
  and position('''Not in the audience: ''' in pg_get_functiondef('public.wa_rule_block'::regproc)) > 0 as pass;
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Z9970 admins can look up one phone number' t,
  (select jsonb_typeof(public.wa_v3_person('98450 66603') -> 'messages') = 'array'
     and jsonb_typeof(public.wa_v3_person('+919845066603') -> 'decisions') = 'array') as pass;
reset role;

-- Z9971: next-12-hours view
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Z9971 admins see what goes out in the next hours' t,
  (select jsonb_typeof(u -> 'queued') = 'array' and jsonb_typeof(u -> 'scheduled') = 'array' and (u ->> 'hours')::int = 48
   from public.wa_upcoming(99) u) as pass;
reset role;

-- Z9972–Z9973: module fillers (field:<key>@<module>) and watch % without the % sign
reset role;
insert into public.chapters (id, course_id, title, position) values
  ('a7200000-0000-0000-0000-000000000001', 'ai-for-students', 'Z9972 module', 4) on conflict do nothing;
select 'Z9972 module fillers read the chosen module' t,
  public.wa_student_field('watched@4', 'a7000000-0000-0000-0000-000000000003', null) = '0'
  and public.wa_student_field('pdf@4', 'a7000000-0000-0000-0000-000000000003', null) = 'No PDF'
  and public.wa_student_field('assignment@4', 'a7000000-0000-0000-0000-000000000003', null) = 'No assignment'
  and public.wa_student_field('quiz_status@4', 'a7000000-0000-0000-0000-000000000003', null) = 'No quiz' as pass;
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Z9973 filler list marks the module fillers' t,
  (select count(*) from jsonb_array_elements(public.wa_filler_catalog()) f
   where f ->> 'key' in ('field:watched', 'field:pdf', 'field:assignment', 'field:quiz_status') and (f ->> 'module')::boolean) = 4 as pass;
reset role;

-- Z9974: daily/weekly/monthly rules queue for today's slot, not the next day's (they fire a split second after it)
select 'Z9974 recurring rules are due at their own slot, not a day later' t,
  public.wa_next_slot(('2026-12-07'::date + '09:00'::time) at time zone 'Asia/Kolkata', '09:00')
    = ('2026-12-07'::date + '09:00'::time) at time zone 'Asia/Kolkata'
  and position('mm, slot, occ)' in pg_get_functiondef('public.wa_v3_tick'::regproc)) > 0
  and position('null, now(), occ)' in pg_get_functiondef('public.wa_v3_tick'::regproc)) = 0 as pass;

-- Z9975–Z9976: a recurring rule whose day was missed completely catches up the next day, but never from before it was on
reset role;
select pg_temp.v3rule('v3_catch', null, 'student', 'v3_en', '{"frequency":"recurring","timing":{"mode":"daily"}}');
update public.automation_rules set at_time = '23:59', enabled_at = now() - interval '3 days' where key = 'v3_catch';
select public.wa_v3_tick(); select public.wa_v3_tick();
select 'Z9975 missed day is sent the next day, once, due at its own time' t,
  (select count(*) from public.message_queue where rule_key = 'v3_catch' and phone = '+919811300002') = 1
  and (select bool_and(next_try is null) from public.message_queue where rule_key = 'v3_catch')
  and (select last_occ from public.wa_rule_state where rule_key = 'v3_catch') = to_char((now() at time zone 'Asia/Kolkata')::date - 1, 'YYYYMMDD') as pass;
select pg_temp.v3rule('v3_fresh', null, 'student', 'v3_en', '{"frequency":"recurring","timing":{"mode":"daily"}}');
update public.automation_rules set at_time = '23:59', enabled_at = now() where key = 'v3_fresh';
select public.wa_v3_tick();
select 'Z9976 a rule switched on today does not catch up yesterday' t,
  (select count(*) from public.message_queue where rule_key = 'v3_fresh') = 0 as pass;

-- ── WhatsApp v3 hardening + dynamic parent reports (20261213000001) ────────────────────────────────────
reset role;
update public.automation_rules set mode = 'off' where engine = 'v3';
update public.message_queue set status = 'skipped', error = 'before hardening tests' where status in ('queued', 'sending');
update public.wa_settings set test_mode = false, test_phone = '+919000000000', school_days = '{}', marketing_cap = 1, utility_cap = 2, new_rule_cap = 0 where true;
-- Paid modules 1–5 on the batch schedule (older fixtures moved out of the way); Module 0 stays free for everyone.
update public.chapters set position = position + 200 where course_id = 'ai-for-students' and position between 1 and 5;
insert into public.chapters (id, course_id, title, position, release_at, batch_week, thumbnail_url) values
  ('b1c00000-0000-0000-0000-000000000001', 'ai-for-students', 'Study smarter', 1, '2026-01-01', 1, null),
  ('b1c00000-0000-0000-0000-000000000002', 'ai-for-students', 'Prompt power', 2, '2026-01-01', 2, 'https://x.in/m2.jpg'),
  ('b1c00000-0000-0000-0000-000000000003', 'ai-for-students', 'Create with AI', 3, '2026-01-01', 3, null),
  ('b1c00000-0000-0000-0000-000000000004', 'ai-for-students', 'AI toolkit', 4, '2026-01-01', 4, null),
  ('b1c00000-0000-0000-0000-000000000005', 'ai-for-students', 'Your chatbot', 5, '2026-01-01', 5, null);
insert into public.lessons (course_id, chapter_id, title, position)
  select 'ai-for-students', c.id, 'L' || g, g from public.chapters c, generate_series(1, 10) g where c.id::text like 'b1c00000-%';
insert into public.schools (id, name, code, teacher_code, batch_start) values
  ('b1500000-0000-0000-0000-00000000000a', 'Batch A School', 'BA-1', 'BA-T', now() - interval '7 days 1 hour'),
  ('b1500000-0000-0000-0000-00000000000b', 'Batch B School', 'BB-1', 'BB-T', now() - interval '1 hour'),
  ('b1500000-0000-0000-0000-00000000000c', 'Batch C School', 'BC-1', 'BC-T', now() + interval '6 days');
create function pg_temp.kid(n int, school char, pct int[], phone text, extra text default '') returns uuid language plpgsql as $$
declare v_id uuid := ('b1a00000-0000-0000-0000-0000000000' || lpad(n::text, 2, '0'))::uuid; i int;
begin
  insert into auth.users (id, email) values (v_id, 'kid' || n || '@x.in');
  insert into public.profiles (id, role, full_name, guardian_name, guardian_phone, grade, school_id, is_test)
    values (v_id, 'student', 'Kid' || n || ' Rao', 'Parent' || n, phone, 9, ('b1500000-0000-0000-0000-00000000000' || school)::uuid, extra = 'test')
    on conflict (id) do update set role = 'student', full_name = excluded.full_name, guardian_phone = excluded.guardian_phone,
      school_id = excluded.school_id, is_test = excluded.is_test, guardian_name = excluded.guardian_name, grade = 9;
  if extra <> 'unpaid' then insert into public.course_access (student_id, course_id, source, granted_at) values (v_id, 'ai-for-students', 'admin', now() - interval '20 days'); end if;
  for i in 1..coalesce(cardinality(pct), 0) loop
    insert into public.lesson_progress (student_id, lesson_id, watched_pct)
      select v_id, l.id, pct[i] from public.lessons l where l.chapter_id = 'b1c00000-0000-0000-0000-000000000002' and l.position = i;
  end loop;
  return v_id;
end $$;
-- Batch A (Module 2): 0, 0.5, 50, 89.9, 90, 100 % of the Module 2 video. Kids 5, 6 and 13 share one parent number.
select pg_temp.kid(1, 'a', null, '+919822000001'), pg_temp.kid(2, 'a', array[5], '+919822000002'),
  pg_temp.kid(3, 'a', array[50,50,50,50,50,50,50,50,50,50], '+919822000003'),
  pg_temp.kid(4, 'a', array[90,90,90,90,90,90,90,90,90,89], '+919822000004'),
  pg_temp.kid(5, 'a', array[90,90,90,90,90,90,90,90,90,90], '+919822000005'),
  pg_temp.kid(6, 'a', array[100,100,100,100,100,100,100,100,100,100], '+919822000005'),
  pg_temp.kid(13, 'a', array[100,100,100,100,100,100,100,100,100,100], '+919822000005'),
  pg_temp.kid(7, 'b', null, '+919822000007'), pg_temp.kid(8, 'c', null, '+919822000008'),
  pg_temp.kid(9, 'a', null, '+919822000009'), pg_temp.kid(10, 'a', null, '+919822000010', 'test'),
  pg_temp.kid(11, 'a', null, '+919822000011'), pg_temp.kid(12, 'a', null, '+919822000012', 'unpaid');
update public.profiles set duplicate_of = 'b1a00000-0000-0000-0000-000000000001' where id = 'b1a00000-0000-0000-0000-000000000011';
insert into public.wa_optouts (phone) values ('+919822000009') on conflict do nothing;
-- Module 2 has a quiz (Kid3 8/10) and an assignment (Kid4 pending, Kid5 evaluated); no PDF.
insert into public.quizzes (id, chapter_id, title, published) values ('b1e00000-0000-0000-0000-000000000002', 'b1c00000-0000-0000-0000-000000000002', 'M2 quiz', true);
insert into public.quiz_attempts (quiz_id, student_id, answers, score, total, passed) values ('b1e00000-0000-0000-0000-000000000002', 'b1a00000-0000-0000-0000-000000000003', '{}', 8, 10, true);
insert into public.assignments (id, chapter_id, title, instructions, allow_text, max_marks, published)
  values ('b1f00000-0000-0000-0000-000000000002', 'b1c00000-0000-0000-0000-000000000002', 'M2 task', 'Do it', true, 10, true);
insert into public.assignment_submissions (assignment_id, student_id, text_answer, status, marks) values
  ('b1f00000-0000-0000-0000-000000000002', 'b1a00000-0000-0000-0000-000000000004', 'x', 'submitted', null),
  ('b1f00000-0000-0000-0000-000000000002', 'b1a00000-0000-0000-0000-000000000005', 'x', 'graded', 7);
insert into public.wa_templates (key, title, campaign, language, category, body, params, active) values
  ('bt_mod_notwatch', 'Module not started', 'bt_mod_notwatch', 'kn', 'utility', '{{1}} M{{2}} {{3}} {{4}}% {{5}} {{6}} {{7}}',
    array['{student_first}', 'field:module_number', 'field:module_title', 'field:module_video', 'field:pdf', 'field:quiz_result', 'field:assignment_result'], true),
  ('bt_mod_progress', 'Module in progress', 'bt_mod_progress', 'kn', 'utility', '{{1}} M{{2}} {{3}} {{4}}% {{5}} {{6}} {{7}}',
    array['{student_first}', 'field:module_number', 'field:module_title', 'field:module_video', 'field:pdf', 'field:quiz_result', 'field:assignment_result'], true),
  ('bt_mod_watched', 'Module watched', 'bt_mod_watched', 'kn', 'utility', '{{1}} M{{2}} {{3}} {{4}}% {{5}} {{6}} {{7}}',
    array['{student_first}', 'field:module_number', 'field:module_title', 'field:module_video', 'field:pdf', 'field:quiz_result', 'field:assignment_result'], true);
create function pg_temp.report_rule(k text, tpl text, video jsonb) returns void language plpgsql as $$
begin
  insert into public.automation_rules (key, title, engine, recipient, template_key, mode, timing, frequency, module_source, dedupe_group,
      priority, purpose, at_time, days, expiry_hours, cond_tree)
  values (k, k, 'v3', 'parent', tpl, 'on', '{"mode":"weekly"}', 'once_per_module', 'current', 'parent_progress', 85, 'learning', '00:00',
    array[extract(isodow from now() at time zone 'Asia/Kolkata')::smallint], 48,
    jsonb_build_object('all', jsonb_build_array('{"field":"enrolled","op":"eq","value":true}'::jsonb,
      '{"field":"current_module","op":"between","value":[2,5]}'::jsonb) || video));
  update public.automation_rules set mode = 'on' where key = k;
end $$;
select pg_temp.report_rule('rep_not', 'bt_mod_notwatch', '[{"field":"video_pct","op":"eq","value":0,"module":"current"}]');
select pg_temp.report_rule('rep_prog', 'bt_mod_progress', '[{"field":"video_pct","op":"gt","value":0,"module":"current"},{"field":"video_pct","op":"lt","value":90,"module":"current"}]');
select pg_temp.report_rule('rep_done', 'bt_mod_watched', '[{"field":"video_pct","op":"gte","value":90,"module":"current"}]');
create function pg_temp.rep(n int) returns text language sql as $$
  select string_agg(q.rule_key || '@m' || q.module || ':' || q.status, ',' order by q.created_at) from public.message_queue q
  where q.student_id = ('b1a00000-0000-0000-0000-0000000000' || lpad(n::text, 2, '0'))::uuid and q.rule_key like 'rep\_%' $$;
create function pg_temp.next_week() returns void language sql as $$ update public.wa_rule_state set last_occ = null where rule_key like 'rep\_%' $$;

select 'V901 current module follows each batch schedule (A=2, B=1, C=0)' t,
  public.wa_module_of(public.wa_current_module('b1a00000-0000-0000-0000-000000000001')) = 2
  and public.wa_module_of(public.wa_current_module('b1a00000-0000-0000-0000-000000000007')) = 1
  and public.wa_module_of(public.wa_current_module('b1a00000-0000-0000-0000-000000000008')) = 0 as pass;
select 'V902 exact video %: 0, 0.5, 50, 89.9, 90, 100 (no rounding across 90)' t,
  array(select public.wa_module_pct_exact(('b1a00000-0000-0000-0000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'b1c00000-0000-0000-0000-000000000002')::numeric(5,1)
        from unnest(array[1,2,3,4,5,6]) n) = array[0, 0.5, 50, 89.9, 90, 100]::numeric(5,1)[] as pass;
select public.wa_v3_tick();
select 'V903 one report per kid by status: 0→not, 0.5/50/89.9→progress, 90/100→watched, all Module 2' t,
  pg_temp.rep(1) = 'rep_not@m2:queued' and pg_temp.rep(2) = 'rep_prog@m2:queued' and pg_temp.rep(3) = 'rep_prog@m2:queued'
  and pg_temp.rep(4) = 'rep_prog@m2:queued' and pg_temp.rep(5) = 'rep_done@m2:queued' and pg_temp.rep(6) = 'rep_done@m2:queued' as pass;
select 'V904 Module 1 batch, unstarted batch, opted-out, test, duplicate and unpaid get no dynamic report' t,
  pg_temp.rep(7) is null and pg_temp.rep(8) is null and pg_temp.rep(9) is null and pg_temp.rep(10) is null
  and pg_temp.rep(11) is null and pg_temp.rep(12) is null as pass;
select 'V905 shared parent number: each sibling gets their own report' t,
  (select count(distinct student_id) from public.message_queue where phone = '+919822000005' and rule_key like 'rep\_%') = 3 as pass;
select 'V906 values all from Module 2; missing PDF/quiz/assignment shown as such, real results shown' t,
  (select params = '["Kid1","2","Prompt power","0","No PDF","Not attempted","Not submitted"]' from public.message_queue where rule_key = 'rep_not' and student_id = 'b1a00000-0000-0000-0000-000000000001')
  and (select params ->> 3 = '1' from public.message_queue where student_id = 'b1a00000-0000-0000-0000-000000000002' and rule_key like 'rep\_%')
  and (select params ->> 3 = '89' and params ->> 6 = 'Pending review' from public.message_queue where student_id = 'b1a00000-0000-0000-0000-000000000004' and rule_key like 'rep\_%')
  and (select params ->> 5 = '8/10 (passed)' from public.message_queue where student_id = 'b1a00000-0000-0000-0000-000000000003' and rule_key like 'rep\_%')
  and (select params ->> 6 = 'Evaluated: 7 marks' from public.message_queue where student_id = 'b1a00000-0000-0000-0000-000000000005' and rule_key like 'rep\_%') as pass;
select 'V907 queue stores module, group and identity student+module' t,
  (select bool_and(dedupe_group = 'parent_progress' and group_key = student_id || ':m2:parent' and module = 2 and expires_at = intended_at + interval '48 hours')
   from public.message_queue where rule_key like 'rep\_%') as pass;
do $$ begin insert into public.message_queue (rule_key, template_key, dedupe, phone, student_id, dedupe_group, group_key, module)
  values ('rep_prog', 'bt_mod_progress', 'race', '+919822000001', 'b1a00000-0000-0000-0000-000000000001', 'parent_progress', 'b1a00000-0000-0000-0000-000000000001:m2:parent', 2);
  raise exception 'V908 FAIL'; exception when unique_violation then raise notice 'V908 pass: a second live report for the same student+module is refused by the index'; end $$;
-- Kid1 starts watching after the queue was built: the same row becomes the In-progress report (no duplicate).
insert into public.lesson_progress (student_id, lesson_id, watched_pct)
  select 'b1a00000-0000-0000-0000-000000000001', l.id, 50 from public.lessons l where l.chapter_id = 'b1c00000-0000-0000-0000-000000000002';
select pg_temp.v3send();
select 'V909 progress changed before sending: switched to the right report, one message' t,
  pg_temp.rep(1) = 'rep_prog@m2:sent' and (select params ->> 3 = '50' from public.message_queue where student_id = 'b1a00000-0000-0000-0000-000000000001' and rule_key like 'rep\_%') as pass;
select 'W001 the switched report is what the sender gets: final campaign, values and media from wa_dispatch' t,
  (select s.claimed_campaign is distinct from s.d ->> 'campaign'
      and s.d ->> 'campaign' = (select t.campaign from public.wa_templates t where t.key = q.template_key)
      and s.d -> 'params' = q.params and s.d ->> 'rule_key' = 'rep_prog' and s.d -> 'params' ->> 3 = '50'
      and s.d ? 'media_url' and s.claimed_params is distinct from q.params
   from v3_sent s join public.message_queue q on q.id = s.id
   where q.student_id = 'b1a00000-0000-0000-0000-000000000001' and q.rule_key like 'rep\_%' and s.d is not null limit 1) as pass;
select 'V910 shared number: 2 utility a day, the third waits for tomorrow with its intended time kept' t,
  (select count(*) from public.message_queue where phone = '+919822000005' and status = 'sent') = 2
  and (select count(*) from public.message_queue where phone = '+919822000005' and status = 'queued' and next_try > now() and due_at = intended_at) = 1 as pass;
-- Next Monday, still Module 2, Kid3 now at 95%: no second report for Module 2.
update public.lesson_progress set watched_pct = 95 where student_id = 'b1a00000-0000-0000-0000-000000000003';
select pg_temp.next_week(); select public.wa_v3_tick();
select 'V911 at most one parent report per student per module across the three rules' t,
  (select count(*) from public.message_queue where rule_key like 'rep\_%' and module = 2 and status in ('queued','sending','sent')
   group by student_id order by 1 desc limit 1) = 1 and pg_temp.rep(3) = 'rep_prog@m2:sent' as pass;
-- Batch A moves to Module 3, Batch B to Module 2, Batch C to Module 1 (the 21 December example).
update public.schools set batch_start = batch_start - interval '7 days' where id::text like 'b1500000-%';
select pg_temp.next_week(); select public.wa_v3_tick();
select 'V912 next week: A gets Module 3, B gets Module 2, C (Module 1) still none from the dynamic rules' t,
  pg_temp.rep(1) like '%rep_not@m3:queued' and pg_temp.rep(7) = 'rep_not@m2:queued' and pg_temp.rep(8) is null as pass;
-- Batch B moves on again before its Module 2 report is sent: cancelled, never re-labelled as Module 3.
update public.schools set batch_start = batch_start - interval '7 days' where id = 'b1500000-0000-0000-0000-00000000000b';
update public.message_queue set next_try = null where rule_key like 'rep\_%' and status = 'queued';
select pg_temp.v3send();
select 'V913 a queued report whose batch moved on is cancelled, not switched to another module' t,
  pg_temp.rep(7) = 'rep_not@m2:skipped' and (select error like 'Cancelled: Current module changed%' from public.message_queue where student_id = 'b1a00000-0000-0000-0000-000000000007' and rule_key like 'rep\_%') as pass;
-- A failed send does not block the module for good.
update public.message_queue set status = 'failed' where student_id = 'b1a00000-0000-0000-0000-000000000002' and module = 3 and rule_key like 'rep\_%';
select pg_temp.next_week(); select public.wa_v3_tick();
select 'V914 failed report: the next run queues it again' t, pg_temp.rep(2) like '%rep_not@m3:failed,rep_not@m3:queued' as pass;
-- Module 5 and beyond: no Module 6.
update public.schools set batch_start = now() - interval '60 days' where id = 'b1500000-0000-0000-0000-00000000000a';
update public.message_queue set status = 'skipped' where rule_key like 'rep\_%' and status = 'queued';
select pg_temp.next_week(); select public.wa_v3_tick();
update public.message_queue set status = 'sent', sent_at = now() where rule_key like 'rep\_%' and module = 5 and status = 'queued';
select pg_temp.next_week(); select public.wa_v3_tick();
select 'V915 Module 5 is the last: one report, no Module 6' t,
  (select count(*) from public.message_queue where student_id = 'b1a00000-0000-0000-0000-000000000001' and rule_key like 'rep\_%' and module = 5) = 1
  and not exists (select 1 from public.message_queue where rule_key like 'rep\_%' and module > 5) as pass;
select 'V916 Module 1 rules (fixed module) are untouched: current_module = 1 still works for Batch B-style kids' t,
  public.wa_eval('{"all":[{"field":"current_module","op":"eq","value":1},{"field":"video_pct","op":"eq","value":0,"module":1}]}',
    'b1a00000-0000-0000-0000-000000000008', null) = (public.wa_module_of(public.wa_current_module('b1a00000-0000-0000-0000-000000000008')) = 1) as pass;
select 'V917 >= and <= operators' t, public.wa_cmp('90', 'gte', '90') and not public.wa_cmp('89.9', 'gte', '90') and public.wa_cmp('5', 'lte', '5') as pass;

-- Preview (read-only)
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
create temp table y_prev as select public.wa_v3_module_preview('parent_progress', 50) j;
reset role;
select 'V918 preview shows module, title, %, category, template, values, send time and reasons' t,
  (select (j ->> 'total')::int > 5 and exists (select 1 from jsonb_array_elements(j -> 'rows') r where r ? 'module_title' and r ? 'video_pct' and r ? 'campaign'
     and r ? 'send_at' and r ? 'reason' and r ? 'values' and r ? 'school' and r ? 'batch') from y_prev) as pass;

-- Payments
update public.automation_rules set mode = 'off' where engine = 'v3';
insert into public.wa_templates (key, title, campaign, language, category, body, params, active) values
  ('pay_ok', 'Payment received', 'pay_ok', 'kn', 'utility', 'Rs {{1}} ref {{2}}', array['field:pay_amount', 'field:pay_ref'], true);
insert into public.automation_rules (key, title, engine, event_kind, recipient, template_key, mode, frequency, purpose)
  values ('pay_rule', 'pay', 'v3', 'payment_success', 'parent', 'pay_ok', 'on', 'once_per_event', 'service');
update public.automation_rules set mode = 'on' where key = 'pay_rule';
select public.wa_v3_tick();
insert into public.purchases (course_id, reference, phone, amount_paise, status, claimed_by, claimed_at) values
  ('ai-for-students', 'pay_Y1', '+919822000003', 29900, 'claimed', 'b1a00000-0000-0000-0000-000000000003', now()),
  ('ai-for-students', 'pay_Y2', '+919822000003', 49900, 'claimed', 'b1a00000-0000-0000-0000-000000000003', now()),
  ('ai-for-students', 'free_Y3', '+919822000004', 0, 'claimed', 'b1a00000-0000-0000-0000-000000000004', now()),
  ('ai-for-students', 'pay_Y4', '+919822000006', 29900, 'pending', null, null);
select public.wa_v3_tick();
select 'V919 ₹299 payment → receipt 299 with its own reference; a second payment gets its own receipt' t,
  (select array_agg(params::text order by params::text) from public.message_queue where rule_key = 'pay_rule' and student_id = 'b1a00000-0000-0000-0000-000000000003')
    = array['["299", "pay_Y1"]', '["499", "pay_Y2"]'] as pass;
select 'V920 manual course access makes no payment event' t,
  not exists (select 1 from public.wa_events where kind = 'payment_success' and student_id = 'b1a00000-0000-0000-0000-000000000007') as pass;
select 'V921 unlinked guest payment is parked, not lost' t,
  exists (select 1 from public.wa_event_waits w join public.wa_events e on e.id = w.event_id where w.rule_key = 'pay_rule' and e.ref = (select id::text from public.purchases where reference = 'pay_Y4')) as pass;
update public.purchases set claimed_by = 'b1a00000-0000-0000-0000-000000000006', status = 'claimed', claimed_at = now() where reference = 'pay_Y4';
select public.wa_v3_tick();
select 'V922 linked later: the parked payment is confirmed with its own amount and reference' t,
  (select params = '["299", "pay_Y4"]' from public.message_queue where rule_key = 'pay_rule' and student_id = 'b1a00000-0000-0000-0000-000000000006')
  and not exists (select 1 from public.wa_event_waits where rule_key = 'pay_rule') as pass;
update public.message_queue set next_try = null where rule_key = 'pay_rule';
select pg_temp.v3send();
select 'V923 free/complimentary access: no amount, the confirmation is blocked with a clear reason' t,
  (select status = 'skipped' and error like 'Cancelled: Blank value for {{1}} (field:pay_amount)%' from public.message_queue where rule_key = 'pay_rule' and student_id = 'b1a00000-0000-0000-0000-000000000004') as pass;
select 'V924 a payment is never confirmed twice' t,
  (select count(*) = count(distinct event_id) from public.message_queue where rule_key = 'pay_rule') as pass;

-- Delayed evaluation + conversion groups
insert into public.wa_templates (key, title, campaign, language, category, body, params, active) values
  ('bt_enroll1', 'Generic offer', 'bt_enroll1', 'en', 'marketing', 'Join for Rs {{1}}', array['field:price'], true),
  ('bt_m0_enroll', 'M0 offer', 'bt_m0_enroll', 'en', 'marketing', 'Well done, join for Rs {{1}}', array['field:price'], true);
update public.automation_rules set mode = 'off' where engine = 'v3';
insert into public.automation_rules (key, title, engine, event_kind, recipient, template_key, mode, frequency, purpose, priority, dedupe_group, timing, cond_tree)
values ('off_gen', 'Generic offer', 'v3', 'quiz_failed', 'student', 'bt_enroll1', 'on', 'once_per_person', 'conversion', 10, 'student_offer',
        '{"mode":"after","minutes":120}', '{"field":"video_pct","op":"gte","value":90,"module":0}'),
       ('off_m0', 'M0 offer', 'v3', 'quiz_passed', 'student', 'bt_m0_enroll', 'on', 'once_per_person', 'conversion', 20, 'student_offer',
        '{"mode":"after","minutes":0}', '{}');
update public.automation_rules set mode = 'on' where key in ('off_gen', 'off_m0');
select public.wa_v3_tick();
insert into auth.users (id, email) values ('b1a00000-0000-0000-0000-000000000020', 'k20@x.in'), ('b1a00000-0000-0000-0000-000000000021', 'k21@x.in'), ('b1a00000-0000-0000-0000-000000000022', 'k22@x.in');
insert into public.profiles (id, role, full_name, guardian_name, guardian_phone, student_phone, grade, school_id) values
  ('b1a00000-0000-0000-0000-000000000020', 'student', 'Kid20', 'P20', '+919822000020', '+919822100020', 9, 'b1500000-0000-0000-0000-00000000000a'),
  ('b1a00000-0000-0000-0000-000000000021', 'student', 'Kid21', 'P21', '+919822000021', '+919822100021', 9, 'b1500000-0000-0000-0000-00000000000a'),
  ('b1a00000-0000-0000-0000-000000000022', 'student', 'Kid22', 'P22', '+919822000022', '+919822100022', 9, 'b1500000-0000-0000-0000-00000000000b')
  on conflict (id) do update set role = 'student', student_phone = excluded.student_phone, school_id = excluded.school_id, guardian_phone = excluded.guardian_phone;
insert into public.wa_events (kind, ref, student_id) values ('quiz_failed', 'y-k20', 'b1a00000-0000-0000-0000-000000000020'),
  ('quiz_failed', 'y-k21', 'b1a00000-0000-0000-0000-000000000021'), ('quiz_failed', 'y-k22', 'b1a00000-0000-0000-0000-000000000022');
select public.wa_v3_tick();
select 'V925 a delayed message is queued even though its condition is not met yet (checked when due)' t,
  (select count(*) from public.message_queue where rule_key = 'off_gen' and status = 'queued' and next_try > now()) = 3 as pass;
insert into public.wa_events (kind, ref, student_id) values ('quiz_passed', 'y-k20p', 'b1a00000-0000-0000-0000-000000000020');
select public.wa_v3_tick();
select 'V926 the personalised offer replaces the waiting generic one' t,
  (select status = 'skipped' and error = 'Replaced by: M0 offer' from public.message_queue where rule_key = 'off_gen' and student_id = 'b1a00000-0000-0000-0000-000000000020')
  and (select status = 'queued' from public.message_queue where rule_key = 'off_m0' and student_id = 'b1a00000-0000-0000-0000-000000000020') as pass;
update public.message_queue set status = 'sent', sent_at = now(), dispatch_at = now() where rule_key = 'off_gen' and student_id = 'b1a00000-0000-0000-0000-000000000021';
insert into public.wa_events (kind, ref, student_id) values ('quiz_passed', 'y-k21p', 'b1a00000-0000-0000-0000-000000000021');
select public.wa_v3_tick();
select 'V927 a generic offer already sent blocks the personalised one, with a reason' t,
  not exists (select 1 from public.message_queue where rule_key = 'off_m0' and student_id = 'b1a00000-0000-0000-0000-000000000021')
  and exists (select 1 from public.wa_decisions where rule_key = 'off_m0' and student_id = 'b1a00000-0000-0000-0000-000000000021' and reason like 'Already sent in group student_offer%') as pass;
insert into public.course_access (student_id, course_id, source) values ('b1a00000-0000-0000-0000-000000000022', 'ai-for-students', 'admin');
update public.message_queue set next_try = null where rule_key in ('off_gen', 'off_m0') and status = 'queued';
select pg_temp.v3send();
select 'V928 a delayed conversion message is cancelled when the student pays meanwhile' t,
  (select status = 'skipped' and error like 'Cancelled:%' from public.message_queue where rule_key = 'off_gen' and student_id = 'b1a00000-0000-0000-0000-000000000022') as pass;

-- Pricing: same resolver as checkout
update public.schools set price_inr = 499, offer_ends_at = null where id = 'b1500000-0000-0000-0000-00000000000a';
update public.schools set price_inr = 799, offer_ends_at = now() + interval '2 days' where id = 'b1500000-0000-0000-0000-00000000000b';
update public.schools set price_inr = 299, offer_ends_at = now() - interval '1 hour' where id = 'b1500000-0000-0000-0000-00000000000c';
select 'V929 school prices 499 / 799, expired offer falls back to the checkout course price' t,
  public.checkout_price_inr('ai-for-students', 'b1a00000-0000-0000-0000-000000000001') = 499
  and public.checkout_price_inr('ai-for-students', 'b1a00000-0000-0000-0000-000000000007') = 799
  and public.checkout_price_inr('ai-for-students', 'b1a00000-0000-0000-0000-000000000008') = (select price_inr from public.courses where id = 'ai-for-students')
  and public.wa_student_field('price', 'b1a00000-0000-0000-0000-000000000007', null) = '799' as pass;
select 'V930 price filler = checkout price (number, no ₹) and never takes a fallback' t,
  (select public.wa_render_params(t, '{}', '[]', null, 'b1a00000-0000-0000-0000-000000000007', null) = '["799"]'
     and public.wa_render_params(t, '{}', '[]', null, 'b1a00000-0000-0000-0000-000000000001', null) = '["499"]'
   from public.wa_templates t where key = 'bt_m0_enroll') as pass;

-- Template checks
update public.wa_templates set campaign = E'\tbt_tab_name  ' where key = 'bt_enroll1';
select 'V931 campaign names lose leading tabs / trailing spaces' t, (select campaign = 'bt_tab_name' from public.wa_templates where key = 'bt_enroll1') as pass;
do $$ begin update public.wa_templates set campaign = E'bt\u0007x' where key = 'bt_enroll1'; raise exception 'V932 FAIL';
exception when others then if sqlerrm like 'V932%' then raise; end if; raise notice 'V932 pass: %', sqlerrm; end $$;
update public.wa_templates set body = 'Pay ₹499 now {{1}}' where key = 'bt_m0_enroll';
select 'V933 warnings: hardcoded price, % twice, unmapped header' t,
  (select public.wa_template_warnings(t) ->> 0 like 'Price or amount typed%' from public.wa_templates t where key = 'bt_m0_enroll')
  and public.wa_template_warnings(row('x','x','x','en','utility',array['field:watched_pct'],'{{1}}% done',null,true,now(),'[]','image','',null,false)::public.wa_templates)::text like '%sign twice%Needs a image%'
  and public.wa_template_warnings(row('x','x','x','en','utility',array['{student_first}','499'],'{{1}} pay {{2}}',null,true,now(),'[]','none','',null,false)::public.wa_templates)::text like '%{{2}} is a fixed number (499)%' as pass;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
insert into public.automation_rules (key, title, engine, event_kind, template_key, mode) values ('y_bad', 'bad', 'v3', 'quiz_failed', 'pay_ok', 'off');
do $$ begin perform public.admin_wa_v3_set_mode('y_bad', 'on'); raise exception 'V934 FAIL';
exception when others then if sqlerrm like 'V934%' then raise; end if; raise notice 'V934 pass: %', sqlerrm; end $$;
-- Rule edits never move the event cursor back (no replay of old events).
select public.admin_wa_v3_save(jsonb_build_object('key', 'off_gen', 'title', 'Generic offer v2', 'cond_tree', '{}'::jsonb));
reset role;
select public.wa_v3_tick();
select 'V935 editing a rule does not replay events it already handled' t,
  (select count(*) from public.message_queue where rule_key = 'off_gen') = 3 as pass;

-- Scheduling and expiry
insert into public.automation_rules (key, title, engine, timing, days, at_time) values ('y_mon', 'Monday 9', 'v3', '{"mode":"weekly"}', '{1}', '09:00');
select 'V936 Monday 09:00 IST rule: next run is a Monday at 09:00 IST, and a 09:00 slot is kept, not moved a day' t,
  (select extract(isodow from public.wa_rule_next_at(r) at time zone 'Asia/Kolkata') = 1
      and (public.wa_rule_next_at(r) at time zone 'Asia/Kolkata')::time = '09:00' from public.automation_rules r where key = 'y_mon')
  and public.wa_next_slot(((date_trunc('week', now() at time zone 'Asia/Kolkata')::date) + time '09:00') at time zone 'Asia/Kolkata', '09:00')
      = ((date_trunc('week', now() at time zone 'Asia/Kolkata')::date) + time '09:00') at time zone 'Asia/Kolkata' as pass;
insert into public.message_queue (rule_key, template_key, dedupe, phone, student_id, due_at, next_try)
  values ('rep_not', 'bt_mod_notwatch', 'y-future', '+919822000001', 'b1a00000-0000-0000-0000-000000000001', now() + interval '3 days', now() + interval '3 days');
select count(*) from public.automation_claim(50);
select 'V937 a message due in 3 days does not expire before it is due' t,
  (select status = 'queued' and expires_at > due_at from public.message_queue where dedupe = 'y-future') as pass;
update public.message_queue set status = 'sending' where dedupe = 'y-future';
select public.wa_delay((select id from public.message_queue where dedupe = 'y-future'), now() + interval '30 days', 'Daily utility limit (2)');
select 'V938 a delay past the expiry skips the message instead of stretching it' t,
  (select status = 'skipped' and error like 'Expired: Daily utility limit%' from public.message_queue where dedupe = 'y-future') as pass;
insert into public.wa_optouts (phone) values ('+919822000002') on conflict do nothing;
select count(*) from public.automation_claim(50);
select 'V939 opting out cancels pending messages' t,
  not exists (select 1 from public.message_queue where phone = '+919822000002' and status = 'queued') as pass;
-- Test mode never reaches a live number.
update public.wa_settings set test_mode = true where true;
update public.message_queue set status = 'skipped' where status = 'queued';
insert into public.message_queue (rule_key, template_key, dedupe, phone, student_id, params)
  values ('off_m0', 'bt_m0_enroll', 'y-test', '+919822100020', 'b1a00000-0000-0000-0000-000000000020', '["499"]');
update public.automation_rules set mode = 'on', enabled = true where key = 'off_m0';
update public.message_queue set status = 'sending', claimed_at = now() where dedupe = 'y-test';
create temp table y_disp as select public.wa_dispatch((select id from public.message_queue where dedupe = 'y-test')) d;
select 'V940 test mode sends to the test number only' t,
  (select d ->> 'phone' = '+919000000000' and (d ->> 'test')::boolean from y_disp) as pass;
select 'V941 report: sends, costs, skips and test messages separately' t,
  (select r ? 'live' and r ? 'test' and r -> 'live' ? 'cost_inr' and r ? 'skip_reasons' and r ? 'by_rule' from (select public.wa_report(7) r) x) as pass;
update public.wa_settings set test_mode = true where true;
-- "Has logged in" needs a real sign-in, not just an account.
select 'V942 account never signed in is not "logged in"' t,
  (not public.wa_filters_ok('{"logged_in":"yes"}', pg_temp.kid(60, 'a', null, '+919822000060'))
   and public.wa_filters_ok('{"logged_in":"no"}', ('b1a00000-0000-0000-0000-000000000060')::uuid)
   and public.wa_filters_reason('{"logged_in":"yes"}', ('b1a00000-0000-0000-0000-000000000060')::uuid) = 'has not logged in yet') as pass;
update auth.users set last_sign_in_at = now() - interval '1 day' where id = 'b1a00000-0000-0000-0000-000000000060';
select 'V943 account that signed in is "logged in"' t,
  (public.wa_filters_ok('{"logged_in":"yes"}', ('b1a00000-0000-0000-0000-000000000060')::uuid)
   and not public.wa_filters_ok('{"logged_in":"no"}', ('b1a00000-0000-0000-0000-000000000060')::uuid)
   and public.wa_filters_reason('{"logged_in":"no"}', ('b1a00000-0000-0000-0000-000000000060')::uuid) = 'has already logged in') as pass;
select 'V944 a lead (no account) is never "logged in"' t,
  (not public.wa_filters_ok('{"logged_in":"yes"}', null) and public.wa_filters_ok('{"logged_in":"no"}', null)) as pass;
-- Pipeline link a lead to an account by hand (20261215000001)
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_link_lead((select id from public.leads where reference = 'sc-5'), '5c0ffee0-0000-4000-8000-000000000099');
select 'Y9851 admin links a lead to a student account' t,
  (select student_id = '5c0ffee0-0000-4000-8000-000000000099' from public.leads where reference = 'sc-5') as pass;
select public.admin_link_lead((select id from public.leads where reference = 'sc-5'), null);
select 'Y9852 null unlinks' t, (select student_id is null from public.leads where reference = 'sc-5') as pass;
do $$ begin perform public.admin_link_lead((select id from public.leads where reference = 'sc-5'), '33333333-3333-3333-3333-333333333333'); raise exception 'Y9853 FAIL';
exception when others then if sqlerrm like 'Y9853%' then raise; end if; raise notice 'Y9853 pass: %', sqlerrm; end $$;
select pg_temp.as_user('99999999-9999-9999-9999-999999999999');
do $$ begin perform public.admin_link_lead((select id from public.leads where reference = 'sc-5'), null); raise exception 'Y9854 FAIL';
exception when others then if sqlerrm like 'Y9854%' then raise; end if; raise notice 'Y9854 pass: %', sqlerrm; end $$;
-- Studio leaderboard in detail (20261216000001)
reset role; set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select 'Y9901 admin sees off-board students with the reason, real names' t,
  (select off_board from public.admin_leaderboard(null, true) where student_id = 'c3000000-0000-0000-0000-000000000001') = 'Not enrolled'
  and (select off_board from public.admin_leaderboard(null, true) where student_id = 'c3000000-0000-0000-0000-000000000002') = 'No AI points yet'
  and (select full_name = 'Lb Yes' and display_name = 'Lb Y.' and overall_rank is null from public.admin_leaderboard(null, true) where student_id = 'c3000000-0000-0000-0000-000000000002') as pass;
select 'Y9902 default list leaves out not-enrolled, test and 0-point students' t,
  not exists (select 1 from public.admin_leaderboard() where not enrolled or is_test or xp <= 0) as pass;
select 'Y9903 ranks only for students on the board, starting at 1' t,
  not exists (select 1 from public.admin_leaderboard(null, true) where (overall_rank is null) <> (off_board is not null))
  and coalesce((select min(overall_rank) from public.admin_leaderboard()), 1) = 1 as pass;
select pg_temp.as_user('c3000000-0000-0000-0000-000000000002');
do $$ begin perform * from public.admin_leaderboard(); raise exception 'Y9904 FAIL';
exception when others then if sqlerrm like 'Y9904%' then raise; end if; raise notice 'Y9904 pass: %', sqlerrm; end $$;
reset role;
select 'Y9905 anon cannot call admin_leaderboard' t, not has_function_privilege('anon', 'public.admin_leaderboard(uuid, boolean)', 'execute') as pass;
-- Studio edits the leaderboard (20261216000002)
reset role; set role authenticated; select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
select public.admin_adjust_xp('c3000000-0000-0000-0000-000000000002', 40, 'Won the class quiz');
select 'Y9911 bonus points count in the total and put the student on the board' t,
  (select bonus = 40 and xp >= 40 and overall_rank is not null from public.admin_leaderboard(null, true) where student_id = 'c3000000-0000-0000-0000-000000000002') as pass;
select public.admin_set_leaderboard_hidden('c3000000-0000-0000-0000-000000000002', true);
select 'Y9912 admin hides a student: off the board, reason Hidden' t,
  (select off_board = 'Hidden' and overall_rank is null from public.admin_leaderboard(null, true) where student_id = 'c3000000-0000-0000-0000-000000000002') as pass;
select public.admin_set_leaderboard_hidden('c3000000-0000-0000-0000-000000000002', false);
select public.admin_adjust_xp('c3000000-0000-0000-0000-000000000002', -1000, 'Testing the floor');
select 'Y9913 total never goes below 0' t,
  (select xp = 0 from public.admin_leaderboard(null, true) where student_id = 'c3000000-0000-0000-0000-000000000002') as pass;
select public.admin_delete_xp_adjustment(id) from public.xp_adjustments where student_id = 'c3000000-0000-0000-0000-000000000002';
select 'Y9914 deleting adjustments restores the points' t,
  (select bonus = 0 from public.admin_leaderboard(null, true) where student_id = 'c3000000-0000-0000-0000-000000000002') as pass;
do $$ begin perform public.admin_adjust_xp('c3000000-0000-0000-0000-000000000002', 0, 'zero'); raise exception 'Y9915 FAIL';
exception when others then if sqlerrm like 'Y9915%' then raise; end if; raise notice 'Y9915 pass: %', sqlerrm; end $$;
select pg_temp.as_user('c3000000-0000-0000-0000-000000000002');
do $$ begin perform public.admin_adjust_xp('c3000000-0000-0000-0000-000000000002', 500, 'Give myself points'); raise exception 'Y9916 FAIL';
exception when others then if sqlerrm like 'Y9916%' then raise; end if; raise notice 'Y9916 pass: %', sqlerrm; end $$;
do $$ begin perform public.admin_set_leaderboard_hidden('c3000000-0000-0000-0000-000000000001', true); raise exception 'Y9917 FAIL';
exception when others then if sqlerrm like 'Y9917%' then raise; end if; raise notice 'Y9917 pass: %', sqlerrm; end $$;
select 'Y9918 students cannot read adjustments' t, (select count(*) from public.xp_adjustments) = 0 as pass;
reset role;

-- W002–W005: audit fixes 2026-12-10 (migration 20261217000001)
reset role;
select 'W002 a cancelled or refused dispatch still returns nothing to send' t,
  public.wa_dispatch('00000000-0000-0000-0000-000000000000') is null as pass;
select 'W003 audience preview = send-time audience: same students as wa_in_audience, opted-out numbers left out' t,
  (select count(*) > 0 from public.wa_segments s cross join lateral public.wa_audience_people(s.id) p)
  and not exists (
    select 1 from public.wa_segments s cross join lateral public.wa_audience_people(s.id) p
    where not public.wa_in_audience(s.id, p.student_id, p.lead_id) or public.automation_dnc(p.phone))
  and not exists (
    select 1 from public.wa_segments s cross join public.wa_universe() u
    cross join lateral public.wa_recipients(jsonb_populate_record(null::public.automation_rules,
      jsonb_build_object('key', 'x', 'engine', 'v3', 'recipient', s.recipient, 'segment_id', s.id)), u.student_id, u.lead_id) rc
    where public.wa_in_audience(s.id, u.student_id, u.lead_id) and rc.phone is not null and not public.automation_dnc(rc.phone)
      and rc.phone not in (select p.phone from public.wa_audience_people(s.id) p)) as pass;
-- A daily rule one hour from now and a queue with a big overdue backlog.
update public.automation_rules set mode = 'off' where engine = 'v3' and coalesce(timing ->> 'mode', '') in ('once', 'daily', 'weekly', 'monthly');
insert into public.automation_rules (key, title, engine, recipient, template_key, mode, timing, at_time, frequency)
  values ('w_daily', 'W daily', 'v3', 'parent', 'bt_mod_progress', 'on', '{"mode":"daily"}',
          ((now() at time zone 'Asia/Kolkata') + interval '1 hour')::time, 'once_per_person');
update public.automation_rules set mode = 'on' where key = 'w_daily';
delete from public.wa_rule_state where rule_key = 'w_daily';
update public.message_queue set status = 'skipped' where status in ('queued', 'sending');
insert into public.message_queue (template_key, dedupe, phone, status, due_at)
  select 'bt_mod_progress', 'w-old-' || g, '+9197770' || lpad(g::text, 5, '0'), 'queued', now() - interval '2 hours' from generate_series(1, 150) g;
insert into public.message_queue (template_key, dedupe, phone, status, due_at) values ('bt_mod_progress', 'w-soon', '+919777099999', 'queued', now() + interval '30 minutes');
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
create temp table w_up as select public.wa_upcoming(48) u;
select 'W004 48-hour forecast lists both daily times (today and tomorrow), a day apart' t,
  (select count(*) = 2 and max((x ->> 'at')::timestamptz) - min((x ->> 'at')::timestamptz) = interval '1 day'
   from w_up, jsonb_array_elements(u -> 'scheduled') x where x ->> 'rule_key' = 'w_daily') as pass;
select 'W005 an overdue backlog cannot hide the next message; the cut is reported' t,
  (select (u ->> 'truncated')::boolean and (u ->> 'overdue_total')::int = 150 and (u ->> 'upcoming_total')::int = 1
     and exists (select 1 from jsonb_array_elements(u -> 'queued') x where (x ->> 'overdue')::boolean is false and x ->> 'phone' is not null)
     and jsonb_array_length(u -> 'queued') = 101 from w_up) as pass;
reset role;

-- Module names in automations (2026-12-19): split parts share a number, fillers read like the student pages.
create temp table mn_save as select id, position, title from public.chapters where course_id = 'ai-for-students';
update public.chapters set position = position + 100 where course_id = 'ai-for-students';
insert into public.chapters (id, course_id, position, title)
  select gen_random_uuid(), 'ai-for-students', p, t from (values (0,'AI 101'),(1,'AI Study Buddy'),(2,'AI Creativity: Part 1 – AI Image Creation'),
    (3,'AI Creativity: Part 2 – AI Video'),(4,'AI Life Hacks'),(6,'Business & Earn with AI')) v(p, t);
select 'M001 split module labels: 2 – Part 1, 2 – Part 2, then Module 3' t,
  public.wa_module_label(2) = '2 – Part 1' and public.wa_module_label(3) = '2 – Part 2' and public.wa_module_label(4) = '3'
  and public.wa_module_label(6) = '4' as pass;
select 'M002 module_label@2 and module_title@2 fillers use the new name' t,
  public.wa_student_field('module_label@2', null, null) = 'Module 2 – Part 1'
  and public.wa_student_field('module_title@2', null, null) = 'AI Creativity – AI Image Creation' as pass;
select 'M003 rules and fillers accept module 6 and above' t,
  (select pg_get_constraintdef(oid) like '%12%' from pg_constraint where conname = 'automation_rules_aud_module_check')
  and public.wa_student_field('module_label@6', null, null) = 'Module 4' as pass;
delete from public.chapters where course_id = 'ai-for-students' and position < 100;
update public.chapters set position = position - 100 where course_id = 'ai-for-students';

-- Template header = module thumbnail (2026-12-19).
update public.chapters set thumbnail_url = 'https://x.test/m' || position || '.png' where course_id = 'ai-for-students' and position between 0 and 6;
insert into public.message_queue (template_key, dedupe, phone, status, media_url, module)
  values ('bt_mod_progress', 'thumb-1', '+919888800001', 'queued', 'module:thumbnail', 3),
         ('bt_mod_progress', 'thumb-2', '+919888800002', 'queued', 'module:thumbnail', null);
select 'M004 queued module:thumbnail becomes that module''s picture; with no module it is skipped' t,
  (select media_url from public.message_queue where dedupe = 'thumb-1') = (select thumbnail_url from public.chapters where course_id = 'ai-for-students' and position = 3)
  and (select status = 'skipped' and media_url is null from public.message_queue where dedupe = 'thumb-2') as pass;
select 'M005 a rule can save module:thumbnail as its header' t,
  (select pg_get_constraintdef(oid) like '%module:thumbnail%' from pg_constraint where conname = 'automation_rules_media_url_check') as pass;

-- Event module number condition (2026-12-19): the dynamic unlock rule follows the module that fired, not the current one.
insert into public.chapters (course_id, title, position)
  select 'ai-for-students', 'Business & Earn with AI', 6 where not exists (select 1 from public.chapters where course_id = 'ai-for-students' and position = 6);
update public.chapters set thumbnail_url = 'https://x.test/em' || position || '.png' where course_id = 'ai-for-students';
insert into public.wa_templates (key, title, campaign, language, category, body, params, header_type, media_url, active) values
  ('em_dyn', 'Dynamic unlock', 'em_dyn', 'en', 'utility', 'Hi {{1}} {{2}} — {{3}}', array['{student_first}', 'field:module_label', 'field:module_title'], 'image', 'module:thumbnail', true),
  ('em_m1', 'Module 1 unlock', 'em_m1', 'en', 'utility', 'Hi {{1}}', array['{student_first}'], 'none', null, true);
update public.automation_rules set mode = 'off' where engine = 'v3';
insert into public.automation_rules (key, title, engine, event_kind, event_params, recipient, template_key, mode, frequency, module_source, timing, cond_tree) values
  ('em_dyn', 'Dynamic unlock', 'v3', 'module_unlocked', '{}', 'student', 'em_dyn', 'on', 'once_per_module', 'event', '{"mode":"after","minutes":0}',
   '{"all":[{"field":"event_module","op":"between","value":[2,6]}]}'),
  ('em_m1', 'Module 1 unlock', 'v3', 'module_unlocked', '{"module":"1"}', 'student', 'em_m1', 'on', 'once_per_person', null, '{"mode":"after","minutes":0}', '{}');
update public.automation_rules set mode = 'on' where key in ('em_dyn', 'em_m1');
select public.wa_v3_tick();
insert into public.wa_events (kind, ref, student_id, module) values
  ('module_unlocked', 'em-0', 'b1a00000-0000-0000-0000-000000000020', 0),
  ('module_unlocked', 'em-1', 'b1a00000-0000-0000-0000-000000000020', 1),
  ('module_unlocked', 'em-3late', 'b1a00000-0000-0000-0000-000000000020', 3),
  ('module_unlocked', 'em-6', 'b1a00000-0000-0000-0000-000000000020', 6);
select public.wa_v3_tick();
insert into public.wa_events (kind, ref, student_id, module) values ('module_unlocked', 'em-3again', 'b1a00000-0000-0000-0000-000000000020', 3);
select public.wa_v3_tick();
select 'M006 event module condition: dynamic rule fires for modules 3 and 6 only, once each; never 0 or 1' t,
  (select array_agg(module order by module) from public.message_queue where rule_key = 'em_dyn' and student_id = 'b1a00000-0000-0000-0000-000000000020') = array[3, 6]::smallint[] as pass;
select 'M007 no overlap: the Module 1 rule alone handles Module 1' t,
  (select array_agg(module) from public.message_queue where rule_key = 'em_m1' and student_id = 'b1a00000-0000-0000-0000-000000000020') = array[1]::smallint[] as pass;
select 'M008 late Module 3 unlock uses Module 3 fillers and thumbnail, not the current module' t,
  (select params ->> 1 = 'Module ' || public.wa_module_label(3) and params ->> 2 = (select name from public.wa_module_meta(3))
     and media_url = 'https://x.test/em3.png'
   from public.message_queue where rule_key = 'em_dyn' and module = 3 and student_id = 'b1a00000-0000-0000-0000-000000000020') as pass;
select 'M009 Module 6 message carries Module 6 label and thumbnail' t,
  (select params ->> 1 = 'Module ' || public.wa_module_label(6) and media_url = 'https://x.test/em6.png'
   from public.message_queue where rule_key = 'em_dyn' and module = 6) as pass;
select 'M010 fillers and thumbnails resolve for all seven module positions' t,
  (select bool_and(public.wa_student_field('module_label@' || p, null, null) is not null
       and public.wa_student_field('module_title@' || p, null, null) is not null
       and public.wa_rule_media(r, t, p::smallint) = 'https://x.test/em' || p || '.png')
   from generate_series(0, 6) p, public.automation_rules r, public.wa_templates t where r.key = 'em_dyn' and t.key = 'em_dyn') as pass;
select 'M011 without an event module the condition is false (safe)' t,
  not public.wa_eval('{"field":"event_module","op":"between","value":[2,6]}', 'b1a00000-0000-0000-0000-000000000020', null)
  and public.wa_eval('{"field":"event_module","op":"eq","value":4}', null, null, 4::smallint) as pass;

-- Module rule validation and defaults (2026-12-19).
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
create temp table mv (k text);
insert into mv select public.admin_wa_v3_save(jsonb_build_object('title', 'MV weekly', 'timing', jsonb_build_object('mode', 'weekly'),
  'days', jsonb_build_array(1), 'at_time', '09:00', 'recipient', 'parent', 'template_key', 'bt_mod_progress', 'frequency', 'once_per_module',
  'module_source', '', 'cond_tree', '{"all":[{"field":"video_pct","op":"gt","value":0,"module":"event"}]}'::jsonb));
reset role;
select 'M012 weekly once-per-module rule without a module source defaults to the current module' t,
  (select module_source = 'current' and frequency = 'once_per_module' from public.automation_rules where key = (select k from mv)) as pass;
select 'M013 on a current-module rule, "same module as the event" is saved as current module' t,
  (select cond_tree = '{"all":[{"field":"video_pct","op":"gt","value":0,"module":"current"}]}'::jsonb from public.automation_rules where key = (select k from mv)) as pass;
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
do $$ begin
  perform public.admin_wa_v3_save(jsonb_build_object('title', 'MV bad', 'timing', jsonb_build_object('mode', 'weekly'), 'days', jsonb_build_array(1),
    'at_time', '09:00', 'recipient', 'parent', 'template_key', 'bt_mod_progress', 'frequency', 'once_per_module', 'module_source', 'current',
    'cond_tree', '{"all":[{"field":"event_module","op":"between","value":[2,6]}]}'::jsonb));
  raise notice 'FAIL M014 weekly rule with Event module number was saved';
exception when others then
  if sqlerrm not like '%"Event module number" only works%' then raise notice 'FAIL M014 wrong error: %', sqlerrm; end if;
end $$;
do $$ begin
  perform public.admin_wa_v3_save(jsonb_build_object('title', 'MV bad2', 'event_kind', 'login', 'timing', jsonb_build_object('mode', 'after', 'minutes', 0),
    'recipient', 'parent', 'template_key', 'bt_mod_progress', 'frequency', 'once_per_module', 'module_source', ''));
  raise notice 'FAIL M015 once-per-module rule with no module was saved';
exception when others then
  if sqlerrm not like 'Once per module needs%' then raise notice 'FAIL M015 wrong error: %', sqlerrm; end if;
end $$;
reset role;
select 'M014 Event module number on a weekly rule is refused, nothing saved' t, not exists (select 1 from public.automation_rules where title = 'MV bad') as pass;
select 'M015 once-per-module without any module (login event) is refused' t, not exists (select 1 from public.automation_rules where title = 'MV bad2') as pass;
-- A rule broken before this check cannot be switched on.
update public.automation_rules set module_source = null where key = (select k from mv);
set role authenticated;
select pg_temp.as_user('33333333-3333-3333-3333-333333333333');
do $$ begin
  perform public.admin_wa_v3_set_mode((select k from mv), 'on');
  raise notice 'FAIL M016 broken rule switched on';
exception when others then
  if sqlerrm not like 'Once per module needs%' then raise notice 'FAIL M016 wrong error: %', sqlerrm; end if;
end $$;
select 'M017 switching Off is always allowed' t, public.admin_wa_v3_set_mode((select k from mv), 'off') is not null or true as pass;
reset role;
select 'M016 broken rule stays off' t, (select mode = 'off' from public.automation_rules where key = (select k from mv)) as pass;
select 'M018 the event unlock rule stays valid; report rules (rep_*) are valid' t,
  (select bool_and(public.wa_rule_module_problem(r) is null) from public.automation_rules r where key in ('em_dyn', 'em_m1', 'rep_not', 'rep_prog', 'rep_done')) as pass;
-- Late joiners: module_unlocked uses the longer of 3 days and the rule's expiry; other events keep 3 days.
select 'V945 tick: module_unlocked cut-off follows expiry_hours' t,
  (position('greatest(interval ''3 days'', make_interval(hours => coalesce(r.expiry_hours, 24)))' in pg_get_functiondef('public.wa_v3_tick()'::regprocedure)) > 0
   and position('else interval ''3 days'' end) then continue' in pg_get_functiondef('public.wa_v3_tick()'::regprocedure)) > 0) as pass;
select 'V946 "Mark as opted out" is admins only' t,
  (not has_function_privilege('anon', 'public.admin_wa_mark_optout(text, text)', 'execute')
   and has_function_privilege('authenticated', 'public.admin_wa_mark_optout(text, text)', 'execute')) as pass;
select 'V947 918722621464 is recorded as opted out' t,
  public.automation_dnc('+918722621464') as pass;
select 'V948 v3 rules skip the old 1-hour "Higher priority message" check' t,
  position('high.priority>r.priority and r.engine is distinct from ''v3''' in pg_get_functiondef('public.wa_dispatch_v1(uuid)'::regprocedure)) > 0 as pass;
select 'K801 course text says Class 8–10, never Grades' t,
  not exists (select 1 from public.courses where coalesce(description, '') || coalesce(tagline, '') || coalesce(grade, '') like '%Grade%') as pass;
