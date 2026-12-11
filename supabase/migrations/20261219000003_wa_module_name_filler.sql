-- Module name filler for split modules reads "AI Creativity – Images" (base name + part name), and the
-- Studio filler list says what each module filler gives (Chirag, 2026-12-11).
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
  select n.num::int, n.part,
    case when n.part is null then n.title
         when n.sub is null then n.base
         else n.base || ' – ' || case when n.sub = upper(n.sub) then initcap(n.sub) else n.sub end end
  from n where n.position = p;
$$;
revoke all on function public.wa_module_meta(int) from public, anon, authenticated;

do $$
declare d text := pg_get_functiondef('public.wa_filler_catalog'::regproc);
begin
  if position($q$'Current module (number + name)', 'example', 'Module 2: Prompting'$q$ in d) = 0
     or position($q$'Current module name',            'example', 'Prompting'$q$ in d) = 0 then
    raise exception 'wa_filler_catalog: pattern not found'; end if;
  d := replace(d, $q$'Current module (number + name)', 'example', 'Module 2: Prompting'$q$,
                  $q$'Current module number (with part)', 'example', 'Module 2 – Part 1'$q$);
  d := replace(d, $q$'Current module name',            'example', 'Prompting'$q$,
                  $q$'Current module name',            'example', 'AI Creativity – Images'$q$);
  d := replace(d, $q$'Next module name',               'example', 'AI Art'$q$,
                  $q$'Next module name',               'example', 'AI Life Hacks'$q$);
  execute d;
end $$;
