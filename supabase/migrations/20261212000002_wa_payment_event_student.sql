-- Fix (Chirag, 2026-12-06): a payment added by hand in Admin is saved first and linked to the student a moment
-- later, so its "Payment successful" event was recorded with no student. Rules on that event then skipped the
-- payer as "Not in the audience". The engine now takes the student from the payment when the event has none,
-- and the event itself is filled in once the payment is linked.
do $$
declare d text;
begin
  d := pg_get_functiondef('public.wa_v3_tick'::regproc);
  if position('public.wa_v3_enqueue(r, e.id, e.student_id, e.lead_id' in d) = 0 then raise exception 'wa_v3_tick: pattern not found'; end if;
  execute replace(d, 'public.wa_v3_enqueue(r, e.id, e.student_id, e.lead_id',
    'public.wa_v3_enqueue(r, e.id, coalesce(e.student_id, case when e.kind = ''payment_success'' then
            (select pu.claimed_by from public.purchases pu where pu.id::text = e.ref) end), e.lead_id');
end $$;

create or replace function public.wa_on_purchase() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status in ('pending', 'claimed') and (tg_op = 'INSERT' or old.status not in ('pending', 'claimed')) then
    perform public.wa_event('payment_success', new.id::text, new.claimed_by, null, null, new.amount_paise / 100.0, new.created_at, null, new.phone);
    perform public.wa_cancel_conversion(new.claimed_by, public.automation_phone(new.phone));
  elsif tg_op = 'UPDATE' and new.claimed_by is not null and old.claimed_by is null then
    update public.wa_events set student_id = new.claimed_by
      where kind = 'payment_success' and ref = new.id::text and student_id is null;
  end if;
  return null;
end $$;

drop trigger if exists wa_on_purchase on public.purchases;
create trigger wa_on_purchase after insert or update of status, claimed_by on public.purchases
  for each row execute function public.wa_on_purchase();
