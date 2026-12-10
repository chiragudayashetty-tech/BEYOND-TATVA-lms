-- Repo record of three WhatsApp migrations that were applied to the live database but never committed
-- (found in the 2026-12-10 audit). Live ledger versions:
--   20261206163805 wa_enrolled_rules_on_access   20261208150307 wa_late_unlock_optout_offers
--   20261209072258 wa_payment_lead_fallback
-- Written to be safe to run again on live: every step is idempotent and nothing below changes current live data.
--
-- Not repeated here, on purpose:
--   * wa_enrolled_rules_on_access set the event of rules v3_581133a2ce (payment confirmation) and v3_81f5691373
--     (course guide) to 'paid_access'. Live has since been set back (payment confirmation runs on payment_success,
--     course guide on enrolled), so re-running it would undo a later decision.
--   * wa_late_unlock_optout_offers recorded one parent's opt-out by phone number. Personal data stays out of the
--     repo; the opt-out is in wa_optouts on live.
--   * Live data edits already in place (rule v3_36a34d514c expiry 168 h; student offer rules v3_d31f4a34d6 and
--     v3_b7d3053575 switched off and their queued messages cancelled). They are rule settings, not schema.

-- ── wa_late_unlock_optout_offers: module-unlock messages may still go out up to their own expiry (not 3 days) ──
do $$
declare d text;
  old_line text := $p$if due < now() - interval '3 days' then continue; end if;$p$;
begin
  d := pg_get_functiondef('public.wa_v3_tick()'::regprocedure);
  if position('r.event_kind = ''module_unlocked''' in d) > 0 then return; end if;   -- already patched (live)
  if position(old_line in d) = 0 then raise exception 'wa_v3_tick: 3-day cut-off not found'; end if;
  execute replace(d, old_line,
    $p$if due < now() - (case when r.event_kind = 'module_unlocked'
          then greatest(interval '3 days', make_interval(hours => coalesce(r.expiry_hours, 24)))
          else interval '3 days' end) then continue; end if;$p$);
end $$;

-- Admin button: mark a number "do not contact" when a parent asks by phone or in person.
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

-- ── wa_payment_lead_fallback: a payment without an account is matched to its lead by phone ──
create or replace function public.wa_lead_for_phone(p_phone text) returns uuid
language sql stable security definer set search_path = '' as $$
  select l.id from public.leads l
  where public.automation_phone(p_phone) is not null and l.phone = public.automation_phone(p_phone)
  order by l.updated_at desc nulls last, l.created_at desc limit 1
$$;
revoke all on function public.wa_lead_for_phone(text) from public, anon, authenticated;

create or replace function public.wa_on_purchase() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status in ('pending', 'claimed') and (tg_op = 'INSERT' or old.status not in ('pending', 'claimed')) then
    perform public.wa_event('payment_success', new.id::text, new.claimed_by,
      case when new.claimed_by is null then public.wa_lead_for_phone(new.phone) end,
      null, new.amount_paise / 100.0, new.created_at, null, new.phone);
    perform public.wa_cancel_conversion(new.claimed_by, public.automation_phone(new.phone));
  elsif tg_op = 'UPDATE' and new.claimed_by is not null and old.claimed_by is null then
    update public.wa_events set student_id = new.claimed_by
      where kind = 'payment_success' and ref = new.id::text and student_id is null;
  end if;
  return null;
end $$;
revoke all on function public.wa_on_purchase() from public, anon, authenticated;
