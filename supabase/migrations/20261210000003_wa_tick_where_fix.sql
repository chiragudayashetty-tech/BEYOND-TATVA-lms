-- Fix: the v3 engine never ran on live. Supabase's API (PostgREST, with pg_safeupdate) refuses an UPDATE or DELETE
-- without a WHERE clause. wa_v3_tick and admin_wa_v3_settings each update the one-row wa_settings table with
-- no WHERE, so every tick since 2026-12-05 14:31 UTC failed with "UPDATE requires a WHERE clause". The error
-- was only a warning, so nothing showed it. This adds "where true", and records engine errors so they are visible.

alter table public.wa_settings
  add column last_tick_error text,
  add column last_tick_error_at timestamptz;

do $$
declare d text;
begin
  d := pg_get_functiondef('public.wa_v3_tick'::regproc);
  if position('last_sweep = today;' in d) = 0 then raise exception 'wa_v3_tick: pattern not found'; end if;
  execute replace(d, 'last_sweep = today;', 'last_sweep = today where true;');

  d := pg_get_functiondef('public.admin_wa_v3_settings(jsonb)'::regprocedure);
  if position('callback_status = coalesce(nullif(p ->> ''callback_status'', ''''), callback_status);' in d) = 0 then
    raise exception 'admin_wa_v3_settings: pattern not found';
  end if;
  execute replace(d, 'callback_status = coalesce(nullif(p ->> ''callback_status'', ''''), callback_status);',
                     'callback_status = coalesce(nullif(p ->> ''callback_status'', ''''), callback_status) where true;');
end $$;

-- The engine still must never stop the older rules from sending, but its error is now stored (and the API
-- route reports it to Sentry) instead of disappearing into the database log.
create or replace function public.automation_custom_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  n := public.automation_custom_tick_v3();
  begin
    n := n + public.wa_v3_tick();
    update public.wa_settings set last_tick_error = null, last_tick_error_at = null where last_tick_error is not null;
  exception when others then
    raise warning 'wa_v3_tick failed: %', sqlerrm;
    update public.wa_settings set last_tick_error = left(sqlerrm, 500), last_tick_error_at = now() where true;
  end;
  return n;
end $$;
revoke all on function public.automation_custom_tick() from public, anon, authenticated;
grant execute on function public.automation_custom_tick() to service_role;
