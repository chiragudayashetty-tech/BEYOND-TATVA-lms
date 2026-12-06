-- "Not in the audience" now says why (Chirag, 2026-12-06), and admins can look up one phone number.
-- 1. wa_audience_reason(segment, student, lead): null when the person is in the audience, else the first filter that
--    left them out, in plain words. Built from wa_in_audience's own definition, so the two always agree.
-- 2. wa_rule_block records "Not in the audience: <reason>" instead of the bare text.
-- 3. wa_v3_person(p_query): every decision and message for one phone number (last 10 digits), newest first. Admins only.

create or replace function public.wa_filters_reason(p_filters jsonb, p_student uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare k text; ctx jsonb;
begin
  if p_filters is null or public.wa_filters_ok(p_filters, p_student) then return null; end if;
  ctx := coalesce(p_filters, '{}') - array['enrolled', 'logged_in', 'watch', 'watch_min', 'watch_max', 'quiz', 'pdf', 'assignment', 'school_batch'];
  foreach k in array array['enrolled', 'logged_in', 'school_batch', 'watch', 'watch_min', 'watch_max', 'quiz', 'pdf', 'assignment'] loop
    if p_filters ? k and not public.wa_filters_ok(ctx || jsonb_build_object(k, p_filters -> k), p_student) then
      return case k
        when 'enrolled' then case when p_filters ->> k = 'yes' then 'no course access' else 'already has course access' end
        when 'logged_in' then case when p_filters ->> k = 'yes' then 'has no account yet' else 'already has an account' end
        when 'school_batch' then 'different school batch'
        when 'watch' then 'video watched (' || coalesce(p_filters ->> 'focus_module', 'module') || ') is not "' || (p_filters ->> k) || '"'
        when 'watch_min' then 'watched less than ' || (p_filters ->> k) || '%'
        when 'watch_max' then 'watched more than ' || (p_filters ->> k) || '%'
        when 'quiz' then 'quiz is not "' || (p_filters ->> k) || '"'
        when 'pdf' then 'PDF filter not met'
        else 'assignment is not "' || (p_filters ->> k) || '"' end;
    end if;
  end loop;
  return 'audience filters not met';
end $$;
revoke all on function public.wa_filters_reason(jsonb, uuid) from public, anon, authenticated;

do $$
declare d text; line text; out text := ''; lbl text;
begin
  d := pg_get_functiondef('public.wa_in_audience'::regproc);
  foreach line in array string_to_array(d, E'\n') loop
    if line like '%CREATE OR REPLACE FUNCTION public.wa_in_audience%' then
      line := replace(line, 'public.wa_in_audience', 'public.wa_audience_reason');
    elsif line like ' RETURNS boolean%' then line := ' RETURNS text';
    elsif line like '%if p_segment is null then return true;%' then line := replace(line, 'return true', 'return null');
    elsif line like '%return public.wa_filters_ok(s.filters, p.id);%' then
      line := '  return public.wa_filters_reason(s.filters, p.id);';
    elsif line like '%exception when others then return false;%' then
      line := replace(line, 'return false', 'return ''could not check the audience''');
    elsif line like '%return false;%' then
      lbl := case
        when line like '%s.id is null%' then '''the audience was deleted'''
        when line like '%s.recipient = ''student''%' then '''audience is for students, this is a lead without an account'''
        when line like '%s.school is not null%' then '''different school'''
        when line like '%s.grade is not null%' then '''different class'''
        when line like '%s.stage = ''enrolled''%' then '''no course access'''
        when line like '%s.stage = ''not_enrolled''%' then '''already has course access'''
        when line like '%s.m0 is not null%' then '''Module 0 status does not match'''
        when line like '%''schools''%' then '''school not in the list'''
        when line like '%''sources''%' then '''registration source not in the list'''
        when line like '%''languages''%' then '''language not in the list'''
        when line like '%''grades''%' then '''class not in the list'''
        when line like '%''tags''%' then '''no matching tag'''
        when line like '%''batch''%' then '''different batch'''
        when line like '%''after''%' then '''registered before '' || to_char((s.filters ->> ''after'')::date, ''DD Mon YYYY'')'
        when line like '%''before''%' then '''registered after '' || to_char((s.filters ->> ''before'')::date, ''DD Mon YYYY'')'
        when line like '%''inactive''%' then '''learned in the last '' || (s.filters ->> ''inactive'') || '' days'''
        when line like '%''module''%' then '''has not finished Module '' || (s.filters ->> ''module'')'
        else null end;
      if lbl is null then raise exception 'wa_in_audience: unknown filter line: %', line; end if;
      line := replace(line, 'return false;', 'return ' || lbl || ';');
    end if;
    out := out || line || E'\n';
  end loop;
  if position('return false' in out) > 0 or position('return true' in out) > 0 then raise exception 'wa_audience_reason: unconverted return'; end if;
  execute out;

  d := pg_get_functiondef('public.wa_rule_block'::regproc);
  if position($q$if not public.wa_in_audience(p_rule.segment_id, p_student, p_lead) then return 'Not in the audience'; end if;$q$ in d) = 0 then
    raise exception 'wa_rule_block: pattern not found'; end if;
  execute replace(d, $q$if not public.wa_in_audience(p_rule.segment_id, p_student, p_lead) then return 'Not in the audience'; end if;$q$,
    $q$if not public.wa_in_audience(p_rule.segment_id, p_student, p_lead) then
    return 'Not in the audience: ' || coalesce(public.wa_audience_reason(p_rule.segment_id, p_student, p_lead), 'filters not met'); end if;$q$);
end $$;
revoke all on function public.wa_audience_reason(uuid, uuid, uuid) from public, anon, authenticated;

create or replace function public.wa_v3_person(p_query text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare digits text := right(regexp_replace(coalesce(p_query, ''), '\D', '', 'g'), 10);
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  if length(digits) < 10 then raise exception 'Enter a 10-digit phone number'; end if;
  return jsonb_build_object(
    'phone', public.wa_mask('+91' || digits),
    'decisions', (select coalesce(jsonb_agg(jsonb_build_object('at', d.at, 'rule_key', d.rule_key, 'rule', r.title,
        'outcome', d.outcome, 'reason', d.reason, 'queue_id', d.queue_id) order by d.id desc), '[]')
      from (select * from public.wa_decisions x where right(regexp_replace(x.phone, '\D', '', 'g'), 10) = digits order by x.id desc limit 200) d
      left join public.automation_rules r on r.key = d.rule_key),
    'messages', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'rule', r.title, 'template', t.title, 'category', t.category,
        'status', q.status, 'due_at', coalesce(q.next_try, q.due_at), 'sent_at', q.sent_at, 'error', q.error,
        'test', q.test_send, 'created_at', q.created_at) order by q.created_at desc), '[]')
      from (select * from public.message_queue x where right(regexp_replace(x.phone, '\D', '', 'g'), 10) = digits order by x.created_at desc limit 100) q
      left join public.automation_rules r on r.key = q.rule_key
      left join lateral (select w.title, w.category from public.wa_templates w where w.key = q.template_key limit 1) t on true));
end $$;
revoke all on function public.wa_v3_person(text) from public, anon;
grant execute on function public.wa_v3_person(text) to authenticated;
