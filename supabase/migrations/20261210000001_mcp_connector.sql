-- Claude connector (/api/mcp). The route signs in with LMS_MCP_TOKEN and talks to the database as service_role,
-- so auth.uid() is null and the admin_* functions refuse it. These mcp_* functions are the only writes it can
-- make, each one service_role only, and every tool call (read or write) is logged in mcp_audit.

create table public.mcp_audit (
  id bigint generated always as identity primary key,
  tool text not null check (char_length(tool) between 1 and 60),
  args jsonb not null default '{}' check (jsonb_typeof(args) = 'object' and pg_column_size(args) <= 8000),
  ok boolean not null,
  result text check (char_length(result) <= 500),
  created_at timestamptz not null default now()
);
create index mcp_audit_created_idx on public.mcp_audit (created_at);
alter table public.mcp_audit enable row level security;
create policy "admins read mcp audit" on public.mcp_audit for select to authenticated using ((select public.is_admin()));
revoke all on public.mcp_audit from anon, authenticated;
grant select on public.mcp_audit to authenticated;

-- Manual enrollment (UPI, cash, school): same as Studio → Enrollments → Add. Unlocks at once if one account matches.
create function public.mcp_record_purchase(p_email text, p_phone text, p_student_name text default null,
  p_parent_name text default null, p_amount_paise int default null, p_reference text default null) returns text
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(trim(p_email), '') = '' and coalesce(trim(p_phone), '') = '' then raise exception 'Give the student''s email or the parent''s phone'; end if;
  if p_amount_paise is not null and p_amount_paise not between 100 and 10000000 then raise exception 'Amount must be between ₹1 and ₹1,00,000'; end if;
  return public._record_purchase(coalesce(nullif(trim(p_reference), ''), 'manual-' || substr(md5(gen_random_uuid()::text), 1, 10)),
    lower(nullif(trim(p_email), '')), nullif(trim(p_phone), ''), p_student_name, p_parent_name, p_amount_paise, 'ai-for-students', 'manual', null);
end;
$$;

-- A pending (paid, not yet matched) enrollment → one student account. Same checks as admin_assign_purchase.
create function public.mcp_assign_purchase(p_purchase uuid, p_student uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.profiles where id = p_student and role = 'student') then raise exception 'Pick a student account'; end if;
  if not exists (select 1 from public.purchases where id = p_purchase and status = 'pending') then raise exception 'Only pending enrollments can be assigned'; end if;
  perform public._grant_purchase(p_purchase, p_student, 'admin');
end;
$$;

-- CRM note + lead fields, as Studio → Today → Log does (admin_log_lead_contact without the admin check).
create function public.mcp_log_lead_contact(p_lead uuid, p_channel text, p_note text default null,
  p_status text default null, p_next_step text default null, p_next_date date default null, p_do_not_contact boolean default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v jsonb; v_note uuid;
begin
  if p_channel is null or p_channel not in ('call', 'whatsapp', 'visit', 'other') then raise exception 'Channel must be call, whatsapp, visit or other'; end if;
  if char_length(coalesce(p_note, '')) > 990 then raise exception 'Note is too long (max 990)'; end if;
  update public.leads l set
    status = coalesce(nullif(left(trim(p_status), 300), ''), l.status),
    next_step = coalesce(nullif(left(trim(p_next_step), 300), ''), l.next_step),
    next_date = coalesce(p_next_date, l.next_date),
    do_not_contact = coalesce(p_do_not_contact, l.do_not_contact),
    updated_source = 'studio'
  where l.id = p_lead
  returning jsonb_build_object('id', l.id, 'status', l.status, 'next_step', l.next_step, 'next_date', l.next_date, 'do_not_contact', l.do_not_contact) into v;
  if v is null then raise exception 'Lead not found'; end if;
  insert into public.crm_notes (lead_id, channel, body, follow_up_at, created_by)
  values (p_lead, p_channel,
          '[Claude] ' || coalesce(nullif(trim(p_note), ''), initcap(p_channel) || coalesce(' · ' || nullif(trim(p_status), ''), '')),
          case when p_next_date is not null then (p_next_date + time '10:00') at time zone 'Asia/Kolkata' end, null)
  returning id into v_note;
  return v || jsonb_build_object('note_id', v_note);
end;
$$;

revoke execute on function public.mcp_record_purchase(text, text, text, text, int, text), public.mcp_assign_purchase(uuid, uuid),
  public.mcp_log_lead_contact(uuid, text, text, text, text, date, boolean) from public, anon, authenticated;
grant execute on function public.mcp_record_purchase(text, text, text, text, int, text), public.mcp_assign_purchase(uuid, uuid),
  public.mcp_log_lead_contact(uuid, text, text, text, text, date, boolean) to service_role;
