-- Module rules: validation, defaults, and the three dynamic parent progress rules (Chirag, 2026-12-11).
--
-- Why Studio let bad rules through: admin_wa_v3_save only forced once_per_module when module_source was 'current'.
-- It never checked the other way round, so a weekly once-per-module rule could be saved with no module source
-- (wa_v3_enqueue then skips every student: "once per module" needs a module), or with "same module as the event"
-- conditions on a rule that has no event. Nothing checked again when the rule was switched On.

-- One place that says what is wrong with a rule's module setup (null = fine).
create or replace function public.wa_rule_module_problem(r public.automation_rules)
returns text language sql stable security definer set search_path = '' as $$
  with x as (
    select coalesce((select k.has_module from public.wa_event_kinds k where k.kind = r.event_kind), false) as ev_mod,
           coalesce(r.timing ->> 'mode', '') in ('daily', 'weekly', 'monthly', 'check') as sched,
           jsonb_path_exists(coalesce(r.cond_tree, '{}') || '{}', 'strict $.**.module ? (@ == "event")')
             or jsonb_path_exists(coalesce(r.stop_tree, '{}') || '{}', 'strict $.**.module ? (@ == "event")') as uses_ev,
           jsonb_path_exists(coalesce(r.cond_tree, '{}') || '{}', 'strict $.**.field ? (@ == "event_module")')
             or jsonb_path_exists(coalesce(r.stop_tree, '{}') || '{}', 'strict $.**.field ? (@ == "event_module")') as uses_ev_field)
  select case
    when r.frequency = 'once_per_module' and r.module_source is null then
      'Once per module needs "Module the message is about": choose Each student''s current module (schedule rules) or The event''s module'
    when r.module_source = 'event' and not ev_mod then
      '"The event''s module" needs a module event (for example Module unlocked). For weekly reports choose Each student''s current module'
    when r.module_source = 'current' and not sched then
      'Current-module rules must run on a schedule (daily, weekly or monthly)'
    when uses_ev_field and not ev_mod then
      '"Event module number" only works on rules started by a module event. On schedule rules use "Current module number"'
    when uses_ev and not ev_mod and r.module_source is distinct from 'current' then
      'A condition uses "Same module as the event" but this rule has no module event. Choose Current module or a fixed module'
  end
  from x;
$$;
revoke all on function public.wa_rule_module_problem(public.automation_rules) from public, anon, authenticated;

-- Save: run the existing save, fill sensible defaults, then refuse anything still wrong (the whole save rolls back).
alter function public.admin_wa_v3_save(jsonb) rename to admin_wa_v3_save_base;
revoke all on function public.admin_wa_v3_save_base(jsonb) from public, anon, authenticated;

create function public.admin_wa_v3_save(p jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare v_key text; r public.automation_rules; why text; sched boolean; ev_mod boolean;
begin
  v_key := public.admin_wa_v3_save_base(p);
  select * into r from public.automation_rules where key = v_key;
  sched := coalesce(r.timing ->> 'mode', '') in ('daily', 'weekly', 'monthly', 'check');
  ev_mod := coalesce((select k.has_module from public.wa_event_kinds k where k.kind = r.event_kind), false);
  -- Defaults: a once-per-module rule follows the current module on a schedule, else the event's module.
  if r.frequency = 'once_per_module' and r.module_source is null then
    r.module_source := case when sched then 'current' when ev_mod then 'event' end;
  end if;
  -- On a current-module schedule rule, "same module as the event" already means the current module: say so.
  if r.module_source = 'current' then
    r.cond_tree := replace(r.cond_tree::text, '"module": "event"', '"module": "current"')::jsonb;
    r.stop_tree := replace(r.stop_tree::text, '"module": "event"', '"module": "current"')::jsonb;
    r.frequency := 'once_per_module';
  end if;
  update public.automation_rules set module_source = r.module_source, cond_tree = r.cond_tree, stop_tree = r.stop_tree,
    frequency = r.frequency where key = v_key;
  why := public.wa_rule_module_problem(r);
  if why is not null then raise exception '%', why; end if;
  return v_key;
end $$;
revoke all on function public.admin_wa_v3_save(jsonb) from public, anon;
grant execute on function public.admin_wa_v3_save(jsonb) to authenticated;

-- Switching a rule On or to test re-checks it, so rules saved before this check cannot start sending broken.
alter function public.admin_wa_v3_set_mode(text, text) rename to admin_wa_v3_set_mode_base;
revoke all on function public.admin_wa_v3_set_mode_base(text, text) from public, anon, authenticated;

create function public.admin_wa_v3_set_mode(p_key text, p_mode text) returns text
language plpgsql security definer set search_path = '' as $$
declare r public.automation_rules; why text;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  if p_mode is distinct from 'off' then
    select * into r from public.automation_rules where key = p_key;
    if r.key is not null then
      why := public.wa_rule_module_problem(r);
      if why is not null then raise exception '%', why; end if;
    end if;
  end if;
  return public.admin_wa_v3_set_mode_base(p_key, p_mode);
end $$;
revoke all on function public.admin_wa_v3_set_mode(text, text) from public, anon;
grant execute on function public.admin_wa_v3_set_mode(text, text) to authenticated;

-- The three live dynamic parent progress rules (Monday 9 AM, Enrolled Parents). Matched by template campaign,
-- so this does nothing on a database without them. Schedule, audience and the Module 1 rules are not touched.
update public.automation_rules r set
  recipient = 'parent', module_source = 'current', frequency = 'once_per_module', dedupe_group = 'parent_progress', expiry_hours = 48,
  cond_tree = jsonb_build_object('all', jsonb_build_array(
    jsonb_build_object('op', 'eq', 'field', 'enrolled', 'value', true),
    jsonb_build_object('op', 'between', 'field', 'current_module', 'value', jsonb_build_array(2, 6))) ||
    case t.campaign
      when 'bt_mod_notwatch' then jsonb_build_array(jsonb_build_object('op', 'eq', 'field', 'video_pct', 'value', 0, 'module', 'current'))
      when 'bt_mod_progress' then jsonb_build_array(jsonb_build_object('op', 'gt', 'field', 'video_pct', 'value', 0, 'module', 'current'),
                                                    jsonb_build_object('op', 'lt', 'field', 'video_pct', 'value', 90, 'module', 'current'))
      else jsonb_build_array(jsonb_build_object('op', 'gte', 'field', 'video_pct', 'value', 90, 'module', 'current')) end)
from public.wa_templates t
where t.key = r.template_key and r.engine = 'v3' and r.archived_at is null and r.event_kind is null
  and t.campaign in ('bt_mod_notwatch', 'bt_mod_progress', 'bt_mod_watched')
  and coalesce(r.timing ->> 'mode', '') = 'weekly';

-- Progress and watched templates: {{4}} video (number; the text adds %), {{5}} PDF, {{6}} quiz result, {{7}} assignment result.
update public.wa_templates set params = array[params[1], 'field:module_label', 'field:module_title',
    'field:module_video', 'field:pdf', 'field:quiz_result', 'field:assignment_result']
where campaign in ('bt_mod_progress', 'bt_mod_watched') and cardinality(params) = 7;
