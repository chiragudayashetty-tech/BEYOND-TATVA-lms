-- Same child, same phone, two leads (2026-12-07). A parent fills the workshop form, then the website chat (Loki)
-- with the same number and the child's name typed a bit differently ("Swarna.R.S" / "Swarna .R.S",
-- "Preetham devadiga" / "Preetham"). Same phone made them "siblings" in the Pipeline. Now:
--   • lead_same_child_(): names match ignoring case, spaces and dots; or same first name and each later word
--     one starts with the other ("Asha R" = "Asha Rao", "Kshama" = "Kshama S Bhat", "Ravi K" <> "Ravi M");
--   • a lead that arrives by itself (website, Loki, /pay, forms; not one typed in the sheet or Studio) is merged
--     into the older lead with the same phone and a same-child name (class not in conflict) right after it is saved;
--   • the leads already doubled up this way are merged once, below (older lead kept, details and notes combined,
--     the copy goes to the lead trash for 30 days).
--   • link_student_leads(): an account is linked only to leads with its own child's name (or no name). Before, when
--     only one child on a phone had an account, every lead on that phone was linked to it, so a sibling's lead
--     (Prathyak) was shown as the account holder (Preetham). Those wrong links are undone once, below.
-- Real siblings (different names on one phone) are untouched.

create or replace function public.lead_same_child_(a text, b text) returns boolean
language plpgsql immutable set search_path = '' as $$
declare ka text := public.lead_name_key_(a); kb text := public.lead_name_key_(b); ta text[]; tb text[]; i int;
begin
  if ka is null or kb is null then return false; end if;
  if replace(ka, ' ', '') = replace(kb, ' ', '') then return true; end if;   -- "Swarna.R.S" / "Swarna R S"
  ta := string_to_array(ka, ' '); tb := string_to_array(kb, ' ');
  -- First names must match, or one spelling starts with the other ("Nikshit" / "Nikshith", 4+ letters).
  if ta[1] <> tb[1] and not (least(length(ta[1]), length(tb[1])) >= 4 and (ta[1] like tb[1] || '%' or tb[1] like ta[1] || '%')) then
    return false;
  end if;
  -- Every later word they both have: one starts with the other ("Asha R" / "Asha Rao", "Kshama" / "Kshama S Bhat").
  for i in 2 .. least(cardinality(ta), cardinality(tb)) loop
    if not (ta[i] like tb[i] || '%' or tb[i] like ta[i] || '%') then return false; end if;
  end loop;
  return true;
end;
$$;
revoke execute on function public.lead_same_child_(text, text) from public, anon;

-- Merge without the admin check (for the trigger and the cleanup). admin_merge_leads keeps its check and calls this.
create or replace function public.merge_leads_(p_keep uuid, p_merge uuid, p_reason text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare k public.leads; m public.leads;
begin
  if p_keep = p_merge then raise exception 'Pick two different leads'; end if;
  select * into k from public.leads where id = p_keep for update;
  select * into m from public.leads where id = p_merge for update;
  if k.id is null or m.id is null then raise exception 'Lead not found'; end if;
  if k.course_id <> m.course_id then raise exception 'Leads are for different courses'; end if;
  update public.leads set
    parent_name = coalesce(nullif(trim(k.parent_name), ''), m.parent_name),
    student_name = coalesce(nullif(trim(k.student_name), ''), m.student_name),
    grade = coalesce(k.grade, m.grade),
    section = coalesce(nullif(trim(k.section), ''), m.section),
    school_name = coalesce(nullif(trim(k.school_name), ''), m.school_name),
    status = coalesce(nullif(trim(k.status), ''), m.status),
    next_step = coalesce(nullif(trim(k.next_step), ''), m.next_step),
    next_date = coalesce(k.next_date, m.next_date),
    student_id = coalesce(k.student_id, m.student_id),
    do_not_contact = k.do_not_contact or m.do_not_contact,
    details = m.details || k.details,
    sheet = m.sheet || k.sheet,
    updated_source = 'studio'
  where id = p_keep;
  update public.crm_notes set lead_id = p_keep where lead_id = p_merge;
  perform public.trash_leads_(array[p_merge], coalesce(p_reason,
    'merged into ' || coalesce(nullif(trim(k.student_name), ''), nullif(trim(k.parent_name), ''), k.phone)));
  return p_keep;
end;
$$;
revoke execute on function public.merge_leads_(uuid, uuid, text) from public, anon, authenticated;

create or replace function public.admin_merge_leads(p_keep uuid, p_merge uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  return public.merge_leads_(p_keep, p_merge);
end;
$$;

-- The older lead this one is a copy of: same course and phone, same-child name, class not in conflict.
create or replace function public.lead_same_child_match_(p_id uuid) returns uuid
language sql stable security definer set search_path = '' as $$
  select o.id from public.leads n join public.leads o
    on o.id <> n.id and o.course_id = n.course_id and o.phone = n.phone
   and (o.created_at, o.id) < (n.created_at, n.id)
   and (o.grade is null or n.grade is null or o.grade = n.grade)
   and (o.student_id is null or n.student_id is null or o.student_id = n.student_id)
   and public.lead_same_child_(o.student_name, n.student_name)
  where n.id = p_id
  order by o.created_at, o.id limit 1
$$;
revoke execute on function public.lead_same_child_match_(uuid) from public, anon, authenticated;

create or replace function public.leads_merge_same_child_() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_keep uuid;
begin
  -- Rows typed by staff (sheet, Studio, import) are left alone: they asked for that row.
  if new.source in ('sheet', 'studio', 'manual', 'import', 'admin') then return null; end if;
  if not exists (select 1 from public.leads where id = new.id) then return null; end if;
  v_keep := public.lead_same_child_match_(new.id);
  if v_keep is not null then perform public.merge_leads_(v_keep, new.id, 'same child, same phone (auto)'); end if;
  return null;
end;
$$;
revoke execute on function public.leads_merge_same_child_() from public, anon, authenticated;
create trigger leads_merge_same_child
  after insert or update of student_name on public.leads
  for each row execute function public.leads_merge_same_child_();

-- Link accounts only to their own child's leads.
create or replace function public.link_student_leads(p_student uuid) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v public.profiles;
  v_login text;
  v_phones text[];
  v_n int := 0;
  l public.leads;
  v_school uuid;
begin
  select * into v from public.profiles where id = p_student and role = 'student';
  if not found then return 0; end if;
  select public.normalize_phone(u.phone) into v_login from auth.users u where u.id = p_student;
  v_phones := array_remove(array[v.guardian_phone, v.student_phone, v_login], null);
  if cardinality(v_phones) = 0 then return 0; end if;

  for l in
    select * from public.leads x
    where x.student_id is null and x.phone = any (v_phones)
      -- The lead must be this child: no name yet, or the same name (a sibling's lead on the same
      -- phone is never linked, even when only one child has an account).
      and (nullif(trim(coalesce(x.student_name, '')), '') is null or public.lead_same_child_(x.student_name, v.full_name))
  loop
    update public.leads set student_id = p_student where id = l.id and student_id is null;
    v_n := v_n + 1;
  end loop;

  for l in select * from public.leads where student_id = p_student loop
    update public.leads set
      student_name = coalesce(nullif(trim(student_name), ''), left(v.full_name, 80)),
      parent_name  = coalesce(nullif(trim(parent_name), ''), left(v.guardian_name, 80)),
      grade        = coalesce(grade, v.grade),
      school_name  = coalesce(nullif(trim(school_name), ''), left(v.school_name, 120))
    where id = l.id
      and (nullif(trim(student_name), '') is null or nullif(trim(parent_name), '') is null
           or grade is null or nullif(trim(school_name), '') is null);
    if v_school is null and nullif(trim(l.school_name), '') is not null then
      select s.id into v_school from public.schools s where lower(trim(s.name)) = lower(trim(l.school_name)) limit 1;
    end if;
  end loop;

  if v.school_id is null and v_school is not null then
    update public.profiles set school_id = v_school where id = p_student and school_id is null;
  end if;
  return v_n;
end;
$$;
revoke execute on function public.link_student_leads(uuid) from public, anon, authenticated;

-- Undo wrong links: a lead linked to an account whose child has a different name, when another lead on the same
-- phone with the account's name is linked to it too (the sibling's lead was taken over). Hand links stay otherwise.
update public.leads x set student_id = null
from public.profiles p
where p.id = x.student_id
  and nullif(trim(coalesce(x.student_name, '')), '') is not null
  and not public.lead_same_child_(x.student_name, p.full_name)
  and exists (select 1 from public.leads y where y.id <> x.id and y.phone = x.phone and y.student_id = x.student_id
              and public.lead_same_child_(y.student_name, p.full_name));

-- One-time cleanup of the copies already there (newest first into its oldest match).
do $$
declare r record; v_keep uuid;
begin
  for r in select id from public.leads order by created_at desc, id desc loop
    continue when not exists (select 1 from public.leads where id = r.id);
    v_keep := public.lead_same_child_match_(r.id);
    if v_keep is not null then perform public.merge_leads_(v_keep, r.id, 'same child, same phone (cleanup)'); end if;
  end loop;
end $$;
