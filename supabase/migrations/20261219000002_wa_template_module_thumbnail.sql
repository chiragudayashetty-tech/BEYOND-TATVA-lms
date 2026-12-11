-- Template header = the module's thumbnail (Chirag, 2026-12-11).
-- One template serves Modules 2-5: its header image is "module:thumbnail", so each message carries the picture
-- of the module it is about (the event's module, or the module unlocked this week for the student's batch).
-- Rules could already do this; now the template can, and every send path resolves it.

alter table public.wa_templates drop constraint wa_templates_media_url_check;
alter table public.wa_templates add constraint wa_templates_media_url_check
  check ((media_url ~ '^https://' or media_url = 'module:thumbnail') and char_length(media_url) <= 500);

-- Rule's file, else template's; "module:thumbnail" on either = the module's picture.
create or replace function public.wa_rule_media(r public.automation_rules, t public.wa_templates, p_module smallint)
returns text language sql stable security definer set search_path = '' as $$
  select case when coalesce(r.media_url, t.media_url) = 'module:thumbnail'
    then (select nullif(c.thumbnail_url, '') from public.chapters c where c.id = public.wa_chapter_of(p_module))
    else coalesce(r.media_url, t.media_url) end
$$;
revoke execute on function public.wa_rule_media(public.automation_rules, public.wa_templates, smallint) from public, anon, authenticated;

-- Safety net for every other path (broadcasts, older rules, tests): a queued "module:thumbnail" becomes the
-- picture of the row's module, else the student's current module; with neither, the row is skipped.
create or replace function public.wa_queue_module_thumbnail() returns trigger
language plpgsql security definer set search_path = '' as $$
declare ch uuid;
begin
  if new.media_url is distinct from 'module:thumbnail' then return new; end if;
  ch := case when new.module is not null then public.wa_chapter_of(new.module)
             when new.student_id is not null then public.wa_current_module(new.student_id) end;
  new.media_url := (select nullif(c.thumbnail_url, '') from public.chapters c where c.id = ch);
  if new.media_url is null and new.status in ('queued', 'sending') then
    new.status := 'skipped'; new.error := 'No module thumbnail for the header';
  end if;
  return new;
end $$;
revoke all on function public.wa_queue_module_thumbnail() from public, anon, authenticated;

create trigger message_queue_module_thumbnail before insert or update of media_url on public.message_queue
  for each row execute function public.wa_queue_module_thumbnail();
