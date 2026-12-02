-- WhatsApp Studio v2, templates (Chirag 2026-12-02): the owner builds every template himself.
--   • wa_student_field gains: school_rank, overall_rank, overall_watched, quiz_status, school_batch_name.
--     (Same wrap pattern as 20261130000001: the old function becomes the fallback.)
--   • wa_filler_catalog(): the list of fillers Studio offers for {{1}}..{{n}}. Keys are the exact tokens
--     wa_render_params understands ({student_first}, field:watched, ...). Admins only.
--   • admin_delete_template(key): deletes a template. Refused while a rule still uses it; past send history is kept
--     (message_queue.template_key becomes null).

alter function public.wa_student_field(text, uuid, uuid) rename to wa_student_field_v2;

create function public.wa_student_field(k text, uid uuid, ch uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare v text; my_school uuid; my_xp int; m public.chapters;
begin
  if uid is null then return null; end if;
  case k
  when 'school_rank', 'overall_rank' then
    select p.school_id into my_school from public.profiles p where p.id = uid;
    if not exists (select 1 from public.course_access where student_id = uid) then return null; end if;
    if k = 'school_rank' and my_school is null then return null; end if;
    my_xp := coalesce((public.student_xp(uid) ->> 'total')::int, 0);
    select (1 + count(*))::text into v from public.profiles peer
    where peer.role = 'student' and not peer.is_test and peer.duplicate_of is null and peer.id <> uid
      and exists (select 1 from public.course_access ca where ca.student_id = peer.id)
      and (k = 'overall_rank' or peer.school_id = my_school)
      and coalesce((public.student_xp(peer.id) ->> 'total')::int, 0) > my_xp;
  when 'overall_watched' then
    select coalesce(round(avg(public.journey_module_pct(uid, c.id))), 0)::int::text || '%' into v
    from public.chapters c
    where c.course_id = 'ai-for-students' and c.position between 0 and 5 and public.chapter_release_for(c.id, uid) <= now();
  when 'quiz_status' then
    select * into m from public.chapters where id = coalesce(ch, public.wa_current_module(uid));
    if m.id is null then return null; end if;
    if not exists (select 1 from public.quizzes q where q.chapter_id = m.id and q.published) then v := 'no quiz';
    elsif exists (select 1 from public.quiz_attempts a join public.quizzes q on q.id = a.quiz_id
                  where q.chapter_id = m.id and a.student_id = uid and a.passed) then v := 'passed';
    elsif exists (select 1 from public.quiz_attempts a join public.quizzes q on q.id = a.quiz_id
                  where q.chapter_id = m.id and a.student_id = uid) then v := 'tried, not passed yet';
    else v := 'not started';
    end if;
  when 'school_batch_name' then
    select sc.name || coalesce(' – Class ' || p.grade, '') into v
    from public.profiles p left join public.schools sc on sc.id = p.school_id where p.id = uid;
  else v := public.wa_student_field_v2(k, uid, ch);
  end case;
  return v;
end $$;
revoke all on function public.wa_student_field(text, uuid, uuid), public.wa_student_field_v2(text, uuid, uuid) from public, anon, authenticated;

create function public.wa_filler_catalog() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  return jsonb_build_array(
    jsonb_build_object('key', '{student_name}',         'label', 'Student full name',              'example', 'Asha Rao'),
    jsonb_build_object('key', '{student_first}',        'label', 'Student first name',             'example', 'Asha'),
    jsonb_build_object('key', '{parent_name}',          'label', 'Parent name',                    'example', 'Ravi'),
    jsonb_build_object('key', '{school}',               'label', 'School',                         'example', 'SVVN School'),
    jsonb_build_object('key', '{grade}',                'label', 'Class',                          'example', '8'),
    jsonb_build_object('key', 'field:school_batch_name','label', 'Batch (school + class)',          'example', 'SVVN School – Class 8'),
    jsonb_build_object('key', 'field:batch_start',      'label', 'Batch start date',               'example', 'Sun 06 Dec'),
    jsonb_build_object('key', 'field:module_label',     'label', 'Current module (number + name)', 'example', 'Module 2: Prompting'),
    jsonb_build_object('key', 'field:module_title',     'label', 'Current module name',            'example', 'Prompting'),
    jsonb_build_object('key', 'field:next_title',       'label', 'Next module name',               'example', 'AI Art'),
    jsonb_build_object('key', 'field:next_date',        'label', 'Next module date',               'example', 'Sun 13 Dec'),
    jsonb_build_object('key', 'field:watched',          'label', 'Watch % (current module)',       'example', '64%'),
    jsonb_build_object('key', 'field:overall_watched',  'label', 'Watch % (whole course so far)',  'example', '72%'),
    jsonb_build_object('key', 'field:modules_done',     'label', 'Modules completed',              'example', '2 of 6'),
    jsonb_build_object('key', 'field:m0',               'label', 'Module 0 status line',           'example', 'Module 0 watched. Take the quiz.'),
    jsonb_build_object('key', 'field:quiz_status',      'label', 'Quiz status (current module)',   'example', 'not started'),
    jsonb_build_object('key', 'field:quizzes',          'label', 'Quizzes passed',                 'example', '3'),
    jsonb_build_object('key', 'field:pending',          'label', 'What is pending',                'example', 'Module 2 quiz and assignment'),
    jsonb_build_object('key', 'field:assignments',      'label', 'Assignments submitted',          'example', '2'),
    jsonb_build_object('key', 'field:points',           'label', 'AI points',                      'example', '340'),
    jsonb_build_object('key', 'field:school_rank',      'label', 'Rank in school',                 'example', '3'),
    jsonb_build_object('key', 'field:overall_rank',     'label', 'Rank overall',                   'example', '12'),
    jsonb_build_object('key', 'field:days',             'label', 'Days since joining',             'example', '9'),
    jsonb_build_object('key', 'field:login',            'label', 'Login (email or phone)',         'example', 'asha@gmail.com'),
    jsonb_build_object('key', 'field:link',             'label', 'Course link',                    'example', 'https://learn.beyondtatva.in/course')
  );
end $$;
revoke execute on function public.wa_filler_catalog() from public, anon;
grant execute on function public.wa_filler_catalog() to authenticated;

create function public.admin_delete_template(p_key text) returns void
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  select count(*) into n from public.automation_rules where template_key = p_key;
  if n > 0 then raise exception 'Template in use by % rule(s). Change or delete those rules first.', n; end if;
  delete from public.wa_templates where key = p_key;
end $$;
revoke execute on function public.admin_delete_template(text) from public, anon;
grant execute on function public.admin_delete_template(text) to authenticated;
