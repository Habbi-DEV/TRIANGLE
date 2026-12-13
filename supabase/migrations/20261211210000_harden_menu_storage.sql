-- Keep the public menu-images bucket readable, but enforce the same
-- upload limits as the trusted /api/upload route and prevent direct browser
-- writes to storage.objects. The server API uses service_role (BYPASSRLS).
begin;

update storage.buckets
set file_size_limit = 3145728,
    allowed_mime_types = array['image/webp', 'image/gif']::text[]
where id = 'menu-images';

do $$
begin
  if not exists (select 1 from storage.buckets where id='menu-images') then
    raise exception 'Storage bucket menu-images does not exist';
  end if;
end $$;

drop policy if exists menu_images_admin_insert on storage.objects;
drop policy if exists menu_images_admin_update on storage.objects;
drop policy if exists menu_images_admin_delete on storage.objects;

do $$
begin
  if exists (
    select 1 from pg_policies
    where schemaname='storage' and tablename='objects'
      and policyname in ('menu_images_admin_insert','menu_images_admin_update','menu_images_admin_delete')
  ) then
    raise exception 'direct browser write policies remain on storage.objects';
  end if;
  if not exists (
    select 1 from pg_policies
    where schemaname='storage' and tablename='objects'
      and policyname='menu_images_public_read' and cmd='SELECT'
  ) then
    raise exception 'public menu image read policy must remain';
  end if;
  if not exists (
    select 1 from storage.buckets
    where id='menu-images' and public=true and file_size_limit=3145728
      and allowed_mime_types=array['image/webp','image/gif']::text[]
  ) then
    raise exception 'menu-images bucket upload constraints were not applied';
  end if;
end $$;

commit;
