-- WhatsApp v3: "First login" and "Came back (login)" events never fired: they listened to activity_sessions,
-- which the app does not write. Supabase Auth sets auth.users.last_sign_in_at on every sign-in (OTP, Google,
-- password), so the events now come from there. First sign-in → login_first; later ones → login (max once a day).
create function public.wa_on_sign_in() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.last_sign_in_at is null or new.last_sign_in_at is not distinct from old.last_sign_in_at then return null; end if;
  if not exists (select 1 from public.profiles p where p.id = new.id and p.role = 'student') then return null; end if;
  if old.last_sign_in_at is null and not exists (select 1 from public.wa_events e where e.kind = 'login_first' and e.ref = new.id::text) then
    perform public.wa_event('login_first', new.id::text, new.id, null, null, null, new.last_sign_in_at);
  else
    perform public.wa_event('login', new.id || ':' || ((new.last_sign_in_at at time zone 'Asia/Kolkata')::date), new.id, null, null, null,
      new.last_sign_in_at);
  end if;
  return null;
exception when others then
  return null;   -- never block a sign-in because of WhatsApp bookkeeping
end $$;
revoke all on function public.wa_on_sign_in() from public, anon, authenticated;
create trigger wa_on_sign_in after update of last_sign_in_at on auth.users
  for each row execute function public.wa_on_sign_in();
