-- Module fillers for templates (Chirag, 2026-12-06).
-- 1. A filler can name a module: field:<key>@<0-5> (e.g. field:watched@1). Without @ it is the module the
--    message is about, else the module the student is on now (as before).
-- 2. New fillers: pdf (Opened / Not opened / No PDF) and assignment (Submitted / Not submitted / No assignment).
--    quiz_status reads as Passed / Tried, not passed yet / Not started / No quiz.
-- 3. field:watched is the number only ("31"): templates already write the % after the blank.
-- 4. wa_filler_catalog marks the per-module fillers ("module": true) so Studio asks for the module first.

alter function public.wa_student_field(text, uuid, uuid) rename to wa_student_field_v4;

create function public.wa_student_field(k text, uid uuid, ch uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare base text := k; m uuid; v text;
begin
  if uid is null then return null; end if;
  if k ~ '^[a-z_]+@[0-5]$' then
    base := split_part(k, '@', 1);
    select c.id into ch from public.chapters c
    where c.course_id = 'ai-for-students' and c.position = split_part(k, '@', 2)::int order by c.id limit 1;
    if ch is null then return null; end if;
  end if;
  if base not in ('watched', 'pdf', 'assignment', 'quiz_status') then return public.wa_student_field_v4(base, uid, ch); end if;
  m := coalesce(ch, public.wa_current_module(uid));
  if m is null then return null; end if;
  case base
  when 'watched' then v := coalesce(public.journey_module_pct(uid, m), 0)::text;
  when 'pdf' then
    v := case
      when not exists (select 1 from public.module_resources r where r.chapter_id = m) then 'No PDF'
      when exists (select 1 from public.resource_views rv join public.module_resources r on r.id = rv.resource_id
                   where r.chapter_id = m and rv.student_id = uid and (rv.opens > 0 or rv.downloads > 0)) then 'Opened'
      else 'Not opened' end;
  when 'assignment' then
    v := case
      when not exists (select 1 from public.assignments x where x.chapter_id = m and x.published) then 'No assignment'
      when exists (select 1 from public.assignment_submissions b join public.assignments x on x.id = b.assignment_id
                   where x.chapter_id = m and b.student_id = uid) then 'Submitted'
      else 'Not submitted' end;
  else
    v := public.wa_student_field_v4('quiz_status', uid, m);
    v := upper(left(v, 1)) || substr(v, 2);
  end case;
  return v;
end $$;
revoke all on function public.wa_student_field(text, uuid, uuid), public.wa_student_field_v4(text, uuid, uuid) from public, anon, authenticated;

do $$
declare d text;
begin
  d := pg_get_functiondef('public.wa_filler_catalog'::regproc);
  if position($q$'Watch % (current module)',       'example', '64%')$q$ in d) = 0
     or position($q$'Quiz status (current module)',   'example', 'not started')$q$ in d) = 0 then
    raise exception 'wa_filler_catalog: pattern not found'; end if;
  d := replace(d, $q$'Watch % (current module)',       'example', '64%')$q$,
                  $q$'Video watched (number only, add % in the text)', 'example', '64', 'module', true),
    jsonb_build_object('key', 'field:pdf', 'label', 'PDF status', 'example', 'Opened', 'module', true),
    jsonb_build_object('key', 'field:assignment', 'label', 'Assignment status', 'example', 'Submitted', 'module', true)$q$);
  d := replace(d, $q$'Quiz status (current module)',   'example', 'not started')$q$,
                  $q$'Quiz status', 'example', 'Passed', 'module', true)$q$);
  execute d;
end $$;
