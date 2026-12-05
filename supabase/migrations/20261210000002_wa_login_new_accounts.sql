-- New accounts: Supabase signs the person in *before* the app creates their student profile, so the sign-in
-- trigger (20261210000001) saw no student and fired nothing. When a student profile is created for someone who
-- has already signed in, fire their login_first now. Also catch up students who signed up in the last day.
create function public.wa_on_profile_login() returns trigger language plpgsql security definer set search_path = '' as $$
declare at timestamptz;
begin
  if new.role <> 'student' then return null; end if;
  select u.last_sign_in_at into at from auth.users u where u.id = new.id;
  if at is not null then
    perform public.wa_event('login_first', new.id::text, new.id, null, null, null, greatest(at, new.created_at));
  end if;
  return null;
exception when others then
  return null;   -- never block a sign-up because of WhatsApp bookkeeping
end $$;
revoke all on function public.wa_on_profile_login() from public, anon, authenticated;
create trigger wa_on_profile_login after insert on public.profiles for each row execute function public.wa_on_profile_login();

select public.wa_event('login_first', p.id::text, p.id, null, null, null, greatest(u.last_sign_in_at, p.created_at))
from public.profiles p join auth.users u on u.id = p.id
where p.role = 'student' and not p.is_test and p.duplicate_of is null and u.last_sign_in_at is not null
  and p.created_at > now() - interval '1 day'
  and not exists (select 1 from public.wa_events e where e.kind = 'login_first' and e.ref = p.id::text);
