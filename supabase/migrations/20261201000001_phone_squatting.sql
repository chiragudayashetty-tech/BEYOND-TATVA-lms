-- Security audit 2026-12-01: phone squatting. A phone typed into a profile was linked to the login as
-- "confirmed" (/api/auth/phone-account, accounts before 16 Nov) or set at password sign-up, and a confirmed
-- login phone unlocks a waiting /pay purchase. Now:
--   • phone-account marks a linked phone app_metadata.phone_unproven until a WhatsApp code proves it;
--   • password sign-up no longer puts the mobile on the login (kept as user_metadata.signup_phone);
--   • _verified_match and claim_purchases ignore unproven login phones (a proven email still works);
--   • email_for_phone (forgot password by mobile) also finds signup_phone, so that still works.

create or replace function public._verified_match(p_email text, p_phone text) returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare v uuid; n int;
begin
  if p_email is not null then
    select count(*), min(p.id::text)::uuid into n, v from public.profiles p join auth.users u on u.id = p.id
    where p.role = 'student' and lower(u.email) = p_email and u.email_confirmed_at is not null
      and not coalesce((u.raw_app_meta_data ->> 'password_unverified')::boolean, false);
    if n = 1 then return v; end if;
  end if;
  if p_phone is not null then
    select count(*), min(p.id::text)::uuid into n, v from public.profiles p join auth.users u on u.id = p.id
    where p.role = 'student' and public.normalize_phone(u.phone) = p_phone and u.phone_confirmed_at is not null
      and not coalesce((u.raw_app_meta_data ->> 'password_unverified')::boolean, false)
      and not coalesce((u.raw_app_meta_data ->> 'phone_unproven')::boolean, false);
    if n = 1 then return v; end if;
  end if;
  return null;
end;
$$;
revoke execute on function public._verified_match from public, anon, authenticated;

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

create or replace function public.email_for_phone(p_phone text) returns text
language sql stable security definer set search_path = '' as $$
  select u.email from auth.users u
  where public.normalize_phone(p_phone) is not null and u.email is not null
    and public.normalize_phone(p_phone) in (public.normalize_phone(u.phone), public.normalize_phone(u.raw_user_meta_data ->> 'signup_phone'))
  order by (public.normalize_phone(u.phone) = public.normalize_phone(p_phone)) desc nulls last, u.created_at limit 1;
$$;
revoke execute on function public.email_for_phone(text) from public, anon, authenticated;
grant execute on function public.email_for_phone(text) to service_role;
