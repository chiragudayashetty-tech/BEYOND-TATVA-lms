-- Automations follow the new module list (Chirag, 2026-12-11).
-- 1. Modules now run to position 6+ (Business & Earn with AI). Every WhatsApp rule, filler and check that
--    was limited to positions 0-5 now takes 0-12 (Studio allows 12 weeks).
-- 2. A module split into parts keeps one module number, like the student pages:
--    "AI Creativity: Part 1 – AI Image Creation" is Module 2 – Part 1, and the next module is not pushed up.
--    Fillers: module_label / module_number / next_number give "Module 2 – Part 1" / "2 – Part 1",
--    module_title / next_title give the part's own name ("AI Image Creation") when the title has one.

-- Number, part and display name of each module, from titles in position order.
create or replace function public.wa_module_meta(p int)
returns table (num int, part int, name text)
language sql stable security definer set search_path = '' as $$
  with c as (
    select position, title,
      (regexp_match(title, ':\s*Part\s*(\d+)', 'i'))[1]::int as part,
      case when title ~* ':\s*Part\s*\d+' then trim(regexp_replace(title, ':\s*Part\s*\d+.*$', '', 'i')) end as base,
      nullif(trim(regexp_replace(substring(title from '(?i):\s*Part\s*\d+(.*)$'), '^[\s\-–—:]+', '')), '') as sub
    from public.chapters where course_id = 'ai-for-students' and position >= 0),
  f as (select c.*, coalesce(c.part is not null and c.base = lag(c.base) over (order by c.position), false) as cont from c),
  n as (select f.*, (min(position) over ()) - 1 + count(*) filter (where not cont) over (order by position) as num from f)
  select n.num::int, n.part, coalesce(n.sub, n.title) from n where n.position = p;
$$;
revoke all on function public.wa_module_meta(int) from public, anon, authenticated;

create or replace function public.wa_module_label(p int) returns text
language sql stable security definer set search_path = '' as $$
  select m.num::text || case when m.part is not null then ' – Part ' || m.part else '' end
  from public.wa_module_meta(p) m;
$$;
revoke all on function public.wa_module_label(int) from public, anon, authenticated;

-- Widen 0-5 to 0-12 in every public function that still has it.
do $$
declare r record; d text; n int := 0;
begin
  for r in select p.oid from pg_proc p join pg_namespace s on s.oid = p.pronamespace
           where s.nspname = 'public' and p.prokind = 'f'
             and (pg_get_functiondef(p.oid) like '%[0-5]%' or pg_get_functiondef(p.oid) ~ 'between 0 and 5\M') loop
    d := pg_get_functiondef(r.oid);
    d := replace(d, '[0-5]', '([0-9]|1[0-2])');
    d := regexp_replace(d, 'between 0 and 5\M', 'between 0 and 12', 'g');
    execute d; n := n + 1;
  end loop;
  if n = 0 then raise exception 'wa_module_names: no function had 0-5'; end if;
end $$;

alter table public.automation_rules drop constraint if exists automation_rules_aud_module_check;
alter table public.automation_rules add constraint automation_rules_aud_module_check check (aud_module between 0 and 12);

-- Fillers with the new numbering and names.
alter function public.wa_student_field(text, uuid, uuid) rename to wa_student_field_v6;

create function public.wa_student_field(k text, uid uuid, ch uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare base text := split_part(k, '@', 1); v text; p int; m uuid;
begin
  if base not in ('module_label', 'module_number', 'module_title', 'next_number', 'next_title') then
    return public.wa_student_field_v6(k, uid, ch); end if;
  if base like 'next_%' then
    v := public.wa_student_field_v6('next_number', uid, ch);
    if v !~ '^\d+$' then return case when base = 'next_title' then public.wa_student_field_v6(k, uid, ch) else v end; end if;
    p := v::int;
  else
    if k ~ '@\d+$' then p := split_part(k, '@', 2)::int;
    else
      if uid is null then return null; end if;
      m := coalesce(ch, public.wa_current_module(uid));
      select c.position into p from public.chapters c where c.id = m;
    end if;
    if p is null then return null; end if;
  end if;
  return case base
    when 'module_label' then 'Module ' || public.wa_module_label(p)
    when 'module_title' then (select name from public.wa_module_meta(p))
    when 'next_title'   then (select name from public.wa_module_meta(p))
    else public.wa_module_label(p) end;
end $$;
revoke all on function public.wa_student_field(text, uuid, uuid), public.wa_student_field_v6(text, uuid, uuid) from public, anon, authenticated;
