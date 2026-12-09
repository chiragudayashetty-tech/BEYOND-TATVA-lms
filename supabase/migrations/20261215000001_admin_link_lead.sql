-- Pipeline → "Link to account": tie a lead to the exact student account by hand, for when the phone on the
-- lead form doesn't match the account (a typo, or the other parent's number). Without the link the pipeline
-- shows the child twice (the paid account and the "Enrolled" lead). p_student null unlinks.
create or replace function public.admin_link_lead(p_lead uuid, p_student uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  if p_student is not null and not exists (select 1 from public.profiles where id = p_student and role = 'student') then
    raise exception 'Not a student account';
  end if;
  update public.leads set student_id = p_student, updated_source = 'studio' where id = p_lead;
  if not found then raise exception 'Lead not found'; end if;
end;
$$;
revoke execute on function public.admin_link_lead(uuid, uuid) from public, anon;
grant execute on function public.admin_link_lead(uuid, uuid) to authenticated;
