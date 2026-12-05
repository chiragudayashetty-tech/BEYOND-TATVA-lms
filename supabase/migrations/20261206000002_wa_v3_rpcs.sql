-- WhatsApp automation v3, part C2: Studio RPCs for the rule builder (UI by Codex, contract in docs/WHATSAPP-V3-RPCS.md).
-- Every function is admin-only (public.is_admin()). Rules are only written through these, and the guard trigger from
-- part A still applies: new rules start Off, trees and timing are validated, archived rules are Off.

-- Mask a phone for the Studio: +91 ••••• 1234.
create function public.wa_mask(p_phone text) returns text language sql immutable set search_path = '' as $$
  select case when p_phone is null then null else '+91 •••••' || right(p_phone, 4) end
$$;

-- Everything the builder needs in one call: events, fields, templates, audiences, schools, sending settings.
create function public.wa_v3_catalog() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  return jsonb_build_object(
    'events', (select coalesce(jsonb_agg(jsonb_build_object('kind', k.kind, 'label', k.label, 'scope', k.scope, 'has_module', k.has_module,
                 'param', k.param, 'available', k.available) order by k.position), '[]') from public.wa_event_kinds k),
    'fields', (select coalesce(jsonb_agg(jsonb_build_object('key', f.key, 'label', f.label, 'type', f.type, 'options', f.options,
                 'needs_module', f.needs_module) order by f.position), '[]') from public.wa_fields f),
    'templates', (select coalesce(jsonb_agg(jsonb_build_object('key', t.key, 'title', t.title, 'language', t.language, 'category', t.category,
                 'group_key', t.group_key, 'parent_english_ok', t.parent_english_ok, 'active', t.active, 'params', to_jsonb(t.params),
                 'header_type', t.header_type) order by t.title), '[]') from public.wa_templates t),
    'segments', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'recipient', s.recipient) order by s.name), '[]')
                 from public.wa_segments s),
    'schools', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'price_inr', s.price_inr, 'offer_ends_at', s.offer_ends_at,
                 'school_from', s.school_from, 'school_to', s.school_to) order by s.name), '[]') from public.schools s),
    'settings', (select jsonb_build_object('test_mode', c.test_mode, 'has_test_phone', c.test_phone is not null, 'marketing_cap', c.marketing_cap,
                 'utility_cap', c.utility_cap, 'weekly_cap', c.weekly_cap, 'school_from', c.school_from, 'school_to', c.school_to,
                 'school_days', to_jsonb(c.school_days)) from public.wa_settings c limit 1),
    'timings', '["after","before","once","daily","weekly","monthly","check","inactivity"]'::jsonb,
    'frequencies', '["once_per_person","once_per_event","once_per_module","recurring"]'::jsonb,
    'purposes', '["conversion","learning","service"]'::jsonb,
    'operators', '{"number":["eq","neq","gt","lt","between","empty","not_empty"],"list":["contains","not_contains","empty","not_empty"],"bool":["eq","neq","empty","not_empty"],"text":["eq","neq","contains","not_contains","empty","not_empty"],"enum":["eq","neq","contains","not_contains","empty","not_empty"]}'::jsonb);
end $$;

-- v3 rules for the list, newest activity first; archived only when asked.
create function public.wa_v3_rules(p_archived boolean default false) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(r) || jsonb_build_object(
      'sent_7d', (select count(*) from public.message_queue q where q.rule_key = r.key and q.status = 'sent' and not q.test_send and q.sent_at > now() - interval '7 days'),
      'queued', (select count(*) from public.message_queue q where q.rule_key = r.key and q.status = 'queued' and not q.test_send),
      'last_sent', (select max(q.sent_at) from public.message_queue q where q.rule_key = r.key and q.status = 'sent' and not q.test_send))
    order by r.archived_at nulls first, r.priority desc, r.title), '[]')
    from public.automation_rules r where r.engine = 'v3' and (p_archived or r.archived_at is null));
end $$;

-- Create (p has no key) or update a v3 rule. Returns the key. Mode is not set here (see admin_wa_v3_set_mode).
create function public.admin_wa_v3_save(p jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare v_key text := nullif(trim(p ->> 'key'), ''); r public.automation_rules;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then raise exception 'Send the rule as an object'; end if;
  if char_length(trim(coalesce(p ->> 'title', ''))) not between 1 and 80 then raise exception 'Give the rule a name (up to 80 letters)'; end if;
  if p ? 'template_key' and nullif(p ->> 'template_key', '') is not null
     and not exists (select 1 from public.wa_templates t where t.key = p ->> 'template_key') then raise exception 'Unknown template'; end if;
  if nullif(p ->> 'segment_id', '') is not null and not exists (select 1 from public.wa_segments s where s.id = (p ->> 'segment_id')::uuid) then
    raise exception 'Unknown audience'; end if;
  if v_key is null then
    v_key := 'v3_' || substr(md5(gen_random_uuid()::text), 1, 10);
    insert into public.automation_rules (key, title, engine, event_kind, timing, mode)
      values (v_key, trim(p ->> 'title'), 'v3', nullif(p ->> 'event_kind', ''), coalesce(p -> 'timing', '{}'), 'off');
  else
    select * into r from public.automation_rules where key = v_key for update;
    if r.key is null or r.engine <> 'v3' then raise exception 'Unknown rule'; end if;
    if r.archived_at is not null then raise exception 'Restore the rule before editing it'; end if;
  end if;
  update public.automation_rules set
    title = trim(p ->> 'title'),
    description = left(coalesce(p ->> 'description', description), 500),
    event_kind = case when p ? 'event_kind' then nullif(p ->> 'event_kind', '') else event_kind end,
    event_params = coalesce(p -> 'event_params', event_params),
    timing = coalesce(p -> 'timing', timing),
    cond_tree = coalesce(p -> 'cond_tree', cond_tree),
    stop_tree = coalesce(p -> 'stop_tree', stop_tree),
    segment_id = case when p ? 'segment_id' then nullif(p ->> 'segment_id', '')::uuid else segment_id end,
    recipient = coalesce(nullif(p ->> 'recipient', ''), recipient),
    template_key = case when p ? 'template_key' then nullif(p ->> 'template_key', '') else template_key end,
    frequency = coalesce(nullif(p ->> 'frequency', ''), frequency),
    max_sends = case when p ? 'max_sends' then nullif(p ->> 'max_sends', '')::smallint else max_sends end,
    min_gap_minutes = coalesce((p ->> 'min_gap_minutes')::int, min_gap_minutes),
    at_time = case when p ? 'at_time' then nullif(p ->> 'at_time', '')::time else at_time end,
    days = case when p ? 'days' then (select array_agg(x::smallint) from jsonb_array_elements_text(p -> 'days') x) else days end,
    priority = coalesce((p ->> 'priority')::smallint, priority),
    purpose = coalesce(nullif(p ->> 'purpose', ''), purpose),
    expiry_hours = coalesce((p ->> 'expiry_hours')::int, expiry_hours),
    include_past = coalesce((p ->> 'include_past')::boolean, include_past),
    send_values = coalesce(p -> 'send_values', send_values),
    media_url = case when p ? 'media_url' then nullif(p ->> 'media_url', '') else media_url end
  where key = v_key;
  return v_key;
end $$;

-- Off / test / on. Switching on needs a template (checked by the guard).
create function public.admin_wa_v3_set_mode(p_key text, p_mode text) returns text
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  if p_mode not in ('off', 'test', 'on') then raise exception 'Mode must be off, test or on'; end if;
  update public.automation_rules set mode = p_mode where key = p_key and engine = 'v3' and archived_at is null;
  if not found then raise exception 'Unknown or archived rule'; end if;
  return p_mode;
end $$;

-- Copy a rule (Off, "Copy of …"). Returns the new key.
create function public.admin_wa_v3_duplicate(p_key text) returns text
language plpgsql security definer set search_path = '' as $$
declare r public.automation_rules; v_key text := 'v3_' || substr(md5(gen_random_uuid()::text), 1, 10);
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  select * into r from public.automation_rules where key = p_key and engine = 'v3';
  if r.key is null then raise exception 'Unknown rule'; end if;
  r.key := v_key; r.title := left('Copy of ' || r.title, 80); r.mode := 'off'; r.archived_at := null; r.enabled_at := null;
  insert into public.automation_rules select r.*;
  return v_key;
end $$;

-- Archive (switches Off; pending messages are cancelled at send time) or restore (stays Off).
create function public.admin_wa_v3_archive(p_key text, p_archive boolean default true) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  update public.automation_rules set archived_at = case when p_archive then now() end, mode = 'off'
  where key = p_key and engine = 'v3';
  if not found then raise exception 'Unknown rule'; end if;
  if p_archive then
    update public.message_queue set status = 'skipped', error = 'Cancelled: rule archived' where rule_key = p_key and status = 'queued' and not test_send;
  end if;
end $$;

-- One row per person + recipient the rule would message right now (event rules: everyone who would qualify if the
-- event happened now). Internal; the Studio reads it through wa_v3_preview / wa_v3_sample.
create function public.wa_v3_check(p_key text) returns table (student_id uuid, lead_id uuid, name text, phone text, role text, lang text,
  template_key text, reason text)
language plpgsql stable security definer set search_path = '' as $$
declare r public.automation_rules; who record; rcp record; why text; tk text; m smallint;
begin
  select * into r from public.automation_rules where key = p_key and engine = 'v3';
  if r.key is null then raise exception 'Unknown rule'; end if;
  r.mode := 'on'; r.archived_at := null;          -- preview as if it were on
  m := case when r.event_params ->> 'module' ~ '^[0-5]$' then (r.event_params ->> 'module')::smallint end;
  for who in select * from public.wa_universe() loop
    for rcp in select * from public.wa_recipients(r, who.student_id, who.lead_id) loop
      why := public.wa_rule_block(r, who.student_id, who.lead_id, m, rcp.phone);
      tk := public.wa_template_for(r.template_key, rcp.lang);
      if why is null and r.template_key is null then why := 'No template chosen'; end if;
      if why is null and tk is null then why := 'No ' || case rcp.lang when 'kn' then 'Kannada' else 'English' end || ' version of this template'; end if;
      return query select who.student_id, who.lead_id, rcp.name, rcp.phone, rcp.role, rcp.lang, tk, why;
    end loop;
    if not found then
      return query select who.student_id, who.lead_id, null::text, null::text, null::text, null::text, null::text, 'No WhatsApp number'::text;
    end if;
  end loop;
end $$;

-- "Who would get this?": count, 5 first names and why the others are left out.
create function public.wa_v3_preview(p_key text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare res jsonb;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  with x as (select * from public.wa_v3_check(p_key))
  select jsonb_build_object(
    'count', (select count(*) from x where reason is null),
    'people', (select count(distinct coalesce(student_id, lead_id)) from x where reason is null),
    'by_role', (select coalesce(jsonb_object_agg(role, n), '{}') from (select role, count(*) n from x where reason is null group by role) a),
    'sample', (select coalesce(jsonb_agg(nm), '[]') from (select split_part(name, ' ', 1) nm from x where reason is null order by name limit 5) s),
    'excluded', (select coalesce(jsonb_agg(jsonb_build_object('reason', reason, 'count', n) order by n desc), '[]')
                 from (select reason, count(*) n from x where reason is not null group by reason) e))
  into res;
  return res;
end $$;

-- Up to 50 people the rule would message (first name, masked number, language, template), to check by eye.
create function public.wa_v3_sample(p_key text, p_limit int default 20) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('student_id', student_id, 'lead_id', lead_id, 'name', split_part(name, ' ', 1),
      'phone', public.wa_mask(phone), 'role', role, 'lang', lang, 'template_key', template_key)), '[]')
    from (select * from public.wa_v3_check(p_key) where reason is null order by name limit least(greatest(coalesce(p_limit, 20), 1), 50)) s);
end $$;

-- Sends the rule's message, filled in for one real person (or the first match), to the saved test number only.
create function public.wa_v3_test_send(p_key text, p_student uuid default null, p_lead uuid default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare r public.automation_rules; cfg public.wa_settings; who record; t public.wa_templates; params jsonb; queued uuid;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  select * into cfg from public.wa_settings limit 1;
  if cfg.test_phone is null then raise exception 'Save your test number in Sending settings first'; end if;
  select * into r from public.automation_rules where key = p_key and engine = 'v3';
  if r.key is null then raise exception 'Unknown rule'; end if;
  if p_student is null and p_lead is null then
    select * into who from public.wa_v3_check(p_key) where reason is null order by name limit 1;
    if who.template_key is null then raise exception 'Nobody matches this rule yet, so there is nothing to fill in'; end if;
  else
    select * into who from public.wa_v3_check(p_key) where (p_student is not null and student_id = p_student)
      or (p_student is null and lead_id = p_lead) order by reason nulls first limit 1;
    if who.template_key is null then raise exception 'This person has no message from this rule: %', coalesce(who.reason, 'not found'); end if;
  end if;
  select * into t from public.wa_templates where key = who.template_key;
  params := public.wa_render_params(t, r.send_values, '[]', who.lead_id, who.student_id,
    public.wa_chapter_of(case when r.event_params ->> 'module' ~ '^[0-5]$' then (r.event_params ->> 'module')::smallint end));
  insert into public.message_queue (template_key, dedupe, phone, name, params, media_url, test_send, sent_by)
  values (t.key, gen_random_uuid()::text, cfg.test_phone, 'Test: ' || left(coalesce(split_part(who.name, ' ', 1), ''), 60),
    coalesce(params, '[]'), coalesce(r.media_url, t.media_url), true, (select auth.uid()))
  returning id into queued;
  return queued;
end $$;

-- The why-log for a rule, a student or a lead, newest first (first names and masked numbers only).
create function public.wa_v3_decisions(p_rule text default null, p_student uuid default null, p_lead uuid default null,
  p_limit int default 100, p_before bigint default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'at', d.at, 'rule_key', d.rule_key, 'rule', r.title, 'outcome', d.outcome,
      'reason', d.reason, 'phone', public.wa_mask(d.phone), 'student_id', d.student_id, 'lead_id', d.lead_id,
      'name', coalesce(split_part(p.full_name, ' ', 1), split_part(coalesce(l.student_name, l.parent_name), ' ', 1)), 'queue_id', d.queue_id) order by d.id desc), '[]')
    from (select * from public.wa_decisions x
          where (p_rule is null or x.rule_key = p_rule) and (p_student is null or x.student_id = p_student)
            and (p_lead is null or x.lead_id = p_lead) and (p_before is null or x.id < p_before)
          order by x.id desc limit least(greatest(coalesce(p_limit, 100), 1), 500)) d
    left join public.automation_rules r on r.key = d.rule_key
    left join public.profiles p on p.id = d.student_id
    left join public.leads l on l.id = d.lead_id);
end $$;

-- School price, offer end and school hours (used by the offer-expiry rule and the school-hours check).
create function public.admin_wa_school(p_school uuid, p jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  update public.schools set
    price_inr = case when p ? 'price_inr' then nullif(p ->> 'price_inr', '')::int else price_inr end,
    offer_ends_at = case when p ? 'offer_ends_at' then nullif(p ->> 'offer_ends_at', '')::timestamptz else offer_ends_at end,
    school_from = case when p ? 'school_from' then nullif(p ->> 'school_from', '')::time else school_from end,
    school_to = case when p ? 'school_to' then nullif(p ->> 'school_to', '')::time else school_to end
  where id = p_school;
  if not found then raise exception 'Unknown school'; end if;
end $$;

-- Daily caps, school hours and lead-status patterns.
create function public.admin_wa_v3_settings(p jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  update public.wa_settings set
    marketing_cap = coalesce((p ->> 'marketing_cap')::smallint, marketing_cap),
    utility_cap = coalesce((p ->> 'utility_cap')::smallint, utility_cap),
    school_from = coalesce((p ->> 'school_from')::time, school_from),
    school_to = coalesce((p ->> 'school_to')::time, school_to),
    school_days = coalesce((select array_agg(x::smallint) from jsonb_array_elements_text(p -> 'school_days') x), school_days),
    workshop_status = coalesce(nullif(p ->> 'workshop_status', ''), workshop_status),
    callback_status = coalesce(nullif(p ->> 'callback_status', ''), callback_status);
end $$;

-- Template language pairs: same group_key = one message in two languages.
create function public.admin_wa_template_pair(p_key text, p_group text, p_parent_english_ok boolean default null) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  update public.wa_templates set group_key = nullif(lower(trim(p_group)), ''),
    parent_english_ok = coalesce(p_parent_english_ok, parent_english_ok) where key = p_key;
  if not found then raise exception 'Unknown template'; end if;
end $$;

revoke all on function public.wa_mask(text), public.wa_v3_check(text) from public, anon, authenticated;
revoke all on function public.wa_v3_catalog(), public.wa_v3_rules(boolean), public.admin_wa_v3_save(jsonb), public.admin_wa_v3_set_mode(text, text),
  public.admin_wa_v3_duplicate(text), public.admin_wa_v3_archive(text, boolean), public.wa_v3_preview(text), public.wa_v3_sample(text, int),
  public.wa_v3_test_send(text, uuid, uuid), public.wa_v3_decisions(text, uuid, uuid, int, bigint), public.admin_wa_school(uuid, jsonb),
  public.admin_wa_v3_settings(jsonb), public.admin_wa_template_pair(text, text, boolean) from public, anon;
grant execute on function public.wa_v3_catalog(), public.wa_v3_rules(boolean), public.admin_wa_v3_save(jsonb), public.admin_wa_v3_set_mode(text, text),
  public.admin_wa_v3_duplicate(text), public.admin_wa_v3_archive(text, boolean), public.wa_v3_preview(text), public.wa_v3_sample(text, int),
  public.wa_v3_test_send(text, uuid, uuid), public.wa_v3_decisions(text, uuid, uuid, int, bigint), public.admin_wa_school(uuid, jsonb),
  public.admin_wa_v3_settings(jsonb), public.admin_wa_template_pair(text, text, boolean) to authenticated;
