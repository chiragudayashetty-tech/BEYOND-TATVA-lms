-- WhatsApp hardening (Chirag "build 1-3", 2026-12-06):
-- 1. The sender is also started from inside Supabase (pg_cron + pg_net, every 5 minutes), so it no longer depends
--    only on the Google Apps Script timer. Both can run: automation_claim locks rows, so nothing is sent twice.
--    Needs one Vault secret, added by Chirag: name automations_run_key = the SHEETS_SYNC_SECRET value.
-- 2. wa_health(): problems that would otherwise fail quietly (shown on the WhatsApp page, reported to Sentry hourly).
-- 3. New-rule safety limit: a rule switched on less than a day ago sends to at most new_rule_cap people (default 20)
--    until an admin raises the limit, so a wrong audience can't message everyone at once.

alter table public.wa_settings
  add column new_rule_cap smallint not null default 20 check (new_rule_cap between 0 and 10000),
  add column last_health_at timestamptz;

-- ── 1. Sender ping from Supabase ─────────────────────────────────────────────
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron')
     and exists (select 1 from pg_available_extensions where name = 'pg_net') then
    create extension if not exists pg_net;
    create extension if not exists pg_cron;
  end if;
end $$;

create or replace function public.wa_cron_ping() returns void
language plpgsql security definer set search_path = '' as $$
declare k text;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'automations_run_key';
  if k is null then return; end if;   -- not set up yet: the Apps Script timer still runs the sender
  perform net.http_post(
    url := 'https://learn.beyondtatva.in/api/automations/run',
    headers := jsonb_build_object('content-type', 'application/json', 'x-sheets-key', k),
    body := '{}'::jsonb,
    timeout_milliseconds := 120000);
exception when others then
  raise warning 'wa_cron_ping failed: %', sqlerrm;
end $$;
revoke all on function public.wa_cron_ping() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-sender';
    perform cron.schedule('wa-sender', '*/5 * * * *', 'select public.wa_cron_ping()');
  end if;
end $$;

-- ── 2. Health check ─────────────────────────────────────────────────────────
-- Internal (no caller check): used by wa_health (admins) and wa_health_due (the sender, service role).
create or replace function public.wa_health_list() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare s public.wa_settings; out jsonb := '[]'; r record; f int; t int;
begin
  select * into s from public.wa_settings;
  if s.last_tick_error is not null then
    out := out || jsonb_build_object('level', 'error', 'text', 'The automation engine failed: ' || s.last_tick_error);
  end if;
  if s.test_mode and s.test_phone is null then
    out := out || jsonb_build_object('level', 'error', 'text', 'Test mode is on but no test number is saved, so nothing can be sent.');
  end if;
  for r in select a.key, a.title, a.template_key, a.event_kind, a.enabled_at from public.automation_rules a
           where a.engine = 'v3' and a.mode <> 'off' and a.archived_at is null loop
    if r.template_key is null or (public.wa_template_for(r.template_key, 'en') is null and public.wa_template_for(r.template_key, 'kn') is null) then
      out := out || jsonb_build_object('level', 'error', 'rule', r.key,
        'text', 'Rule "' || r.title || '" has no template that can be sent (tick "Can be sent" in Templates).');
    end if;
    if r.event_kind is not null and exists (select 1 from public.wa_events e where e.kind = r.event_kind
         and e.created_at > greatest(now() - interval '24 hours', coalesce(r.enabled_at, now())) and e.created_at < now() - interval '15 minutes')
       and not exists (select 1 from public.wa_decisions d where d.rule_key = r.key and d.at > now() - interval '24 hours')
       and not exists (select 1 from public.message_queue q where q.rule_key = r.key and q.created_at > now() - interval '24 hours') then
      out := out || jsonb_build_object('level', 'warning', 'rule', r.key,
        'text', 'Rule "' || r.title || '" had matching events in the last day but did nothing.');
    end if;
    if s.new_rule_cap > 0 and r.enabled_at > now() - interval '24 hours'
       and (select count(*) from public.message_queue q where q.rule_key = r.key and not q.test_send
            and q.status in ('queued', 'sending', 'sent') and q.created_at >= r.enabled_at) >= s.new_rule_cap then
      out := out || jsonb_build_object('level', 'warning', 'rule', r.key,
        'text', 'Rule "' || r.title || '" hit the new-rule safety limit (' || s.new_rule_cap || '). Raise it in Settings if that many is expected.');
    end if;
  end loop;
  select count(*) filter (where status = 'failed'), count(*) filter (where status in ('sent', 'failed')) into f, t
    from public.message_queue where not test_send and coalesce(sent_at, created_at) > now() - interval '24 hours';
  if t >= 10 and f * 10 > t then
    out := out || jsonb_build_object('level', 'warning', 'text', f || ' of ' || t || ' messages failed in the last day.');
  end if;
  if (select count(*) from public.message_queue where status = 'queued' and coalesce(next_try, due_at, created_at) < now() - interval '2 hours'
      and ((now() at time zone 'Asia/Kolkata')::time between '10:00' and '20:30')) > 0 then
    out := out || jsonb_build_object('level', 'warning', 'text', 'Some messages have been waiting over 2 hours during sending hours. Is the sender running?');
  end if;
  return out;
end $$;
revoke all on function public.wa_health_list() from public, anon, authenticated;

create or replace function public.wa_health() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  return public.wa_health_list();
end $$;
revoke all on function public.wa_health() from public, anon;
grant execute on function public.wa_health() to authenticated;

-- Hourly: the run route reports these to Sentry (one issue per problem).
create or replace function public.wa_health_due() returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.wa_settings where last_health_at > now() - interval '1 hour') then return '[]'; end if;
  update public.wa_settings set last_health_at = now() where true;
  return public.wa_health_list();
end $$;
revoke all on function public.wa_health_due() from public, anon, authenticated;
grant execute on function public.wa_health_due() to service_role;

-- ── 3. New-rule safety limit ────────────────────────────────────────────────
do $$
declare d text;
begin
  d := pg_get_functiondef('public.wa_rule_block'::regproc);
  if position(E'  return null;\nend' in d) = 0 then raise exception 'wa_rule_block: pattern not found'; end if;
  execute replace(d, E'  return null;\nend', E'  if p_rule.enabled_at > now() - interval ''24 hours'' and exists (select 1 from public.wa_settings s where s.new_rule_cap > 0
      and (select count(*) from public.message_queue q where q.rule_key = p_rule.key and q.id is distinct from p_queue
           and not q.test_send and q.status in (''queued'', ''sending'', ''sent'') and q.created_at >= p_rule.enabled_at) >= s.new_rule_cap) then
    return ''New rule safety limit reached ('' || (select new_rule_cap from public.wa_settings) || '' in its first day)''; end if;
  return null;
end');

  d := pg_get_functiondef('public.admin_wa_v3_settings(jsonb)'::regprocedure);
  if position('callback_status) where true;' in d) = 0 then raise exception 'admin_wa_v3_settings: pattern not found'; end if;
  execute replace(replace(d, 'callback_status) where true;',
    E'callback_status),\n    new_rule_cap = coalesce((p ->> ''new_rule_cap'')::smallint, new_rule_cap) where true;'),
    E'  update public.wa_settings set',
    E'  if p ? ''new_rule_cap'' and coalesce((p ->> ''new_rule_cap'')::int, -1) not between 0 and 10000 then\n    raise exception ''New-rule limit must be between 0 and 10000'';\n  end if;\n  update public.wa_settings set');

  d := pg_get_functiondef('public.wa_v3_catalog'::regproc);
  if position('''marketing_cap'', c.marketing_cap,' in d) = 0 then raise exception 'wa_v3_catalog: pattern not found'; end if;
  execute replace(d, '''marketing_cap'', c.marketing_cap,', '''new_rule_cap'', c.new_rule_cap, ''marketing_cap'', c.marketing_cap,');
end $$;
