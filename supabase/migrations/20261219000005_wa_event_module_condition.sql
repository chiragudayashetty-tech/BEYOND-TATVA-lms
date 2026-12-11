-- "Event module number" condition (Chirag, 2026-12-11).
-- An event rule (e.g. Module unlocked, any module) can filter on the module that fired it, e.g. between 2 and 6,
-- whatever module the student is on now. The engine already hands that module to conditions, fillers, the header
-- thumbnail and the once-per-module key (wa_v3_enqueue / wa_dispatch_decide pass it as p_module); this only lets
-- a condition read it. On rules without an event module the value is empty, so "is between 2 and 6" is false.

insert into public.wa_fields (key, label, type, needs_module, position)
values ('event_module', 'Event module number (the module that triggered this rule)', 'number', false, 14)
on conflict (key) do update set label = excluded.label, type = excluded.type, needs_module = false;

create or replace function public.wa_eval(p_tree jsonb, p_student uuid, p_lead uuid, p_event_module smallint default null)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare item jsonb; m smallint;
begin
  if p_tree is null or p_tree = '{}'::jsonb then return true; end if;
  if p_tree ? 'all' then
    for item in select * from jsonb_array_elements(p_tree -> 'all') loop
      if not public.wa_eval(item, p_student, p_lead, p_event_module) then return false; end if;
    end loop;
    return true;
  end if;
  if p_tree ? 'any' then
    for item in select * from jsonb_array_elements(p_tree -> 'any') loop
      if public.wa_eval(item, p_student, p_lead, p_event_module) then return true; end if;
    end loop;
    return false;
  end if;
  if p_tree ->> 'field' = 'event_module' then
    return public.wa_cmp(to_jsonb(p_event_module), p_tree ->> 'op', p_tree -> 'value');
  end if;
  m := case when p_tree ->> 'module' = 'event' then p_event_module
            -- the rule's stored module when it has one (dynamic reports), else the student's current module now
            when p_tree ->> 'module' = 'current' then coalesce(p_event_module, public.wa_module_of(public.wa_current_module(p_student)))
            when p_tree ->> 'module' ~ '^([0-9]|1[0-2])$' then (p_tree ->> 'module')::smallint end;
  if p_tree ->> 'module' = 'current' and m is null then return false; end if;
  return public.wa_cmp(public.wa_field_value(p_tree ->> 'field', p_student, p_lead, m,
           jsonb_strip_nulls(jsonb_build_object('days', p_tree -> 'days'))), p_tree ->> 'op', p_tree -> 'value');
end $$;

-- Live "Learning — Dynamic Module Unlock" rule: it filtered on the student's CURRENT module, so a late Module 1
-- unlock for a student already on Module 3 sent the dynamic template for Module 1 (overlapping the Module 1 rule),
-- and a late Module 3 unlock for a student on Module 1 was dropped. Filter on the event's module instead.
update public.automation_rules
set cond_tree = '{"all":[{"op":"eq","field":"enrolled","value":true},{"op":"between","field":"event_module","value":[2,6]}]}',
    module_source = 'event'
where key = 'v3_0e2fb6eda1' and engine = 'v3' and event_kind = 'module_unlocked';
