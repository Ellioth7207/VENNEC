-- VENNEC security patch: private image buckets, download rate limits, stricter input checks.

-- 1. Images are referenced by object path inside the app's own folder: "<application id>/<file>".
alter table public.applications add column logo_path text;
alter table public.app_images add column image_path text;
alter table public.app_images alter column image_url drop not null;

alter table public.applications add constraint applications_logo_path_own_folder check (
  logo_path ~ ('^' || id::text || '/[A-Za-z0-9_-][A-Za-z0-9._-]{0,150}\.(png|jpg|jpeg|webp)$'));
alter table public.app_images add constraint app_images_path_own_folder check (
  image_path ~ ('^' || application_id::text || '/[A-Za-z0-9_-][A-Za-z0-9._-]{0,150}\.(png|jpg|jpeg|webp)$'));
alter table public.app_images add constraint app_images_has_image check (image_url is not null or image_path is not null);
alter table public.applications drop constraint applications_publishable;
alter table public.applications add constraint applications_publishable check (
  status <> 'published' or (
    category_id is not null and (logo_url is not null or logo_path is not null)
    and coalesce(btrim(short_description), '') <> ''
    and coalesce(btrim(description), '') <> ''));
create index applications_logo_path_idx on public.applications (logo_path);
create index app_images_image_path_idx on public.app_images (image_path);

-- 2. Buckets become private. An object is readable by the public only while a published app references it.
update storage.buckets set public = false where id in ('application-logos', 'application-screenshots');

create function private.is_published_image(p_bucket text, p_name text) returns boolean
language sql stable security invoker set search_path = ''
as $$
  select case p_bucket
    when 'application-logos' then exists (
      select 1 from public.applications a where a.status = 'published' and a.logo_path = p_name)
    when 'application-screenshots' then exists (
      select 1 from public.app_images i join public.applications a on a.id = i.application_id
      where a.status = 'published' and i.image_path = p_name)
    else false end;
$$;
revoke all on function private.is_published_image(text, text) from public;
grant execute on function private.is_published_image(text, text) to anon, authenticated;

drop policy vennec_images_admin_select on storage.objects;
create policy vennec_images_read_anon on storage.objects for select to anon
  using (private.is_published_image(bucket_id, name));
create policy vennec_images_read_auth on storage.objects for select to authenticated
  using (private.is_published_image(bucket_id, name)
    or (bucket_id in ('application-logos', 'application-screenshots') and (select private.is_admin())));

-- Uploads and renames must use the "<uuid>/<file>" layout.
drop policy vennec_images_admin_insert on storage.objects;
drop policy vennec_images_admin_update on storage.objects;
create policy vennec_images_admin_insert on storage.objects for insert to authenticated
  with check (bucket_id in ('application-logos', 'application-screenshots') and (select private.is_admin())
    and name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]{0,150}\.(png|jpg|jpeg|webp)$');
create policy vennec_images_admin_update on storage.objects for update to authenticated
  using (bucket_id in ('application-logos', 'application-screenshots') and (select private.is_admin()))
  with check (bucket_id in ('application-logos', 'application-screenshots') and (select private.is_admin())
    and name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]{0,150}\.(png|jpg|jpeg|webp)$');

-- 3. Stricter input validation: well-formed https URLs and bounded feature lists.
alter table public.profiles add constraint profiles_avatar_url_format check (avatar_url ~ '^https://[^[:space:]"<>/?#]+([/?#][^[:space:]"<>]*)?$');
alter table public.applications add constraint applications_logo_url_format check (logo_url ~ '^https://[^[:space:]"<>/?#]+([/?#][^[:space:]"<>]*)?$');
alter table public.app_images add constraint app_images_image_url_format check (image_url ~ '^https://[^[:space:]"<>/?#]+([/?#][^[:space:]"<>]*)?$');
alter table public.releases add constraint releases_download_url_format check (download_url ~ '^https://[^[:space:]"<>/?#]+([/?#][^[:space:]"<>]*)?$');
alter table public.releases add constraint releases_features_bounded check (
  array_position(features, null) is null and coalesce(array_ndims(features), 1) = 1
  and char_length(array_to_string(features, '')) <= 5000);

-- A malformed avatar from the identity provider must not block sign-up.
create or replace function private.handle_auth_user() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_name   text := left(coalesce(new.raw_user_meta_data ->> 'full_name', new.raw_user_meta_data ->> 'name'), 100);
  v_avatar text := coalesce(new.raw_user_meta_data ->> 'avatar_url', new.raw_user_meta_data ->> 'picture');
begin
  if tg_op = 'INSERT' then
    insert into public.profiles (id, email, display_name, avatar_url)
    values (new.id, new.email, v_name,
            case when v_avatar ~ '^https://[^[:space:]"<>/?#]+([/?#][^[:space:]"<>]*)?$'
                  and char_length(v_avatar) <= 2048 then v_avatar end);
  else
    update public.profiles set email = new.email where id = new.id;
  end if;
  return new;
end;
$$;

-- 4. Download rate limiting. Nothing here is reachable through the Data API.
create table private.download_config (
  id   boolean primary key default true check (id),
  salt text not null default gen_random_uuid()::text || gen_random_uuid()::text
);
insert into private.download_config default values;
create table private.download_rate (
  key          text not null,
  window_start timestamptz not null,
  hits         integer not null default 1,
  primary key (key, window_start)
);
create index download_rate_window_idx on private.download_rate (window_start);
alter table private.download_config enable row level security;
alter table private.download_rate enable row level security;
revoke all on private.download_config, private.download_rate from public, anon, authenticated;

-- Atomically takes one slot in a fixed window; false when the window is full.
create function private.take_slot(p_key text, p_unit text, p_limit integer) returns boolean
language plpgsql security invoker set search_path = ''
as $$
begin
  insert into private.download_rate as d (key, window_start)
  values (p_key, date_trunc(p_unit, now()))
  on conflict (key, window_start) do update set hits = d.hits + 1 where d.hits < p_limit;
  return found;
end;
$$;
revoke all on function private.take_slot(text, text, integer) from public, anon, authenticated;

create or replace function private.record_download(p_release_id uuid) returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_headers json;
  v_ip      inet;
  v_client  text;
begin
  if p_release_id is null or not exists (
    select 1 from public.releases r join public.applications a on a.id = r.application_id
    where r.id = p_release_id and r.status = 'published' and a.status = 'published'
  ) then
    return false;
  end if;

  -- Client address as reported by the gateway. A missing or unreadable value skips
  -- the per-client limits; the per-release limit below still applies.
  begin
    v_headers := nullif(current_setting('request.headers', true), '')::json;
    v_ip := btrim(coalesce(v_headers ->> 'cf-connecting-ip',
                           split_part(v_headers ->> 'x-forwarded-for', ',', 1)))::inet;
  exception when others then
    v_ip := null;
  end;

  delete from private.download_rate where window_start < now() - interval '2 hours';

  if v_ip is not null then
    if family(v_ip) = 6 then v_ip := network(set_masklen(v_ip, 64))::inet; end if;
    -- Only a salted hash of the address is kept, and only for about two hours.
    select encode(sha256(convert_to(c.salt || host(v_ip), 'UTF8')), 'hex') into v_client
    from private.download_config c;
    if not private.take_slot('c:' || v_client || ':' || p_release_id, 'hour', 1) then return false; end if;
    if not private.take_slot('c:' || v_client, 'hour', 30) then return false; end if;
  end if;

  if not private.take_slot('r:' || p_release_id, 'minute', 60) then return false; end if;

  insert into public.download_events (release_id) values (p_release_id);
  return true;
end;
$$;
