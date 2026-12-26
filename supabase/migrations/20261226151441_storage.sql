-- VENNEC: image buckets. APK files are not stored here (images only, by MIME type).
-- Public buckets: anyone with a file's URL can read it. SVG is excluded (can carry script).
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('application-logos',       'application-logos',       true, 1048576, array['image/png', 'image/jpeg', 'image/webp']),
  ('application-screenshots', 'application-screenshots', true, 5242880, array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do nothing;

create policy vennec_images_admin_select on storage.objects for select to authenticated
  using (bucket_id in ('application-logos', 'application-screenshots') and (select private.is_admin()));
create policy vennec_images_admin_insert on storage.objects for insert to authenticated
  with check (bucket_id in ('application-logos', 'application-screenshots') and (select private.is_admin()));
create policy vennec_images_admin_update on storage.objects for update to authenticated
  using (bucket_id in ('application-logos', 'application-screenshots') and (select private.is_admin()))
  with check (bucket_id in ('application-logos', 'application-screenshots') and (select private.is_admin()));
create policy vennec_images_admin_delete on storage.objects for delete to authenticated
  using (bucket_id in ('application-logos', 'application-screenshots') and (select private.is_admin()));
