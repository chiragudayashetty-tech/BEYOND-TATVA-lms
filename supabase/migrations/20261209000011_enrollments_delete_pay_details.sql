-- Studio → Enrollments (Payment reconciliation folded in):
--   1. purchases.pay_details: where the money came from (Razorpay method, UPI ID, payer phone/email, bank,
--      card network/last 4, wallet, bank reference). Admin-only like the rest of purchases. Filled by the
--      payment routes and by a Studio "fetch details" button for older payments.
--   2. admin_delete_purchase: removes an enrollment and the course access it gave (test rows, mistakes).
--      No refund: refunds stay on the Refund button.
--   3. claim_purchases: an enrollment YOU add (source manual) also unlocks on the parent's phone in the
--      student's profile, not only the login phone/email. Website payments keep the old rule (suggest only).
alter table public.purchases add column pay_details jsonb;

create or replace function public.admin_delete_purchase(p_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare v public.purchases;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  select * into v from public.purchases where id = p_id;
  if not found then raise exception 'Enrollment not found'; end if;
  delete from public.course_access where reference = v.reference and source = 'payment'
    and (v.claimed_by is null or student_id = v.claimed_by);
  delete from public.purchases where id = p_id;
  return case when v.status = 'claimed' then 'access_removed' else 'deleted' end;
end;
$$;
revoke execute on function public.admin_delete_purchase(uuid) from public, anon;
grant execute on function public.admin_delete_purchase(uuid) to authenticated;

create or replace function public.claim_purchases() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_email text;
  v_phone text;
  v_parent text;
  v_unverified boolean;
  r record;
  n int := 0;
begin
  if v_uid is null then return 0; end if;
  select case when u.email_confirmed_at is not null then lower(u.email) end,
         case when u.phone_confirmed_at is not null
                and not coalesce((u.raw_app_meta_data ->> 'phone_unproven')::boolean, false)
              then public.normalize_phone(u.phone) end,
         p.guardian_phone,
         coalesce((u.raw_app_meta_data ->> 'password_unverified')::boolean, false)
    into v_email, v_phone, v_parent, v_unverified
  from auth.users u join public.profiles p on p.id = u.id
  where u.id = v_uid and p.role = 'student';
  if not found then return 0; end if;

  -- Typed at password sign-up, never proven: suggest to Studio, never unlock.
  if v_unverified then
    update public.purchases set suggested_student = v_uid, suggested_at = now()
    where status = 'pending' and suggested_student is null
      and ((v_email is not null and email = v_email) or (v_phone is not null and phone = v_phone)
           or (v_parent is not null and phone = v_parent));
    return 0;
  end if;

  -- Verified email or login phone: unlock.
  for r in
    select id, case when email = v_email then 'email' else 'phone' end as how
    from public.purchases
    where status = 'pending'
      and ((v_email is not null and email = v_email) or (v_phone is not null and phone = v_phone))
    order by (email = v_email) desc nulls last, created_at
    for update skip locked
  loop
    exit when exists (select 1 from public.course_access a join public.purchases p on p.id = r.id
                      where a.student_id = v_uid and a.course_id = p.course_id);
    perform public._grant_purchase(r.id, v_uid, r.how);
    n := n + 1;
  end loop;

  -- Added by an admin (manual) on the parent's phone: unlock.
  if v_parent is not null then
    for r in
      select id from public.purchases
      where status = 'pending' and source = 'manual' and phone = v_parent
      order by created_at
      for update skip locked
    loop
      exit when exists (select 1 from public.course_access a join public.purchases p on p.id = r.id
                        where a.student_id = v_uid and a.course_id = p.course_id);
      perform public._grant_purchase(r.id, v_uid, 'parent_phone');
      n := n + 1;
    end loop;
  end if;

  -- Parent phone only: leave a suggestion for Studio (first student to match keeps it).
  if v_parent is not null then
    update public.purchases set suggested_student = v_uid, suggested_at = now()
    where status = 'pending' and phone = v_parent and suggested_student is null;
  end if;
  return n;
end;
$$;
revoke execute on function public.claim_purchases() from public, anon;
grant execute on function public.claim_purchases() to authenticated;
