-- Rules can save "module:thumbnail" as their header (the rule editor's "Use the module's picture" box);
-- the old https-only check refused every such save.
alter table public.automation_rules drop constraint automation_rules_media_url_check;
alter table public.automation_rules add constraint automation_rules_media_url_check
  check (media_url ~ '^https://' or media_url = 'module:thumbnail');
