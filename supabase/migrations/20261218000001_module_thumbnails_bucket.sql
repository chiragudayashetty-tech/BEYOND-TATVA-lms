-- Module thumbnails uploaded straight from Studio (Chirag 2026-12-11). Public bucket: thumbnails are shown on
-- the public course page. Only Studio admins can add, replace or remove files.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('thumbnails', 'thumbnails', true, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

create policy "admins write thumbnails" on storage.objects for insert to authenticated
  with check (bucket_id = 'thumbnails' and (select public.is_admin()));
create policy "admins update thumbnails" on storage.objects for update to authenticated
  using (bucket_id = 'thumbnails' and (select public.is_admin()));
create policy "admins delete thumbnails" on storage.objects for delete to authenticated
  using (bucket_id = 'thumbnails' and (select public.is_admin()));
