-- WhatsApp fixes (Chirag, 2026-12-08).
-- 1. Late joiners missed module unlocks: wa_v3_tick dropped every event due more than 3 days ago, before the rule's own
--    expiry was checked. For module_unlocked only, the cut-off is now the longer of 3 days and the rule's expiry_hours.
--    Other events keep the 3-day cut-off. Module 1 unlock rule expiry: 168 h. Its once_per_person dedupe and
--    max_sends = 1 mean nobody who already got it gets it again.
-- 2. Opt-outs: admin RPC behind "Mark as opted out" (no webhooks); records 918722621464.
-- 3. Offers go to parents only: the two student conversion rules are switched off and their queued messages cancelled.

-- 1. Tick cut-off
do $$
declare d text;
  old_line text := $p$if due < now() - interval '3 days' then continue; end if;$p$;
begin
  d := pg_get_functiondef('public.wa_v3_tick()'::regprocedure);
  if position(old_line in d) = 0 then raise exception 'wa_v3_tick: 3-day cut-off not found'; end if;
  execute replace(d, old_line,
    $p$if due < now() - (case when r.event_kind = 'module_unlocked'
          then greatest(interval '3 days', make_interval(hours => coalesce(r.expiry_hours, 24)))
          else interval '3 days' end) then continue; end if;$p$);
end $$;

update public.automation_rules set expiry_hours = 168 where key = 'v3_36a34d514c';

-- 2. Mark a number as opted out (admins only). Returns the stored +91 number.
create or replace function public.admin_wa_mark_optout(p_phone text, p_reason text default null)
returns text language plpgsql security definer set search_path = '' as $$
declare v text := public.automation_phone(p_phone);
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  if v is null then raise exception 'Enter a valid Indian mobile number'; end if;
  perform public.wa_record_optout(v, coalesce(nullif(trim(p_reason), ''), 'Marked by admin'));
  return v;
end $$;
revoke all on function public.admin_wa_mark_optout(text, text) from public, anon;
grant execute on function public.admin_wa_mark_optout(text, text) to authenticated;

select public.wa_record_optout('918722621464', 'Asked to stop (recorded by admin)');

-- 3. Student offers off; cancel anything they still have waiting.
update public.automation_rules set mode = 'off' where key in ('v3_d31f4a34d6', 'v3_b7d3053575') and engine = 'v3';
update public.message_queue set status = 'skipped', error = 'Cancelled: rule switched off (offers go to parents only)'
  where rule_key in ('v3_d31f4a34d6', 'v3_b7d3053575') and status = 'queued';
