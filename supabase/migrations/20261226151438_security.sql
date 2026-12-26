-- VENNEC: authorization helper, triggers, grants, Row Level Security.

-- The only source of admin rights is profiles.role, which API roles cannot write.
create function private.is_admin() returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.profiles where id = (select auth.uid()) and role = 'admin');
$$;
revoke all on function private.is_admin() from public, anon;
grant execute on function private.is_admin() to authenticated;

-- Every new auth user becomes an ordinary user. Role is never read from user metadata.
create function private.handle_auth_user() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_name   text := left(coalesce(new.raw_user_meta_data ->> 'full_name', new.raw_user_meta_data ->> 'name'), 100);
  v_avatar text := coalesce(new.raw_user_meta_data ->> 'avatar_url', new.raw_user_meta_data ->> 'picture');
begin
  if tg_op = 'INSERT' then
    insert into public.profiles (id, email, display_name, avatar_url)
    values (new.id, new.email, v_name,
            case when v_avatar ~ '^https://' and char_length(v_avatar) <= 2048 then v_avatar end);
  else
    update public.profiles set email = new.email where id = new.id;
  end if;
  return new;
end;
$$;
revoke all on function private.handle_auth_user() from public, anon, authenticated;
create trigger vennec_on_auth_user_created after insert on auth.users
  for each row execute function private.handle_auth_user();
create trigger vennec_on_auth_user_email_changed after update of email on auth.users
  for each row execute function private.handle_auth_user();

-- Profiles for any accounts that already exist.
insert into public.profiles (id, email) select id, email from auth.users on conflict (id) do nothing;

create function private.set_updated_at() returns trigger
language plpgsql set search_path = ''
as $$ begin new.updated_at := now(); return new; end; $$;
revoke all on function private.set_updated_at() from public, anon, authenticated;
create trigger applications_set_updated_at before update on public.applications
  for each row execute function private.set_updated_at();

-- Audit trail, written by the database so a client cannot skip or forge it.
create function private.log_admin_activity() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if (select private.is_admin()) then
    insert into public.admin_activity (admin_id, action, target_type, target_id)
    values ((select auth.uid()), lower(tg_op), tg_table_name,
            case when tg_op = 'DELETE' then old.id else new.id end);
  end if;
  return null;
end;
$$;
revoke all on function private.log_admin_activity() from public, anon, authenticated;
create trigger categories_audit after insert or update or delete on public.categories
  for each row execute function private.log_admin_activity();
create trigger applications_audit after insert or update or delete on public.applications
  for each row execute function private.log_admin_activity();
create trigger releases_audit after insert or update or delete on public.releases
  for each row execute function private.log_admin_activity();
create trigger app_images_audit after insert or update or delete on public.app_images
  for each row execute function private.log_admin_activity();

-- Table privileges: start from nothing, then grant what each API role needs.
revoke all on public.profiles, public.categories, public.applications, public.releases,
  public.app_images, public.download_events, public.admin_activity from anon, authenticated;
grant select on public.categories, public.applications, public.releases, public.app_images to anon, authenticated;
grant insert, update, delete on public.categories, public.applications, public.releases, public.app_images to authenticated;
grant select on public.profiles, public.download_events, public.admin_activity to authenticated;
grant update (display_name, avatar_url) on public.profiles to authenticated;
grant all on public.profiles, public.categories, public.applications, public.releases,
  public.app_images, public.download_events, public.admin_activity to service_role;

alter table public.profiles        enable row level security;
alter table public.categories      enable row level security;
alter table public.applications    enable row level security;
alter table public.releases        enable row level security;
alter table public.app_images      enable row level security;
alter table public.download_events enable row level security;
alter table public.admin_activity  enable row level security;

create policy profiles_select on public.profiles for select to authenticated
  using (id = (select auth.uid()) or (select private.is_admin()));
create policy profiles_update_own on public.profiles for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

create policy categories_select_anon on public.categories for select to anon using (true);
create policy categories_select_auth on public.categories for select to authenticated using (true);

create policy applications_select_anon on public.applications for select to anon
  using (status = 'published');
create policy applications_select_auth on public.applications for select to authenticated
  using (status = 'published' or (select private.is_admin()));

create policy releases_select_anon on public.releases for select to anon
  using (status = 'published' and exists (
    select 1 from public.applications a where a.id = application_id and a.status = 'published'));
create policy releases_select_auth on public.releases for select to authenticated
  using ((select private.is_admin()) or (status = 'published' and exists (
    select 1 from public.applications a where a.id = application_id and a.status = 'published')));

create policy app_images_select_anon on public.app_images for select to anon
  using (exists (select 1 from public.applications a where a.id = application_id and a.status = 'published'));
create policy app_images_select_auth on public.app_images for select to authenticated
  using ((select private.is_admin()) or exists (
    select 1 from public.applications a where a.id = application_id and a.status = 'published'));

-- Admin-only writes, one policy per command.
do $$
declare t text;
begin
  foreach t in array array['categories', 'applications', 'releases', 'app_images'] loop
    execute format('create policy %I on public.%I for insert to authenticated with check ((select private.is_admin()))', t || '_admin_insert', t);
    execute format('create policy %I on public.%I for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()))', t || '_admin_update', t);
    execute format('create policy %I on public.%I for delete to authenticated using ((select private.is_admin()))', t || '_admin_delete', t);
  end loop;
end $$;

create policy download_events_admin_select on public.download_events for select to authenticated
  using ((select private.is_admin()));
create policy admin_activity_admin_select on public.admin_activity for select to authenticated
  using ((select private.is_admin()));

-- Pre-existing event-trigger helper flagged by the security advisor.
do $$
begin
  if to_regprocedure('public.rls_auto_enable()') is not null then
    revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
  end if;
end $$;
