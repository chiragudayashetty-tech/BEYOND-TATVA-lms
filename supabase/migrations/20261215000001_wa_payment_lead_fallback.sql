-- Fix (2026-12-09): a payment added by hand for someone with no account (purchase pending, claimed_by null) gave its
-- "Payment successful" event no student and no lead. The engine parked it and gave up after 24 h, so the payer never
-- got the confirmation even when a lead with the same phone existed. Now the event takes that lead.
-- Linking a student later still fills student_id (unchanged).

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

-- Recent unlinked payment events (still parked or within the 3-day send window) get their lead now.
update public.wa_events e set lead_id = public.wa_lead_for_phone(e.phone)
where e.kind = 'payment_success' and e.student_id is null and e.lead_id is null
  and e.created_at > now() - interval '3 days' and public.wa_lead_for_phone(e.phone) is not null;
