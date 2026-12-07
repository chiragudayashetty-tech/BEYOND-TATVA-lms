-- Rollback for 20261213000001_wa_v3_hardening. Run only after Chirag's OK, in one transaction:
--   psql "$DB" -1 -f docs/rollback/20261213000001_wa_v3_hardening_down.sql
-- Restores every function to its 20261212000009 source. Keeps the new columns and their data (harmless when unused).
-- Switch the dynamic report rules Off first (Studio) so nothing is queued with a group.

drop function if exists public.wa_student_field(text, uuid, uuid);
alter function public.wa_student_field_v5(text, uuid, uuid) rename to wa_student_field;
create or replace function public.wa_v3_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cfg public.wa_settings; r public.automation_rules; st public.wa_rule_state; e public.wa_events; k public.wa_event_kinds;
  n int := 0; top bigint; who record; due timestamptz; occ text; today date := (now() at time zone 'Asia/Kolkata')::date;
  v_mode text; slot timestamptz; quiet timestamptz; d date;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('wa_v3_tick', 0)) then return 0; end if;
  select * into cfg from public.wa_settings for update;
  perform public.wa_payment_abandon_sweep();   -- cheap (indexed on open attempts), every minute
  if cfg.last_hourly is null or cfg.last_hourly < now() - interval '1 hour' then
    perform public.wa_sweep(cfg.last_sweep is distinct from today);
    update public.wa_settings set last_hourly = now(), last_sweep = today where true;
  end if;
  select coalesce(max(id), 0) into top from public.wa_events;
  for r in select * from public.automation_rules where engine = 'v3' and mode <> 'off' and archived_at is null and template_key is not null
           order by priority desc, key loop
    insert into public.wa_rule_state (rule_key, last_event) values (r.key,
      coalesce((select max(id) from public.wa_events where created_at < coalesce(r.enabled_at, now())
        - case when r.include_past then interval '3 days' else interval '0' end), 0))
    on conflict (rule_key) do nothing;
    select * into st from public.wa_rule_state where rule_key = r.key for update;
    v_mode := coalesce(r.timing ->> 'mode', case when r.event_kind is not null then 'after' end);
    if v_mode in ('after', 'before') then
      select * into k from public.wa_event_kinds where kind = r.event_kind;
      for e in select * from public.wa_events where kind = r.event_kind and id > st.last_event and id <= top order by id loop
        if k.param = 'pct' and coalesce(e.value, 0) <> coalesce((r.event_params ->> 'pct')::numeric, 0) then continue; end if;
        if k.param = 'min' and coalesce(e.value, -1) < coalesce((r.event_params ->> 'value')::numeric, 0) then continue; end if;
        if k.param = 'max' and coalesce(e.value, 1e9) > coalesce((r.event_params ->> 'value')::numeric, 1e9) then continue; end if;
        if r.event_params ->> 'module' ~ '^[0-5]$' and e.module is distinct from (r.event_params ->> 'module')::smallint then continue; end if;
        due := e.occurred_at + case when v_mode = 'before' then -1 else 1 end * make_interval(mins => coalesce((r.timing ->> 'minutes')::int, 0));
        if due < now() - interval '3 days' then continue; end if;   -- never send something days late
        if v_mode = 'before' and due < now() - interval '1 hour' then continue; end if;   -- a reminder after its moment is useless
        if k.scope = 'person' then
          n := n + public.wa_v3_enqueue(r, e.id, coalesce(e.student_id, case when e.kind = 'payment_success' then
            (select pu.claimed_by from public.purchases pu where pu.id::text = e.ref) end), e.lead_id, e.module, due, null, e.phone);
        else
          for who in select * from public.wa_universe() u
                     where (e.school_id is null and k.scope = 'everyone') or u.school_id = e.school_id loop
            n := n + public.wa_v3_enqueue(r, e.id, who.student_id, who.lead_id, e.module, due, null);
          end loop;
        end if;
      end loop;
      update public.wa_rule_state set last_event = greatest(st.last_event, top), last_run = now() where rule_key = r.key;
    elsif v_mode = 'once' then
      slot := (r.timing ->> 'at')::timestamptz;
      if slot is null or slot > now() or st.last_occ is not distinct from 'once' or slot < now() - interval '1 day' then continue; end if;
      for who in select * from public.wa_universe() loop
        n := n + public.wa_v3_enqueue(r, null, who.student_id, who.lead_id, null, slot, 'once');
      end loop;
      update public.wa_rule_state set last_occ = 'once', last_run = now() where rule_key = r.key;
    elsif v_mode in ('daily', 'weekly', 'monthly', 'check') then
      -- The set time is the earliest start: today's occurrence if its time has come, else yesterday's if that day
      -- was missed completely (engine down). Never more than one day back, never from before the rule was on.
      occ := null;
      for d in select x::date from unnest(array[today, today - 1]) x loop
        if (v_mode = 'weekly' and not extract(isodow from d)::smallint = any (coalesce(r.days, array[1]::smallint[])))
           or (v_mode = 'monthly' and extract(day from d) <> coalesce((r.timing ->> 'day')::int, 1)) then continue; end if;
        slot := (d + coalesce(r.at_time, '09:00')) at time zone 'Asia/Kolkata';
        if slot > now() then continue; end if;
        if d < today and slot < coalesce(r.enabled_at, '-infinity') then exit; end if;
        occ := to_char(d, 'YYYYMMDD');
        exit;
      end loop;
      if occ is null or (st.last_occ ~ '^[0-9]{8}$' and st.last_occ >= occ) then continue; end if;
      for who in select * from public.wa_universe() loop
        -- due = the slot itself (not now()), else wa_next_slot pushes it to the next day's slot.
        n := n + public.wa_v3_enqueue(r, null, who.student_id, who.lead_id, null, slot, occ);
      end loop;
      update public.wa_rule_state set last_occ = occ, last_run = now() where rule_key = r.key;
    elsif v_mode = 'inactivity' then
      if st.last_run > now() - interval '1 hour' then continue; end if;
      for who in select * from public.wa_universe() u where u.student_id is not null loop
        quiet := case r.timing ->> 'what'
          when 'login' then public.wa_login_at(who.student_id, false)
          when 'video' then (select max(lp.updated_at) from public.lesson_progress lp where lp.student_id = who.student_id)
          else greatest((select max(lp.updated_at) from public.lesson_progress lp where lp.student_id = who.student_id),
                        (select max(a.created_at) from public.quiz_attempts a where a.student_id = who.student_id),
                        (select max(b.submitted_at) from public.assignment_submissions b where b.student_id = who.student_id)) end;
        quiet := coalesce(quiet, (select p.created_at from public.profiles p where p.id = who.student_id));
        if quiet <= now() - make_interval(mins => coalesce((r.timing ->> 'minutes')::int, 10080)) then
          n := n + public.wa_v3_enqueue(r, null, who.student_id, who.lead_id, null, now(), 'q' || extract(epoch from quiet)::bigint);
        end if;
      end loop;
      update public.wa_rule_state set last_run = now() where rule_key = r.key;
    end if;
  end loop;
  return n;
end $function$

;

create or replace function public.wa_dispatch_v1(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare q public.message_queue; cfg public.wa_settings; t public.wa_templates; r public.automation_rules; reason text; dest text;
begin
 select * into q from public.message_queue where id=p_id and status='sending' for update;
 if not found then return null; end if;
 -- Serialize dispatch reservations across all workers, including test sends.
 perform pg_advisory_xact_lock(hashtextextended('wa_dispatch_rate',0));
 if (select count(*) from public.message_queue where dispatch_at > clock_timestamp()-interval '1 minute') >= 40 then
   update public.message_queue set status='queued',next_try=clock_timestamp()+interval '1 minute',attempts=greatest(0,attempts-1) where id=p_id;
   return null;
 end if;
 select * into strict cfg from public.wa_settings;
 select * into r from public.automation_rules where key=q.rule_key;
 select * into t from public.wa_templates where key=coalesce(q.template_key,r.template_key);
 perform pg_advisory_xact_lock(hashtextextended(q.phone,0));
 if coalesce(q.due_at,q.created_at) < now()-make_interval(hours=>coalesce(r.expiry_hours,24)) then reason:='Expired';
 elsif q.rule_key is not null and not r.enabled then reason:='Cancelled';
 elsif public.automation_dnc(q.phone) or exists(select from public.profiles p where p.id=q.student_id and (p.is_test or p.duplicate_of is not null or public.automation_dnc(public.automation_phone(p.guardian_phone)))) then reason:='Do not contact';
 elsif q.rule_key is not null and exists(select from public.message_queue other join public.automation_rules high on high.key=other.rule_key
 where other.phone=q.phone and other.id<>q.id and high.enabled and high.priority>r.priority and other.status in ('queued','sending','sent')
 and abs(extract(epoch from other.created_at-q.created_at))<3600 and other.test_send=q.test_send) then reason:='Higher priority message';
 elsif r.custom and not exists(select from public.custom_targets(r) x where x.student_id is not distinct from q.student_id and x.lead_id is not distinct from q.lead_id and public.automation_phone(x.phone)=q.phone) then reason:='Audience changed';
 elsif t.key is not null and (not t.active or cardinality(t.params)<>jsonb_array_length(q.params) or exists(select from jsonb_array_elements_text(q.params) v where trim(v)='' or v ~ '^(event:|input:|\{.+\}$)') or (t.header_type<>'none' and q.media_url is null)) then reason:='Check template mapping';
 elsif 'field:classmates'=any(t.params) and coalesce((select count(*) from public.profiles me join public.profiles peer on peer.school_id=me.school_id and peer.id<>me.id and not peer.is_test and peer.duplicate_of is null where me.id=q.student_id and public.journey_module_pct(peer.id,case when split_part(q.dedupe,':',3) ~ '^[0-9a-f-]{36}$' then split_part(q.dedupe,':',3)::uuid end)>=90),0)<3 then reason:='Fewer than three classmates finished';
 elsif public.wa_ist_hour() not between greatest(8,coalesce(r.from_hour,9)) and least(21,coalesce(r.to_hour,21))-1 then
 update public.message_queue set status='queued',attempts=greatest(0,attempts-1) where id=p_id; return null;
 elsif (cfg.test_mode or coalesce(r.test_only,false) or q.test_send) and cfg.test_phone is null then reason:='Set test number';
 elsif not cfg.test_mode and not coalesce(r.test_only,false) and not q.test_send and coalesce(t.category,'marketing')='marketing' and
 (select count(*) from public.message_queue m left join public.automation_rules ar on ar.key=m.rule_key left join public.wa_templates mt on mt.key=coalesce(m.template_key,ar.template_key)
 where m.phone=q.phone and not m.test_send and m.id<>q.id and coalesce(mt.category,'marketing')='marketing' and m.dispatch_at >= (date_trunc('day', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata'))>=cfg.daily_cap then reason:='Daily marketing limit';
 end if;
 if reason is not null then update public.message_queue set status='skipped',error=reason where id=p_id; return null; end if;
 update public.message_queue set test_send=cfg.test_mode or coalesce(r.test_only,false) or test_send,dispatch_at=now() where id=p_id;
 dest:=case when cfg.test_mode or coalesce(r.test_only,false) or q.test_send then cfg.test_phone else q.phone end;
 return jsonb_build_object('phone',dest,'test',cfg.test_mode or coalesce(r.test_only,false) or q.test_send);
end; $function$

;

create or replace function public.automation_claim(p_limit integer DEFAULT 50)
 RETURNS TABLE(id uuid, rule_key text, campaign text, phone text, name text, params jsonb, media_url text, tags text[], attributes jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  update public.message_queue q set status = 'skipped', error = 'Expired'
  where q.status in ('queued', 'sending') and coalesce(q.due_at,q.created_at) < now() - make_interval(hours=>coalesce((select expiry_hours from public.automation_rules where key=q.rule_key),24));
  update public.message_queue q set status = 'skipped', error = 'Do not contact'
  where q.status in ('queued','sending') and public.automation_dnc(q.phone);
  update public.message_queue q set status = 'skipped', error = 'Outcome unknown: check AiSensy before resending'
  where q.status = 'sending' and q.claimed_at < now() - interval '10 minutes' and q.dispatch_at >= q.claimed_at;
  return query
  with picked as (
    select q.id from public.message_queue q
    left join public.automation_rules r on r.key = q.rule_key
    where (q.rule_key is null or r.enabled)
      and coalesce(q.next_try,now())<=now() and public.wa_ist_hour() >= greatest(8,coalesce(r.from_hour,9)) and public.wa_ist_hour() < least(21,coalesce(r.to_hour,21)) and (q.status = 'queued' or (q.status = 'sending' and q.claimed_at < now() - interval '10 minutes'))
    order by r.priority desc nulls last,q.created_at
    limit least(greatest(coalesce(p_limit, 50), 1), 200)
    for update of q skip locked
  )
  update public.message_queue q set status = 'sending', claimed_at = now(), attempts = q.attempts + 1
  from picked
  where q.id = picked.id
  returning q.id, q.rule_key,
    coalesce((select t.campaign from public.wa_templates t where t.key = q.template_key),
             (select t.campaign from public.automation_rules r join public.wa_templates t on t.key = r.template_key where r.key = q.rule_key),
             (select r.campaign from public.automation_rules r where r.key = q.rule_key)),
    q.phone, q.name, q.params, q.media_url, q.tags, q.attributes;
end;
$function$

;

create or replace function public.wa_field_value(p_field text, p_student uuid, p_lead uuid, p_module smallint DEFAULT NULL::smallint, p_arg jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p public.profiles; l public.leads; ch uuid; st record; v jsonb;
begin
  if p_student is not null then select * into p from public.profiles where id = p_student; end if;
  if p_lead is not null then select * into l from public.leads where id = p_lead;
  elsif p_student is not null then select * into l from public.leads where student_id = p_student order by created_at limit 1; end if;
  if p_module is not null then ch := public.wa_chapter_of(p_module); end if;
  v := case p_field
    when 'school' then to_jsonb(coalesce(p.school_id::text, (select s.id::text from public.schools s where s.name = l.school_name limit 1)))
    when 'batch' then to_jsonb((select public.batch_number_for('ai-for-students', ca.granted_at) from public.course_access ca where ca.student_id = p.id and ca.course_id = 'ai-for-students'))
    when 'grade' then to_jsonb(coalesce(p.grade, l.grade))
    when 'section' then to_jsonb(nullif(coalesce(p.section, l.section), ''))
    when 'source' then to_jsonb(nullif(coalesce(l.source, p.signup_source), ''))
    when 'lead_stage' then to_jsonb(nullif(l.status, ''))
    when 'days_since_registered' then to_jsonb(public.wa_since(coalesce(p.created_at, l.created_at), 'days'))
    when 'days_since_first_login' then to_jsonb(public.wa_since(public.wa_login_at(p.id, true), 'days'))
    when 'days_since_last_login' then to_jsonb(public.wa_since(public.wa_login_at(p.id, false), 'days'))
    when 'days_since_learning' then to_jsonb(public.wa_since(greatest(
        (select max(lp.updated_at) from public.lesson_progress lp where lp.student_id = p.id),
        (select max(a.created_at) from public.quiz_attempts a where a.student_id = p.id),
        (select max(s.submitted_at) from public.assignment_submissions s where s.student_id = p.id)), 'days'))
    when 'hours_since_video' then to_jsonb(public.wa_since((select max(lp.updated_at) from public.lesson_progress lp where lp.student_id = p.id), 'hours'))
    when 'paid' then to_jsonb(public.wa_paid(p.id, l.id))
    when 'enrolled' then to_jsonb(p.id is not null and exists (select 1 from public.course_access ca where ca.student_id = p.id))
    when 'current_module' then to_jsonb(public.wa_module_of(public.wa_current_module(p.id)))
    when 'module_unlocked' then case when ch is null or p.id is null then null else to_jsonb(public.chapter_release_for(ch, p.id) <= now()) end
    when 'video_pct' then case when ch is null or p.id is null then null else to_jsonb(coalesce(public.journey_module_pct(p.id, ch), 0)) end
    when 'quiz_status' then case when ch is null or p.id is null then null else to_jsonb(case
        when not exists (select 1 from public.quizzes q where q.chapter_id = ch and q.published) then 'none'
        when exists (select 1 from public.quiz_attempts a join public.quizzes q on q.id = a.quiz_id where q.chapter_id = ch and a.student_id = p.id and a.passed) then 'passed'
        when exists (select 1 from public.quiz_attempts a join public.quizzes q on q.id = a.quiz_id where q.chapter_id = ch and a.student_id = p.id) then 'tried'
        else 'not_started' end) end
    when 'quiz_score' then to_jsonb((select max(round(100.0 * a.score / nullif(a.total, 0))) from public.quiz_attempts a join public.quizzes q on q.id = a.quiz_id
        where q.chapter_id = ch and a.student_id = p.id))
    when 'assignment_status' then case when ch is null or p.id is null then null else to_jsonb(case
        when not exists (select 1 from public.assignments x where x.chapter_id = ch and x.published) then 'none'
        when exists (select 1 from public.assignment_submissions b join public.assignments x on x.id = b.assignment_id where x.chapter_id = ch and b.student_id = p.id and b.status = 'graded') then 'graded'
        when exists (select 1 from public.assignment_submissions b join public.assignments x on x.id = b.assignment_id where x.chapter_id = ch and b.student_id = p.id) then 'submitted'
        else 'pending' end) end
    when 'modules_completed' then case when p.id is null then null else to_jsonb((select count(*) from public.chapters c, lateral public.journey_module_state(p.id, c.id) s
        where c.course_id = 'ai-for-students' and c.position between 0 and 5 and s.pct >= 90 and s.quiz_ok and s.asg_ok)) end
    when 'ai_points' then case when p.id is null then null else to_jsonb((public.student_xp(p.id) ->> 'total')::int) end
    when 'school_rank' then to_jsonb(nullif(public.wa_student_field('school_rank', p.id, null), '')::int)
    when 'streak_weeks' then case when p.id is null then null else to_jsonb(public.wa_streak_weeks(p.id)) end
    when 'course_completed' then case when p.id is null then null else to_jsonb(exists (select 1 from public.wa_events e where e.kind = 'course_completed' and e.student_id = p.id)) end
    when 'has_certificate' then case when p.id is null then null else to_jsonb(exists (select 1 from public.certificates c where c.student_id = p.id)) end
    when 'has_student_phone' then to_jsonb(public.wa_student_phone(p.id) is not null)
    when 'has_parent_phone' then to_jsonb(public.automation_phone(coalesce(l.phone, p.guardian_phone)) is not null)
    when 'opted_out' then to_jsonb(coalesce(l.do_not_contact, false) or public.automation_dnc(public.automation_phone(coalesce(l.phone, p.guardian_phone)))
        or public.automation_dnc(public.wa_student_phone(p.id)))
    when 'school_price' then to_jsonb((select s.price_inr from public.schools s where s.id = p.school_id))
    when 'hours_to_offer_end' then to_jsonb((select floor(extract(epoch from s.offer_ends_at - now()) / 3600) from public.schools s where s.id = p.school_id and s.offer_ends_at > now()))
    when 'templates_sent' then (select coalesce(jsonb_agg(distinct q.template_key), '[]') from public.message_queue q
        where q.status = 'sent' and not q.test_send and q.template_key is not null
          and ((p.id is not null and q.student_id = p.id) or (l.id is not null and q.lead_id = l.id))
          and (p_arg ->> 'days' is null or q.sent_at > now() - make_interval(days => (p_arg ->> 'days')::int)))
  end;
  return case when v = 'null'::jsonb then null else v end;
end $function$

;

create or replace function public.wa_filler_catalog()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  return jsonb_build_array(
    jsonb_build_object('key', '{student_name}',         'label', 'Student full name',              'example', 'Asha Rao'),
    jsonb_build_object('key', '{student_first}',        'label', 'Student first name',             'example', 'Asha'),
    jsonb_build_object('key', '{parent_name}',          'label', 'Parent name',                    'example', 'Ravi'),
    jsonb_build_object('key', '{school}',               'label', 'School',                         'example', 'SVVN School'),
    jsonb_build_object('key', '{grade}',                'label', 'Class',                          'example', '8'),
    jsonb_build_object('key', 'field:school_batch_name','label', 'Batch (school + class)',          'example', 'SVVN School – Class 8'),
    jsonb_build_object('key', 'field:batch_start',      'label', 'Batch start date',               'example', 'Sun 06 Dec'),
    jsonb_build_object('key', 'field:module_label',     'label', 'Current module (number + name)', 'example', 'Module 2: Prompting'),
    jsonb_build_object('key', 'field:module_title',     'label', 'Current module name',            'example', 'Prompting'),
    jsonb_build_object('key', 'field:next_title',       'label', 'Next module name',               'example', 'AI Art'),
    jsonb_build_object('key', 'field:next_date',        'label', 'Next module date',               'example', 'Sun 13 Dec'),
    jsonb_build_object('key', 'field:watched',          'label', 'Video watched (number only, add % in the text)', 'example', '64', 'module', true),
    jsonb_build_object('key', 'field:pdf', 'label', 'PDF status', 'example', 'Opened', 'module', true),
    jsonb_build_object('key', 'field:assignment', 'label', 'Assignment status', 'example', 'Submitted', 'module', true),
    jsonb_build_object('key', 'field:overall_watched',  'label', 'Watch % (whole course so far)',  'example', '72%'),
    jsonb_build_object('key', 'field:modules_done',     'label', 'Modules completed',              'example', '2 of 6'),
    jsonb_build_object('key', 'field:m0',               'label', 'Module 0 status line',           'example', 'Module 0 watched. Take the quiz.'),
    jsonb_build_object('key', 'field:quiz_status',      'label', 'Quiz status', 'example', 'Passed', 'module', true),
    jsonb_build_object('key', 'field:quizzes',          'label', 'Quizzes passed',                 'example', '3'),
    jsonb_build_object('key', 'field:pending',          'label', 'What is pending',                'example', 'Module 2 quiz and assignment'),
    jsonb_build_object('key', 'field:assignments',      'label', 'Assignments submitted',          'example', '2'),
    jsonb_build_object('key', 'field:points',           'label', 'AI points',                      'example', '340'),
    jsonb_build_object('key', 'field:school_rank',      'label', 'Rank in school',                 'example', '3'),
    jsonb_build_object('key', 'field:overall_rank',     'label', 'Rank overall',                   'example', '12'),
    jsonb_build_object('key', 'field:days',             'label', 'Days since joining',             'example', '9'),
    jsonb_build_object('key', 'field:login',            'label', 'Login (email or phone)',         'example', 'asha@gmail.com'),
    jsonb_build_object('key', 'field:amount', 'label', 'Payment amount (₹)', 'example', '499'),
    jsonb_build_object('key', 'field:receipt', 'label', 'Payment ID', 'example', 'pay_Nx8Kq2LmR1'),
    jsonb_build_object('key', 'field:link',             'label', 'Course link',                    'example', 'https://learn.beyondtatva.in/course')
  );
end $function$

;

create or replace function public.wa_v3_catalog()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    'settings', (select jsonb_build_object('test_mode', c.test_mode, 'has_test_phone', c.test_phone is not null, 'new_rule_cap', c.new_rule_cap, 'marketing_cap', c.marketing_cap,
                 'utility_cap', c.utility_cap, 'weekly_cap', c.weekly_cap, 'school_from', c.school_from, 'school_to', c.school_to,
                 'school_days', to_jsonb(c.school_days)) from public.wa_settings c limit 1),
    'timings', '["after","before","once","daily","weekly","monthly","check","inactivity"]'::jsonb,
    'frequencies', '["once_per_person","once_per_event","once_per_module","recurring"]'::jsonb,
    'purposes', '["conversion","learning","service"]'::jsonb,
    'operators', '{"number":["eq","neq","gt","lt","between","empty","not_empty"],"list":["contains","not_contains","empty","not_empty"],"bool":["eq","neq","empty","not_empty"],"text":["eq","neq","contains","not_contains","empty","not_empty"],"enum":["eq","neq","contains","not_contains","empty","not_empty"]}'::jsonb);
end $function$

;

create or replace function public.wa_v3_check(p_key text)
 RETURNS TABLE(student_id uuid, lead_id uuid, name text, phone text, role text, lang text, template_key text, reason text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$

;

create or replace function public.wa_v3_preview(p_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare res jsonb; r public.automation_rules; who record; t public.wa_templates; params jsonb; txt text;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  select * into r from public.automation_rules where key = p_key and engine = 'v3';
  if r.key is null then raise exception 'Unknown rule'; end if;
  select * into who from public.wa_v3_check(p_key) where reason is null order by name limit 1;
  if who.template_key is not null then
    select * into t from public.wa_templates where key = who.template_key;
    params := coalesce(public.wa_render_params(t, r.send_values, '[]', who.lead_id, who.student_id,
      public.wa_chapter_of(case when r.event_params ->> 'module' ~ '^[0-5]$' then (r.event_params ->> 'module')::smallint end)), '[]');
    txt := t.body;
    for i in reverse jsonb_array_length(params)..1 loop
      txt := replace(txt, '{{' || i || '}}', coalesce(nullif(params ->> (i - 1), ''), '[missing]'));
    end loop;
  end if;
  with wa_v3_preview_x as (select * from public.wa_v3_check(p_key))
  select jsonb_build_object(
    'count', (select count(*) from wa_v3_preview_x where reason is null),
    'people', (select count(distinct coalesce(student_id, lead_id)) from wa_v3_preview_x where reason is null),
    'by_role', (select coalesce(jsonb_object_agg(role, n), '{}') from (select role, count(*) n from wa_v3_preview_x where reason is null group by role) a),
    'sample', (select coalesce(jsonb_agg(nm), '[]') from (select split_part(name, ' ', 1) nm from wa_v3_preview_x where reason is null order by name limit 5) s),
    'excluded', (select coalesce(jsonb_agg(jsonb_build_object('reason', reason, 'count', n) order by n desc), '[]')
                 from (select reason, count(*) n from wa_v3_preview_x where reason is not null group by reason) e),
    'message', case when who.template_key is null then null else jsonb_build_object(
      'name', split_part(who.name, ' ', 1), 'role', who.role, 'lang', who.lang, 'template_key', who.template_key,
      'text', txt, 'params', params, 'ready', not exists (select from jsonb_array_elements_text(params) v where trim(v) = '')) end)
  into res;
  return res;
end $function$

;

create or replace function public.wa_v3_test_send(p_key text, p_student uuid DEFAULT NULL::uuid, p_lead uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$

;

create or replace function public.admin_wa_v3_save(p jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$

;

create or replace function public.admin_wa_v3_set_mode(p_key text, p_mode text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  if p_mode not in ('off', 'test', 'on') then raise exception 'Mode must be off, test or on'; end if;
  update public.automation_rules set mode = p_mode where key = p_key and engine = 'v3' and archived_at is null;
  if not found then raise exception 'Unknown or archived rule'; end if;
  return p_mode;
end $function$

;

create or replace function public.wa_tree_error(p_tree jsonb, p_depth integer DEFAULT 1)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare item jsonb; f public.wa_fields; err text; ops text[];
begin
  if p_tree is null or p_tree = '{}'::jsonb then return null; end if;
  if jsonb_typeof(p_tree) <> 'object' then return 'Each condition must be an object'; end if;
  if p_depth > 4 then return 'Conditions can be nested 3 levels deep at most'; end if;
  if p_tree ? 'all' or p_tree ? 'any' then
    if jsonb_typeof(coalesce(p_tree -> 'all', p_tree -> 'any')) <> 'array' or jsonb_array_length(coalesce(p_tree -> 'all', p_tree -> 'any')) = 0 then
      return 'A group needs at least one condition'; end if;
    for item in select * from jsonb_array_elements(coalesce(p_tree -> 'all', p_tree -> 'any')) loop
      err := public.wa_tree_error(item, p_depth + 1);
      if err is not null then return err; end if;
    end loop;
    return null;
  end if;
  select * into f from public.wa_fields where key = p_tree ->> 'field';
  if f.key is null then return 'Unknown field: ' || coalesce(p_tree ->> 'field', '(none)'); end if;
  ops := case f.type when 'number' then array['eq','neq','gt','lt','between','empty','not_empty']
                     when 'list' then array['contains','not_contains','empty','not_empty']
                     when 'bool' then array['eq','neq','empty','not_empty']
                     else array['eq','neq','contains','not_contains','empty','not_empty'] end;
  if not (p_tree ->> 'op') = any (ops) then return f.label || ': operator not allowed'; end if;
  if p_tree ->> 'op' not in ('empty', 'not_empty') and not p_tree ? 'value' then return f.label || ': enter a value'; end if;
  if p_tree ->> 'op' = 'between' and (jsonb_typeof(p_tree -> 'value') <> 'array' or jsonb_array_length(p_tree -> 'value') <> 2) then
    return f.label || ': between needs two numbers'; end if;
  if f.needs_module and coalesce(p_tree ->> 'module', '') !~ '^([0-5]|event)$' then return f.label || ': choose a module'; end if;
  return null;
end $function$

;

create or replace function public.wa_eval(p_tree jsonb, p_student uuid, p_lead uuid, p_event_module smallint DEFAULT NULL::smallint)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  m := case when p_tree ->> 'module' = 'event' then p_event_module
            when p_tree ->> 'module' ~ '^[0-5]$' then (p_tree ->> 'module')::smallint end;
  return public.wa_cmp(public.wa_field_value(p_tree ->> 'field', p_student, p_lead, m,
           jsonb_strip_nulls(jsonb_build_object('days', p_tree -> 'days'))), p_tree ->> 'op', p_tree -> 'value');
end $function$

;

create or replace function public.wa_cmp(v jsonb, op text, target jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare blank boolean := v is null or v in ('""'::jsonb, '[]'::jsonb, 'null'::jsonb);
begin
  if op = 'empty' then return blank; end if;
  if op = 'not_empty' then return not blank; end if;
  if blank or target is null then return false; end if;
  if jsonb_typeof(v) = 'array' then
    return case op when 'contains' then v ? (target #>> '{}') when 'not_contains' then not v ? (target #>> '{}') else false end;
  end if;
  if jsonb_typeof(v) = 'number' then
    return case op
      when 'eq' then (v #>> '{}')::numeric = (target #>> '{}')::numeric
      when 'neq' then (v #>> '{}')::numeric <> (target #>> '{}')::numeric
      when 'gt' then (v #>> '{}')::numeric > (target #>> '{}')::numeric
      when 'lt' then (v #>> '{}')::numeric < (target #>> '{}')::numeric
      when 'between' then (v #>> '{}')::numeric between (target ->> 0)::numeric and (target ->> 1)::numeric
      else false end;
  end if;
  return case op
    when 'eq' then lower(v #>> '{}') = lower(target #>> '{}')
    when 'neq' then lower(v #>> '{}') <> lower(target #>> '{}')
    when 'contains' then strpos(lower(v #>> '{}'), lower(target #>> '{}')) > 0
    when 'not_contains' then strpos(lower(v #>> '{}'), lower(target #>> '{}')) = 0
    else false end;
exception when others then return false;   -- a malformed value never matches and never stops other rules
end $function$

;

create or replace function public.wa_stamp_queue()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 new.test_send:=new.test_send or (select test_mode from public.wa_settings where id)
 or coalesce((select test_only from public.automation_rules where key=new.rule_key),false);
 if public.automation_dnc(new.phone) or exists(select from public.profiles p where p.id=new.student_id
 and (p.is_test or p.duplicate_of is not null or public.automation_dnc(public.automation_phone(p.guardian_phone)))) then
 new.status:='skipped';new.error:='Do not contact';
 end if;
 return new;
end; $function$

;

create or replace function public.wa_delay(p_id uuid, p_at timestamp with time zone, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare q public.message_queue;
begin
  update public.message_queue set status = 'queued', next_try = p_at, due_at = p_at, attempts = greatest(0, attempts - 1), error = null
  where id = p_id returning * into q;
  perform public.wa_decide(q.rule_key, q.id, q.event_id, q.student_id, q.lead_id, q.phone, 'delayed',
    p_reason || ': moved to ' || to_char(p_at at time zone 'Asia/Kolkata', 'DD Mon HH24:MI') || ' IST');
end $function$

;

create or replace function public.wa_v3_enqueue(p_rule automation_rules, p_event bigint, p_student uuid, p_lead uuid, p_module smallint, p_due timestamp with time zone, p_occ text, p_phone text DEFAULT NULL::text, p_values jsonb DEFAULT '[]'::jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare rcp record; who text := coalesce(p_student::text, p_lead::text, p_phone); dd text; why text; tk text; t public.wa_templates;
  w record; params jsonb; n int := 0; due timestamptz := public.wa_next_slot(p_due, p_rule.at_time);
begin
  for rcp in select * from public.wa_recipients(p_rule, p_student, p_lead, p_phone) loop
    dd := left(case p_rule.frequency
      when 'once_per_person' then 'v3:' || who
      when 'once_per_module' then 'v3:' || who || ':m' || coalesce(p_module::text, '-')
      when 'once_per_event' then 'v3:' || coalesce('e' || p_event, p_occ) || ':' || who
      else 'v3:' || who || ':' || coalesce('e' || p_event, p_occ) end || ':' || rcp.role, 120);
    if exists (select 1 from public.message_queue q where q.rule_key = p_rule.key and q.dedupe = dd) then continue; end if;
    why := public.wa_rule_block(p_rule, p_student, p_lead, p_module, rcp.phone);
    tk := public.wa_template_for(p_rule.template_key, rcp.lang);
    if why is null and tk is null then why := 'No ' || case rcp.lang when 'kn' then 'Kannada' else 'English' end || ' version of this template'; end if;
    if why is not null then
      -- Logged once per event (time-based rules re-check every run, so only event rules log a miss).
      if p_event is not null then perform public.wa_decide(p_rule.key, null, p_event, p_student, p_lead, rcp.phone, 'skipped', why); end if;
      continue;
    end if;
    select * into t from public.wa_templates where key = tk;
    params := public.wa_render_params(t, p_rule.send_values, coalesce(p_values, '[]'), p_lead, p_student, public.wa_chapter_of(p_module));
    select * into w from public.wa_person(p_lead, p_student);
    insert into public.message_queue (rule_key, template_key, dedupe, phone, name, params, lead_id, student_id, status, due_at, next_try,
      media_url, tags, attributes, event_id, module, recipient_role)
    values (p_rule.key, tk, dd, rcp.phone, left(rcp.name, 80), coalesce(params, '[]'), coalesce(p_lead, w.lead_id), p_student, 'queued', due,
      case when due > now() then due end, coalesce(p_rule.media_url, t.media_url),
      array_remove(array[nullif(w.school, ''), w.stage, 'lms'], null),
      coalesce(jsonb_strip_nulls(jsonb_build_object('student', nullif(w.student_name, ''), 'school', nullif(w.school, ''), 'grade', w.grade, 'stage', w.stage)), '{}'),
      p_event, p_module, rcp.role)
    on conflict do nothing;
    if found then n := n + 1; end if;
  end loop;
  return n;
end $function$

;

create or replace function public.wa_dispatch(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare q public.message_queue; cfg public.wa_settings; r public.automation_rules; t public.wa_templates; why text;
  ist timestamp := public.wa_ist_now(); day0 timestamptz := date_trunc('day', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata'; s_from time; s_to time; used int; cap int; nxt timestamptz;
begin
  select * into q from public.message_queue where id = p_id and status = 'sending';
  if not found then return null; end if;
  select * into cfg from public.wa_settings;
  select * into r from public.automation_rules where key = q.rule_key;
  select * into t from public.wa_templates where key = coalesce(q.template_key, r.template_key);
  if q.test_send then return public.wa_dispatch_v2(p_id); end if;
  perform pg_advisory_xact_lock(hashtextextended(q.phone, 0));
  -- v3: everything re-checked right before sending (also in test mode, so a test shows the real decision).
  if r.engine = 'v3' then
    why := public.wa_rule_block(r, q.student_id, q.lead_id, q.module, q.phone, q.id);
    if why is null and q.event_id is not null and exists (select 1 from public.wa_events e join public.schools s on s.id = e.school_id
        where e.id = q.event_id and e.kind = 'offer_expiry' and s.offer_ends_at is distinct from e.occurred_at) then why := 'Offer date changed'; end if;
    if why is not null then
      update public.message_queue set status = 'skipped', error = left('Cancelled: ' || why, 300) where id = p_id;
      return null;
    end if;
  end if;
  if cfg.test_mode or coalesce(r.test_only, false) then return public.wa_dispatch_v2(p_id); end if;
  -- School hours: never to a student's own number while school is on (per-school hours override the default).
  if q.recipient_role = 'student' then
    select coalesce(s.school_from, cfg.school_from), coalesce(s.school_to, cfg.school_to) into s_from, s_to
      from public.profiles p left join public.schools s on s.id = p.school_id where p.id = q.student_id;
    s_from := coalesce(s_from, cfg.school_from); s_to := coalesce(s_to, cfg.school_to);
    if extract(isodow from ist)::smallint = any (cfg.school_days) and ist::time >= s_from and ist::time < s_to then
      perform public.wa_delay(p_id, (ist::date + s_to) at time zone 'Asia/Kolkata', 'School hours');
      return null;
    end if;
  end if;
  -- Daily caps per number, each message counted: marketing and utility separately (D6: over the cap → next day).
  cap := case when t.category = 'utility' then cfg.utility_cap else cfg.marketing_cap end;
  select count(*) into used from public.message_queue m
    left join public.automation_rules ar on ar.key = m.rule_key
    left join public.wa_templates mt on mt.key = coalesce(m.template_key, ar.template_key)
  where m.phone = q.phone and m.id <> q.id and not m.test_send and m.status in ('sending', 'sent')
    and m.dispatch_at >= day0
    and coalesce(mt.category, 'marketing') = coalesce(t.category, 'marketing');
  if used >= cap then
    nxt := (((day0 at time zone 'Asia/Kolkata')::date + 1) + greatest(coalesce(r.at_time, '09:00'), '09:00'::time)) at time zone 'Asia/Kolkata';
    perform public.wa_delay(p_id, nxt, 'Daily ' || coalesce(t.category, 'marketing') || ' limit (' || cap || ')');
    return null;
  end if;
  return public.wa_dispatch_v2(p_id);
end $function$

;

create or replace function public.wa_validate_template()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare slots int[]; expected int[];
begin
 if jsonb_typeof(new.variable_options) is distinct from 'array' then raise exception 'Variable options must be a list'; end if;
 if exists(select from jsonb_array_elements(new.variable_options) o where jsonb_typeof(o)<>'object'
   or (o ? 'max_len' and (coalesce(o->>'max_len','') !~ '^([1-9]|[1-5][0-9]|60)$'))
   or length(coalesce(o->>'fallback_en',''))>60 or length(coalesce(o->>'fallback_kn',''))>60)
 then raise exception 'Use a character limit from 1 to 60 and fallbacks up to 60 characters';end if;
 if new.body='' then return new; end if;
 select array_agg(distinct m[1]::int order by m[1]::int) into slots from regexp_matches(new.body,'\{\{([0-9]+)\}\}','g') m;
 select array_agg(i order by i) into expected from generate_series(1,cardinality(new.params)) i;
 if slots is distinct from expected then raise exception 'Map one field for each numbered blank in the approved text'; end if;
 return new;
end; $function$

;

create or replace function public.wa_render_params(t wa_templates, inputs jsonb, event_values jsonb, lead uuid, student uuid, chapter uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select coalesce(jsonb_agg(left(trim(regexp_replace(coalesce(nullif(case
   when p ~ '^event:[1-9][0-9]?$' then event_values->>(split_part(p,':',2)::int-1)
   when p='field:m0' then public.wa_m0_line(student,t.language)
   when p like 'field:%' then public.wa_student_field(substr(p,7),student,chapter)
   when p='event:digest' and jsonb_array_length(event_values)>=5 then concat_ws(' | ','ವೀಡಿಯೊ '||(event_values->>2),'ಕ್ವಿಜ್ '||(event_values->>3),'ಅಸೈನ್‌ಮೆಂಟ್ '||(event_values->>4))
   when p like 'input:%' then inputs->>substr(p,7)
   when p='event:digest' then null
   else public.wa_fill(p,w.parent_name,w.student_name,w.school,w.grade,w.stage)
 end,''),nullif(t.variable_options->(i::int-1)->>('fallback_'||t.language),''),''),'[[:space:]]+',' ','g')),
 least(60,greatest(1,coalesce((t.variable_options->(i::int-1)->>'max_len')::int,60)))) order by i),'[]')
 from unnest(t.params) with ordinality u(p,i) left join public.wa_person(lead,student) w on true;
$function$

;

drop function if exists public.wa_render_params(public.wa_templates, jsonb, jsonb, uuid, uuid, uuid, bigint);
drop function if exists public.wa_v3_module_preview(text, int);
drop function if exists public.wa_report(int);
drop function if exists public.wa_rule_next_at(public.automation_rules);
drop function if exists public.wa_template_warnings(public.wa_templates);
drop function if exists public.wa_mapping_problem(public.wa_templates, jsonb, text);
drop function if exists public.wa_rule_media(public.automation_rules, public.wa_templates, smallint);
drop function if exists public.wa_rule_block_now(public.automation_rules, uuid, text);
drop function if exists public.wa_event_payment(bigint, text);
drop function if exists public.wa_module_pct_exact(uuid, uuid);
drop function if exists public.wa_price_for(uuid, uuid);
-- checkout_price_inr is kept: /api/create-order and /unlock call it. Revert those files first if you drop it.
drop trigger if exists validate_wa_template on public.wa_templates;
create trigger validate_wa_template before insert or update of body, params, variable_options on public.wa_templates
  for each row execute function public.wa_validate_template();
drop index if exists public.message_queue_group_live_idx;
drop table if exists public.wa_event_waits;
delete from public.wa_fields where key = 'price' and not exists (select 1 from public.automation_rules r where r.cond_tree::text like '%"price"%' or r.stop_tree::text like '%"price"%');
