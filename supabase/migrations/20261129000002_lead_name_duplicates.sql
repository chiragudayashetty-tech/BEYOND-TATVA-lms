-- Same child, two leads (2026-11-29). A parent fills the workshop form with one number and pays on /pay with
-- another (e.g. father's number on the form, mother's number when paying). The second lead has no school and reached the
-- Leads Tracker as a new row, again and again. Names alone can't decide (two Dhanyas in one school), so:
--   • a lead from the website or /pay (not one typed in the sheet or Studio) whose student name, when it first
--     appears, matches an OLDER lead with a different phone (grade and school not in conflict)
--     is put on hold: kept out of the Leads Tracker and shown in Studio → Pipeline → Duplicates;
--   • Studio decides: "Same child" merges it into the chosen lead (admin_merge_leads), "Different children"
--     releases it and it is never held again.
-- Same phone is unchanged (already handled by phone matching). Nothing is ever merged automatically.

alter table public.leads
  add column dup_hold boolean not null default false,
  add column dup_candidates uuid[],
  add column dup_reviewed boolean not null default false;
create index leads_dup_hold_idx on public.leads (course_id) where dup_hold;

create or replace function public.lead_name_key_(p text) returns text
language sql immutable set search_path = '' as $$
  select nullif(lower(regexp_replace(regexp_replace(trim(coalesce(p, '')), '[^[:alnum:][:space:]]', '', 'g'), '\s+', ' ', 'g')), '')
$$;

create or replace function public.leads_flag_name_duplicate_() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_name text := public.lead_name_key_(new.student_name); v_ids uuid[];
begin
  if new.dup_reviewed or new.dup_hold or v_name is null or new.book <> 'tracker' then return new; end if;
  -- Only leads that arrive by themselves (/pay, website chat, schools form). Rows typed in the sheet or Studio
  -- are already in front of staff: never hide them.
  if new.source not in ('pay-page', 'loki', 'schools') then return new; end if;
  -- Later edits: only when the name first appears (a /pay lead gets it at sign-up), not on every rename.
  if tg_op = 'UPDATE' and public.lead_name_key_(old.student_name) is not null then return new; end if;
  select array_agg(o.id order by o.created_at) into v_ids
  from public.leads o
  where o.id <> new.id and o.course_id = new.course_id and o.book = 'tracker' and not o.dup_hold
    and o.created_at < coalesce(new.created_at, now())
    and o.phone is distinct from new.phone
    and (o.student_id is null or new.student_id is null or o.student_id = new.student_id)
    and (o.grade is null or new.grade is null or o.grade = new.grade)
    and (public.lead_name_key_(o.school_name) is null or public.lead_name_key_(new.school_name) is null
         or public.lead_name_key_(o.school_name) = public.lead_name_key_(new.school_name))
    and (public.lead_name_key_(o.student_name) = v_name
         -- one of them typed only a first name ("Ravi" vs "Ravi K")
         or (position(' ' in v_name) = 0 and split_part(public.lead_name_key_(o.student_name), ' ', 1) = v_name)
         or (position(' ' in coalesce(public.lead_name_key_(o.student_name), 'x y')) = 0 and split_part(v_name, ' ', 1) = public.lead_name_key_(o.student_name)));
  if v_ids is not null then
    new.dup_hold := true;
    new.dup_candidates := v_ids;
  end if;
  return new;
end;
$$;
revoke execute on function public.leads_flag_name_duplicate_() from public, anon, authenticated;
create trigger leads_flag_name_duplicate
  before insert or update of student_name on public.leads
  for each row execute function public.leads_flag_name_duplicate_();

-- Studio: held leads with the leads they may be.
create or replace function public.admin_name_duplicates(p_course text default 'ai-for-students') returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'lead', to_jsonb(h) - 'details' - 'sheet',
      'candidates', coalesce((select jsonb_agg(to_jsonb(c) - 'details' - 'sheet' order by c.created_at)
                              from public.leads c where c.id = any (h.dup_candidates)), '[]'))
      order by h.created_at desc)
    from public.leads h where h.course_id = p_course and h.dup_hold), '[]');
end;
$$;
revoke execute on function public.admin_name_duplicates(text) from public, anon;
grant execute on function public.admin_name_duplicates(text) to authenticated;

-- "Same child": merge the held lead into the chosen one. "Different children": p_keep null → release it.
create or replace function public.admin_resolve_name_duplicate(p_lead uuid, p_keep uuid default null) returns text
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  if not exists (select 1 from public.leads where id = p_lead and dup_hold) then raise exception 'This lead is not waiting for a decision'; end if;
  if p_keep is null then
    update public.leads set dup_hold = false, dup_reviewed = true, dup_candidates = null, updated_at = now() where id = p_lead;
    return 'kept separate';
  end if;
  if not exists (select 1 from public.leads where id = p_lead and p_keep = any (dup_candidates)) then raise exception 'Pick one of the suggested leads'; end if;
  perform public.admin_merge_leads(p_keep, p_lead);
  return 'merged';
end;
$$;
revoke execute on function public.admin_resolve_name_duplicate(uuid, uuid) from public, anon;
grant execute on function public.admin_resolve_name_duplicate(uuid, uuid) to authenticated;

-- Leads Tracker: held leads are not sent (so no new row) until Studio decides.
create or replace function public.tracker_snapshot(p_since timestamptz default null, p_course text default 'ai-for-students') returns jsonb
language sql stable security definer set search_path = '' as $$
  with st as (
    select p.id, public.normalize_phone(p.guardian_phone) gp, public.normalize_phone(p.student_phone) sp, public.normalize_phone(u.phone) up,
           lower(u.email) email, greatest(p.created_at, a.granted_at) as acct_changed
    from public.profiles p join auth.users u on u.id = p.id
    left join public.course_access a on a.student_id = p.id and a.course_id = p_course
    where p.role = 'student'
  ),
  tl as (select * from public.leads where course_id = p_course and book = 'tracker' and not dup_hold),
  acct as (select tl.id lead_id, st.* from tl join st on st.id = tl.student_id or tl.phone in (st.gp, st.sp, st.up)),
  free_lessons as (select l.id from public.lessons l join public.chapters c on c.id = l.chapter_id where c.course_id = p_course and c.is_free),
  sys as (
    select tl.id,
      exists (select 1 from acct where acct.lead_id = tl.id) as signed_up,
      exists (select 1 from acct join public.lesson_progress lp on lp.student_id = acct.id
              where acct.lead_id = tl.id and lp.lesson_id in (select id from free_lessons) and lp.completed_at is not null) as module0,
      exists (select 1 from acct join public.course_access a on a.student_id = acct.id and a.course_id = p_course where acct.lead_id = tl.id)
        or exists (select 1 from public.purchases x where x.phone = tl.phone and x.status in ('claimed', 'pending') and x.course_id = p_course) as paid,
      (select acct.email from acct where acct.lead_id = tl.id and acct.id = tl.student_id) as lms_email,
      greatest(tl.updated_at,
        (select max(acct.acct_changed) from acct where acct.lead_id = tl.id),
        (select max(lp.updated_at) from acct join public.lesson_progress lp on lp.student_id = acct.id where acct.lead_id = tl.id),
        (select max(x.created_at) from public.purchases x where x.phone = tl.phone and x.course_id = p_course)) as changed_at
    from tl
  )
  select jsonb_build_object(
    'full', p_since is null,
    'leads', coalesce((select jsonb_agg(jsonb_build_object(
        'id', tl.id, 'school', tl.school_name, 'student', tl.student_name, 'grade', tl.grade, 'section', tl.section,
        'phone', right(tl.phone, 10), 'parent', tl.parent_name, 'status', tl.status, 'note', tl.next_step,
        'next_date', tl.next_date, 'do_not_contact', tl.do_not_contact, 'source', tl.source,
        'signed_up', s.signed_up, 'module0', s.module0, 'paid', s.paid, 'lms_email', s.lms_email,
        'updated_at', tl.updated_at, 'updated_source', tl.updated_source) order by tl.created_at)
      from tl join sys s on s.id = tl.id where p_since is null or s.changed_at > p_since), '[]'),
    'ids', case when p_since is null then coalesce((select jsonb_agg(id) from tl), '[]') end,
    'schools', case when p_since is null then coalesce((select jsonb_agg(o.name order by o.name) from public.outreach_schools o
        where coalesce(o.status, '') !~* '^(dropped|referral)$'), '[]') end,
    'at', now());
$$;
revoke execute on function public.tracker_snapshot(timestamptz, text) from public, anon, authenticated;
grant execute on function public.tracker_snapshot(timestamptz, text) to service_role;
