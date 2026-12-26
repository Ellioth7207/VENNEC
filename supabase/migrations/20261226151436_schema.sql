-- VENNEC: tables, constraints, indexes.
create schema if not exists private;  -- helpers live here; not exposed by the Data API
revoke all on schema private from public;
grant usage on schema private to anon, authenticated;

create table public.profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  email        text,
  display_name text check (char_length(display_name) <= 100),
  avatar_url   text check (char_length(avatar_url) <= 2048 and avatar_url ~ '^https://'),
  role         text not null default 'user' check (role in ('user', 'admin')),
  created_at   timestamptz not null default now()
);

create table public.categories (
  id          uuid primary key default gen_random_uuid(),
  name        text not null unique check (char_length(btrim(name)) between 1 and 60),
  slug        text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and char_length(slug) <= 80),
  description text check (char_length(description) <= 500),
  created_at  timestamptz not null default now()
);

create table public.applications (
  id                uuid primary key default gen_random_uuid(),
  name              text not null check (char_length(btrim(name)) between 1 and 120),
  slug              text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and char_length(slug) <= 140),
  short_description text check (char_length(short_description) <= 200),
  description       text check (char_length(description) <= 20000),
  logo_url          text check (char_length(logo_url) <= 2048 and logo_url ~ '^https://'),
  category_id       uuid references public.categories (id) on delete restrict,
  developer_name    text not null check (char_length(btrim(developer_name)) between 1 and 120),
  status            text not null default 'draft' check (status in ('draft', 'published', 'archived')),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  constraint applications_publishable check (
    status <> 'published' or (
      category_id is not null and logo_url is not null
      and coalesce(btrim(short_description), '') <> ''
      and coalesce(btrim(description), '') <> ''
    )
  )
);
create index applications_category_id_idx on public.applications (category_id);
create index applications_status_created_idx on public.applications (status, created_at desc);

create table public.releases (
  id              uuid primary key default gen_random_uuid(),
  application_id  uuid not null references public.applications (id) on delete cascade,
  version         text not null check (char_length(btrim(version)) between 1 and 50),
  version_code    bigint not null check (version_code > 0),
  release_notes   text check (char_length(release_notes) <= 20000),
  mod_information text check (char_length(mod_information) <= 5000),
  features        text[] not null default '{}' check (cardinality(features) <= 50),
  compatibility   text check (char_length(compatibility) <= 500),
  file_size       bigint check (file_size > 0),  -- bytes
  download_url    text check (char_length(download_url) <= 2048 and download_url ~ '^https://'),
  release_date    date,
  status          text not null default 'draft' check (status in ('draft', 'published', 'archived')),
  created_at      timestamptz not null default now(),
  constraint releases_version_code_unique unique (application_id, version_code),
  constraint releases_publishable check (
    status <> 'published' or (download_url is not null and release_date is not null)
  )
);
create index releases_app_date_idx on public.releases (application_id, release_date desc);

create table public.app_images (
  id             uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.applications (id) on delete cascade,
  image_url      text not null check (char_length(image_url) <= 2048 and image_url ~ '^https://'),
  display_order  integer not null default 0 check (display_order >= 0),
  created_at     timestamptz not null default now()
);
create index app_images_app_order_idx on public.app_images (application_id, display_order);

create table public.download_events (
  id         uuid primary key default gen_random_uuid(),
  release_id uuid not null references public.releases (id) on delete cascade,
  created_at timestamptz not null default now()
);
create index download_events_release_created_idx on public.download_events (release_id, created_at);

create table public.admin_activity (
  id          uuid primary key default gen_random_uuid(),
  admin_id    uuid references public.profiles (id) on delete set null,
  action      text not null check (action in ('insert', 'update', 'delete')),
  target_type text not null,
  target_id   uuid not null,
  created_at  timestamptz not null default now()
);
create index admin_activity_admin_idx on public.admin_activity (admin_id, created_at desc);
create index admin_activity_target_idx on public.admin_activity (target_type, target_id);
