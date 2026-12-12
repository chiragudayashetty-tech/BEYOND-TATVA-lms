-- WhatsApp (Chirag, 2026-12-12): the old engine's "Higher priority message" check in wa_dispatch_v1 cancelled a
-- message for good when a higher-priority one went to the same phone within an hour of it being queued. v3 sends
-- also pass through wa_dispatch_v1, so a late joiner's Module 1 unlock (priority 90) was dropped because the course
-- guide (priority 100) had gone 46 minutes earlier. v3 rules already have their own dedupe groups and daily caps,
-- so the check now applies to old-engine rules only.
do $$
declare d text;
  old_txt text := $p$where other.phone=q.phone and other.id<>q.id and high.enabled and high.priority>r.priority$p$;
begin
  d := pg_get_functiondef('public.wa_dispatch_v1(uuid)'::regprocedure);
  if (char_length(d) - char_length(replace(d, old_txt, ''))) / char_length(old_txt) <> 1 then
    raise exception 'wa_dispatch_v1: priority check not found exactly once'; end if;
  execute replace(d, old_txt, old_txt || $p$ and r.engine is distinct from 'v3'$p$);
end $$;
