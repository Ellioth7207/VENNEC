-- VENNEC: API functions (callable as /rest/v1/rpc/<name>).
-- Admin functions are SECURITY INVOKER, so RLS applies on top of the explicit check.

create function public.publish_application(p_application_id uuid)
returns public.applications
language plpgsql security invoker set search_path = ''
as $$
declare v public.applications;
begin
  if not coalesce((select private.is_admin()), false) then
    raise exception 'administrator permission required' using errcode = '42501';
  end if;
  -- The applications_publishable constraint validates required fields.
  update public.applications set status = 'published' where id = p_application_id returning * into v;
  if not found then
    raise exception 'application not found' using errcode = 'P0002';
  end if;
  return v;
end;
$$;

create function public.archive_application(p_application_id uuid)
returns public.applications
language plpgsql security invoker set search_path = ''
as $$
declare v public.applications;
begin
  if not coalesce((select private.is_admin()), false) then
    raise exception 'administrator permission required' using errcode = '42501';
  end if;
  update public.applications set status = 'archived' where id = p_application_id returning * into v;
  if not found then
    raise exception 'application not found' using errcode = 'P0002';
  end if;
  return v;
end;
$$;

-- p_changes holds only the fields to change; an explicit null clears an optional field.
create function public.update_release(p_release_id uuid, p_changes jsonb)
returns public.releases
language plpgsql security invoker set search_path = ''
as $$
declare
  v       public.releases;
  v_bad   text;
  c_keys  constant text[] := array['version', 'version_code', 'release_notes', 'mod_information',
            'features', 'compatibility', 'file_size', 'download_url', 'release_date', 'status'];
begin
  if not coalesce((select private.is_admin()), false) then
    raise exception 'administrator permission required' using errcode = '42501';
  end if;
  if p_changes is null or jsonb_typeof(p_changes) <> 'object' or p_changes = '{}'::jsonb then
    raise exception 'p_changes must be a non-empty JSON object' using errcode = '22023';
  end if;
  select string_agg(k, ', ') into v_bad from jsonb_object_keys(p_changes) k where k <> all (c_keys);
  if v_bad is not null then
    raise exception 'fields cannot be changed: %', v_bad using errcode = '22023';
  end if;

  select * into v from public.releases where id = p_release_id for update;
  if not found then
    raise exception 'release not found' using errcode = 'P0002';
  end if;
  v := jsonb_populate_record(v, p_changes);

  update public.releases set
    version = v.version, version_code = v.version_code, release_notes = v.release_notes,
    mod_information = v.mod_information, features = v.features, compatibility = v.compatibility,
    file_size = v.file_size, download_url = v.download_url, release_date = v.release_date,
    status = v.status
  where id = p_release_id returning * into v;
  return v;
end;
$$;

-- Anonymous visitors cannot insert into download_events directly. The definer half
-- lives in the private schema and only accepts publicly visible releases.
create function private.record_download(p_release_id uuid) returns boolean
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.download_events (release_id)
  select r.id from public.releases r join public.applications a on a.id = r.application_id
  where r.id = p_release_id and r.status = 'published' and a.status = 'published';
  return found;
end;
$$;

create function public.record_download(p_release_id uuid) returns boolean
language sql security invoker set search_path = ''
as $$ select private.record_download(p_release_id); $$;

revoke all on function public.publish_application(uuid), public.archive_application(uuid),
  public.update_release(uuid, jsonb), public.record_download(uuid), private.record_download(uuid)
  from public, anon, authenticated;
grant execute on function public.publish_application(uuid), public.archive_application(uuid),
  public.update_release(uuid, jsonb) to authenticated;
grant execute on function public.record_download(uuid), private.record_download(uuid) to anon, authenticated;
