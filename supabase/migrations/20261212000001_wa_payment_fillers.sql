-- Payment fillers in the template picker (Chirag, 2026-12-06): "Payment amount (₹)" (field:amount) and
-- "Payment ID" (field:receipt). They were already filled for completed payments but missing from the picker.
-- Now they also fill for a failed / unfinished payment (latest payment attempt: its amount and order id), so
-- payment-failed and payment-abandoned messages can quote them.
do $$
declare d text; old_line text := $q$ when 'amount','receipt' then select case when k='amount' then round(amount_paise/100.0)::text else reference end into value from public.purchases where claimed_by=uid and status='claimed' order by claimed_at desc limit 1;$q$;
begin
  d := pg_get_functiondef('public.wa_student_field_base'::regproc);
  if position(old_line in d) = 0 then raise exception 'wa_student_field_base: pattern not found'; end if;
  execute replace(d, old_line, $q$ when 'amount','receipt' then
   select case when k='amount' then round(amount_paise/100.0)::text else reference end into value from public.purchases where claimed_by=uid and status='claimed' order by claimed_at desc limit 1;
   if value is null then
     select case when k='amount' then round(pa.amount_paise/100.0)::text else pa.order_id end into value
     from public.payment_attempts pa where pa.student_id=uid order by pa.created_at desc limit 1;
   end if;$q$);

  d := pg_get_functiondef('public.wa_filler_catalog'::regproc);
  if position($q$'field:link',$q$ in d) = 0 then raise exception 'wa_filler_catalog: pattern not found'; end if;
  execute replace(d, $q$jsonb_build_object('key', 'field:link',$q$,
    $q$jsonb_build_object('key', 'field:amount', 'label', 'Payment amount (₹)', 'example', '499'),
    jsonb_build_object('key', 'field:receipt', 'label', 'Payment ID', 'example', 'pay_Nx8Kq2LmR1'),
    jsonb_build_object('key', 'field:link',$q$);
end $$;
