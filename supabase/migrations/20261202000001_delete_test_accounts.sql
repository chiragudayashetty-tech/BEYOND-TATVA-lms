-- Studio: delete test accounts (one, or all at once) so the sign-up flow can be re-tested from a clean slate.
-- Only accounts marked is_test, role student, never the caller. Same cascade as admin_delete_student
-- (access, progress, answers, quiz attempts, submissions, plans, sessions, class places); payments stay,
-- leads stay. Returns the deleted ids so the server action can remove each student's upload folder.
create or replace function public.admin_delete_test_accounts(p_student uuid default null, p_confirm text default null)
returns uuid[]
language plpgsql security definer set search_path = '' as $$
declare
  v_ids uuid[];
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = 'insufficient_privilege'; end if;
  if p_student is null and coalesce(upper(trim(p_confirm)), '') <> 'DELETE' then
    raise exception 'Type DELETE to confirm';
  end if;
  select coalesce(array_agg(p.id), '{}') into v_ids from public.profiles p
  where p.is_test and p.role = 'student' and p.id <> (select auth.uid())
    and (p_student is null or p.id = p_student);
  if p_student is not null and cardinality(v_ids) = 0 then raise exception 'Not a test account'; end if;
  delete from auth.users where id = any(v_ids);
  insert into public.data_deletions (student_id, deleted_by, files_removed)
  select id, (select auth.uid()), 0 from unnest(v_ids) id;
  return v_ids;
end;
$$;
revoke execute on function public.admin_delete_test_accounts(uuid, text) from public, anon;
grant execute on function public.admin_delete_test_accounts(uuid, text) to authenticated;
