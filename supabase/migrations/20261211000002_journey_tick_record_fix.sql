-- automation_tick (course journey v2) failed with 'record "st" is not assigned yet' once Module 1 opened
-- (2026-12-05): Module 1 has no earlier paid module, so st was never filled but st.pct was still read. Found by the
-- new engine-error reporting. No j_ rules exist on live, so nothing was missed; this stops the error.
do $$
declare d text;
begin
  d := pg_get_functiondef('public.automation_tick'::regproc);
  if position(E'st := null;\n        if prev.id is not null then select * into st from public.journey_module_state(s.id, prev.id); end if;\n        if prev.id is not null and st.pct >= 90 and st.quiz_ok and st.asg_ok then' in d) = 0
     or position('v_mods int; v_left int;' in d) = 0 then
    raise exception 'automation_tick: pattern not found';
  end if;
  d := replace(d, 'v_mods int; v_left int;', 'v_mods int; v_left int; v_prev_done boolean;');
  d := replace(d, E'st := null;\n        if prev.id is not null then select * into st from public.journey_module_state(s.id, prev.id); end if;\n        if prev.id is not null and st.pct >= 90 and st.quiz_ok and st.asg_ok then',
    E'v_prev_done := false;\n        if prev.id is not null then\n          select * into st from public.journey_module_state(s.id, prev.id);\n          v_prev_done := coalesce(st.pct >= 90 and st.quiz_ok and st.asg_ok, false);\n        end if;\n        if v_prev_done then');
  execute d;
end $$;
