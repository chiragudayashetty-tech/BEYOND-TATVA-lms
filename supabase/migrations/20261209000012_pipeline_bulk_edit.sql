-- Studio → Pipeline: change any field on the ticked rows in one go.
-- admin_bulk_edit_leads(p_items, p_changes)
--   p_items: [{lead, student}] as the Pipeline rows carry them. A signed-in student with no lead gets one
--            (source 'studio', on the parent's phone) so it can carry a status, school, next date.
--   p_changes (only the keys given change):
--     outcome     open | won | lost | dnc   → status Open / Enrolled / Closed, or do-not-contact
--                 (won is a sales label only; it never gives course access)
--     status      any text (the sheet's status column)
--     school_id   uuid of an LMS school, or school_name (typed) · move_account true: accounts move too
--     grade       1–12 · section · next_step · next_date (yyyy-mm-dd, "" clears)
-- Returns {leads: rows changed, created: leads made for students, accounts: accounts moved, skipped}.
create or replace function public.admin_bulk_edit_leads(p_items jsonb, p_changes jsonb, p_course text default 'ai-for-students')
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  it jsonb;
  v_lead uuid; v_student uuid;
  p public.profiles;
  c jsonb := coalesce(p_changes, '{}');
  v_school_id uuid; v_school text; v_has_school boolean := c ? 'school_id' or c ? 'school_name';
  v_outcome text := c ->> 'outcome';
  v_grade smallint;
  n_leads int := 0; n_new int := 0; n_acc int := 0; n_skip int := 0;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then raise exception 'Nothing selected'; end if;
  if jsonb_array_length(p_items) > 2000 then raise exception 'Pick at most 2000 rows'; end if;
  if v_outcome is not null and v_outcome not in ('open', 'won', 'lost', 'dnc') then raise exception 'Unknown status'; end if;
  if c ? 'grade' and nullif(c ->> 'grade', '') is not null then
    v_grade := (c ->> 'grade')::smallint;
    if v_grade not between 1 and 12 then raise exception 'Class must be 1 to 12'; end if;
  end if;
  if nullif(c ->> 'school_id', '') is not null then
    v_school_id := (c ->> 'school_id')::uuid;
    select name into v_school from public.schools where id = v_school_id;
    if v_school is null then raise exception 'School not found'; end if;
  elsif v_has_school then
    v_school := nullif(left(trim(coalesce(c ->> 'school_name', '')), 120), '');
  end if;

  for it in select * from jsonb_array_elements(p_items) loop
    v_lead := nullif(it ->> 'lead', '')::uuid;
    v_student := nullif(it ->> 'student', '')::uuid;
    if v_lead is null and v_student is not null then
      select l.id into v_lead from public.leads l where l.student_id = v_student and l.course_id = p_course order by l.created_at limit 1;
      if v_lead is null then
        select * into p from public.profiles where id = v_student and role = 'student';
        if p.id is null or public.normalize_phone(p.guardian_phone) is null then n_skip := n_skip + 1; continue; end if;
        insert into public.leads (course_id, reference, phone, parent_name, student_name, grade, school_name, source, student_id, updated_source)
        values (p_course, 'studio-' || v_student, public.normalize_phone(p.guardian_phone), left(p.guardian_name, 80), left(p.full_name, 80),
                case when p.grade between 1 and 12 then p.grade end,
                left(coalesce((select s.name from public.schools s where s.id = p.school_id), p.school_name), 120), 'studio', v_student, 'studio')
        on conflict (reference) do update set student_id = excluded.student_id
        returning id into v_lead;
        n_new := n_new + 1;
      end if;
    end if;
    if v_lead is null then n_skip := n_skip + 1; continue; end if;

    update public.leads l set
      status = case v_outcome when 'open' then 'Open' when 'won' then 'Enrolled' when 'lost' then 'Closed'
                 else case when c ? 'status' then nullif(left(trim(c ->> 'status'), 80), '') else l.status end end,
      do_not_contact = case v_outcome when 'dnc' then true when 'open' then false else l.do_not_contact end,
      school_name = case when v_has_school then v_school else l.school_name end,
      grade = case when c ? 'grade' then v_grade else l.grade end,
      section = case when c ? 'section' then nullif(upper(left(trim(c ->> 'section'), 10)), '') else l.section end,
      next_step = case when c ? 'next_step' then nullif(left(trim(c ->> 'next_step'), 200), '') else l.next_step end,
      next_date = case when c ? 'next_date' then nullif(c ->> 'next_date', '')::date else l.next_date end,
      updated_source = 'studio'
    where l.id = v_lead
    returning l.student_id into v_student;
    if not found then n_skip := n_skip + 1; continue; end if;
    n_leads := n_leads + 1;

    if v_has_school and coalesce((c ->> 'move_account')::boolean, false) and v_student is not null then
      update public.profiles set school_id = v_school_id, school_name = case when v_school_id is null then v_school end,
        grade = case when v_grade between 8 and 10 then v_grade else grade end
      where id = v_student and role = 'student';
      if found then
        n_acc := n_acc + 1;
        delete from public.enrollments e using public.classes cl
        where e.class_id = cl.id and e.student_id = v_student and cl.school_id is distinct from v_school_id;
      end if;
    end if;
  end loop;
  return jsonb_build_object('leads', n_leads, 'created', n_new, 'accounts', n_acc, 'skipped', n_skip);
end;
$$;
revoke execute on function public.admin_bulk_edit_leads(jsonb, jsonb, text) from public, anon;
grant execute on function public.admin_bulk_edit_leads(jsonb, jsonb, text) to authenticated;
