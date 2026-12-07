-- "Has logged in" audience filter (Chirag, 2026-12-07): it checked only that a student account exists. It now needs a
-- real sign-in (wa_login_at: auth last sign-in or a login event), so an account made by hand that was never used counts
-- as "not logged in". Today all valid accounts have signed in, so no audience changes.
do $$
declare d text;
begin
  d := pg_get_functiondef('public.wa_filters_ok(jsonb, uuid)'::regprocedure);
  if position($p$if v = 'yes' and sid is null then return false; end if;$p$ in d) = 0
     or position($p$if v = 'no' and sid is not null then return false; end if;$p$ in d) = 0 then
    raise exception 'wa_filters_ok: logged_in pattern not found'; end if;
  d := replace(d, $p$if v = 'yes' and sid is null then return false; end if;$p$,
    $p$if v = 'yes' and (sid is null or public.wa_login_at(sid, false) is null) then return false; end if;$p$);
  execute replace(d, $p$if v = 'no' and sid is not null then return false; end if;$p$,
    $p$if v = 'no' and sid is not null and public.wa_login_at(sid, false) is not null then return false; end if;$p$);

  d := pg_get_functiondef('public.wa_filters_reason(jsonb, uuid)'::regprocedure);
  if position($p$'has no account yet' else 'already has an account'$p$ in d) = 0 then
    raise exception 'wa_filters_reason: logged_in pattern not found'; end if;
  execute replace(d, $p$'has no account yet' else 'already has an account'$p$,
    $p$'has not logged in yet' else 'has already logged in'$p$);
end $$;
