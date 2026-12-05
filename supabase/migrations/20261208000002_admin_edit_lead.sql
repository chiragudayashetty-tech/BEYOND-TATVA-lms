-- Studio → Pipeline → lead: an admin fixes a lead's details and moves a mismatched child to the right school.
-- admin_edit_lead(lead, student, parent, class, section, school id | typed school name, move account)
--   • Lead: student/parent name, class, section, school are set as given (blank clears). Marked
--     updated_source = 'studio' so the change is the Studio's.
--   • p_school (a real LMS school) wins over p_school_name; the lead keeps that school's name.
--   • p_move_account and a linked student account: the account moves too (school_id, or typed
--     school_name with no school_id), class when 8–10, and class enrollments at any other school are
--     removed so the old school's teachers no longer see the child.
create or replace function public.admin_edit_lead(
  p_lead uuid, p_student_name text, p_parent_name text, p_grade smallint, p_section text,
  p_school uuid default null, p_school_name text default null, p_move_account boolean default true
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  l public.leads;
  v_school text;
  v_moved boolean := false;
  v_unenrolled int := 0;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  select * into l from public.leads where id = p_lead;
  if not found then raise exception 'Lead not found'; end if;
  if p_grade is not null and p_grade not between 1 and 12 then raise exception 'Class must be 1 to 12'; end if;
  if p_school is not null then
    select name into v_school from public.schools where id = p_school;
    if v_school is null then raise exception 'School not found'; end if;
  else
    v_school := nullif(left(trim(coalesce(p_school_name, '')), 120), '');
  end if;

  update public.leads set
    student_name = nullif(left(trim(coalesce(p_student_name, '')), 80), ''),
    parent_name  = nullif(left(trim(coalesce(p_parent_name, '')), 80), ''),
    grade        = p_grade,
    section      = nullif(upper(left(trim(coalesce(p_section, '')), 10)), ''),
    school_name  = left(v_school, 120),
    updated_source = 'studio'
  where id = p_lead;

  if coalesce(p_move_account, false) and l.student_id is not null then
    update public.profiles set
      school_id   = p_school,
      school_name = case when p_school is null then v_school end,
      grade       = case when p_grade between 8 and 10 then p_grade else grade end
    where id = l.student_id and role = 'student';
    v_moved := found;
    if v_moved then
      delete from public.enrollments e using public.classes c
      where e.class_id = c.id and e.student_id = l.student_id and c.school_id is distinct from p_school;
      get diagnostics v_unenrolled = row_count;
    end if;
  end if;
  return jsonb_build_object('school', v_school, 'account_moved', v_moved, 'classes_left', v_unenrolled);
end;
$$;
revoke execute on function public.admin_edit_lead(uuid, text, text, smallint, text, uuid, text, boolean) from public, anon;
grant execute on function public.admin_edit_lead(uuid, text, text, smallint, text, uuid, text, boolean) to authenticated;
