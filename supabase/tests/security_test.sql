-- VENNEC security tests. Run the whole file in the Supabase SQL editor.
-- It ALWAYS ends with an error named TEST_REPORT: that error carries the results and
-- rolls back every fixture, so nothing is left behind.
begin;
do $test$
declare
  u_admin constant uuid := '00000000-0000-4000-8000-00000000000a';
  u_user  constant uuid := '00000000-0000-4000-8000-00000000000b';
  cat constant uuid := '10000000-0000-4000-8000-000000000001';
  ap constant text := '20000000-0000-4000-8000-000000000001';  -- published app
  ad constant text := '20000000-0000-4000-8000-000000000002';  -- draft app, published during the test
  ao constant text := '20000000-0000-4000-8000-000000000003';  -- another draft app
  aa constant text := '20000000-0000-4000-8000-000000000004';  -- archived app
  rp constant text := '30000000-0000-4000-8000-000000000001';  -- published release
  rd constant text := '30000000-0000-4000-8000-000000000002';  -- draft release
  rh constant text := '30000000-0000-4000-8000-000000000003';  -- published release of draft app
  rx constant text := '30000000-0000-4000-8000-000000000004';  -- archived release
  ry constant text := '30000000-0000-4000-8000-000000000005';  -- published release of archived app
  imgs text := 'select 1 from storage.objects where bucket_id like ''application-%''';
  c record; n bigint; i int; actual text; ok int := 0; failed jsonb := '[]'; s text;
begin
  insert into auth.users (id, email, raw_user_meta_data) values
    (u_admin, 'admin@test.invalid', '{}'),
    (u_user,  'user@test.invalid', '{"role":"admin","avatar_url":"https://bad url"}');
  select count(*) into n from public.profiles where id in (u_admin, u_user) and role = 'user' and avatar_url is null;
  if n = 2 then ok := ok + 1; else failed := failed || to_jsonb('signup: not an ordinary user'::text); end if;

  update public.profiles set role = 'admin' where id = u_admin;
  insert into public.categories (id, name, slug) values (cat, 'Zz Test', 'zz-test');
  insert into public.applications (id, name, slug, short_description, description, category_id, developer_name, logo_path, status)
  select v.id::uuid, v.slug, v.slug, 's', 'd', cat, 'dev', v.id || '/logo.png', v.status
  from (values (ap, 'zz-pub', 'published'), (ad, 'zz-draft', 'draft'), (ao, 'zz-other', 'draft'), (aa, 'zz-arch', 'archived')) v(id, slug, status);
  insert into public.app_images (application_id, image_path)
  select v::uuid, v || '/shot.png' from unnest(array[ap, ad, ao, aa]) v;
  insert into storage.objects (bucket_id, name)
  select b, v || f from unnest(array[ap, ad, ao, aa]) v,
    (values ('application-logos', '/logo.png'), ('application-logos', '/unused.png'),
            ('application-screenshots', '/shot.png'), ('application-screenshots', '/unused.png')) o(b, f);
  insert into public.releases (id, application_id, version, version_code, download_url, release_date, status) values
    (rp::uuid, ap::uuid, '1', 1, 'https://example.invalid/a', current_date, 'published'),
    (rd::uuid, ap::uuid, '2', 2, null, null, 'draft'),
    (rh::uuid, ad::uuid, '1', 1, 'https://example.invalid/b', current_date, 'published'),
    (rx::uuid, ap::uuid, '3', 3, 'https://example.invalid/c', current_date, 'archived'),
    (ry::uuid, aa::uuid, '1', 1, 'https://example.invalid/d', current_date, 'published');
  perform set_config('storage.allow_delete_query', 'true', true);

  for c in
    select * from (values
    -- who, label, statement, expected
    ('anon', 'sees only published app', 'select 1 from public.applications where slug like ''zz-%''', 'rows:1'),
    ('anon', 'sees only the published release', format('select 1 from public.releases where id in (%L,%L,%L,%L,%L)', rp, rd, rh, rx, ry), 'rows:1'),
    ('anon', 'sees only published screenshots rows', format('select 1 from public.app_images where application_id in (%L,%L,%L,%L)', ap, ad, ao, aa), 'rows:1'),
    ('anon', 'sees only the 2 referenced files of the published app', imgs, 'rows:2'),
    ('anon', 'cannot see draft logo', format('select 1 from storage.objects where name = %L', ad || '/logo.png'), 'rows:0'),
    ('anon', 'cannot upload', format('insert into storage.objects (bucket_id, name) values (''application-logos'', %L)', ap || '/x.png'), 'error:42501'),
    ('anon', 'cannot delete image', 'delete from storage.objects', 'rows:0'),
    ('anon', 'cannot read profiles', 'select 1 from public.profiles', 'error:42501'),
    ('anon', 'cannot read admin activity', 'select 1 from public.admin_activity', 'error:42501'),
    ('anon', 'cannot read download events', 'select 1 from public.download_events', 'error:42501'),
    ('anon', 'cannot read rate table', 'select 1 from private.download_rate', 'error:42501'),
    ('anon', 'cannot read hash salt', 'select 1 from private.download_config', 'error:42501'),
    ('anon', 'cannot call slot helper', 'select private.take_slot(''x'',''hour'',9)', 'error:42501'),
    ('anon', 'cannot insert download event', format('insert into public.download_events (release_id) values (%L)', rp), 'error:42501'),
    ('anon', 'cannot insert category', 'insert into public.categories (name, slug) values (''x'',''x'')', 'error:42501'),
    ('anon', 'cannot update application', 'update public.applications set name = ''x''', 'error:42501'),
    ('anon', 'cannot call publish', format('select public.publish_application(%L)', ao), 'error:42501'),
    ('ip1', 'first click counts', format('select 1 where public.record_download(%L)', rp), 'rows:1'),
    ('ip1', 'repeat click not counted', format('select 1 where public.record_download(%L)', rp), 'rows:0'),
    ('ip2', 'other client counts', format('select 1 where public.record_download(%L)', rp), 'rows:1'),
    ('anon', 'draft release rejected', format('select 1 where public.record_download(%L)', rd), 'rows:0'),
    ('anon', 'archived release rejected', format('select 1 where public.record_download(%L)', rx), 'rows:0'),
    ('anon', 'release of draft app rejected', format('select 1 where public.record_download(%L)', rh), 'rows:0'),
    ('anon', 'release of archived app rejected', format('select 1 where public.record_download(%L)', ry), 'rows:0'),
    ('anon', 'unknown id rejected', 'select 1 where public.record_download(gen_random_uuid())', 'rows:0'),
    ('anon', 'null id rejected', 'select 1 where public.record_download(null)', 'rows:0'),
    ('user', 'sees only published app', 'select 1 from public.applications where slug like ''zz-%''', 'rows:1'),
    ('user', 'sees only published files', imgs, 'rows:2'),
    ('user', 'sees only own profile', 'select 1 from public.profiles', 'rows:1'),
    ('user', 'can edit own name', format('update public.profiles set display_name = ''me'' where id = %L', u_user), 'rows:1'),
    ('user', 'bad avatar url rejected', format('update public.profiles set avatar_url = ''https://a b'' where id = %L', u_user), 'error:23514'),
    ('user', 'cannot make self admin', format('update public.profiles set role = ''admin'' where id = %L', u_user), 'error:42501'),
    ('user', 'cannot insert profile', 'insert into public.profiles (id, role) values (gen_random_uuid(), ''admin'')', 'error:42501'),
    ('user', 'cannot delete profile', 'delete from public.profiles', 'error:42501'),
    ('user', 'cannot edit another profile', format('update public.profiles set display_name = ''x'' where id = %L', u_admin), 'rows:0'),
    ('user', 'cannot insert application', 'insert into public.applications (name, slug, developer_name) values (''x'',''zz-x'',''x'')', 'error:42501'),
    ('user', 'cannot update application', 'update public.applications set name = ''x''', 'rows:0'),
    ('user', 'cannot delete release', 'delete from public.releases', 'rows:0'),
    ('user', 'cannot publish', format('select public.publish_application(%L)', ao), 'error:42501'),
    ('user', 'cannot archive', format('select public.archive_application(%L)', ap), 'error:42501'),
    ('user', 'cannot update release', format('select public.update_release(%L, ''{"version":"9"}'')', rp), 'error:42501'),
    ('user', 'sees no admin activity', 'select 1 from public.admin_activity', 'rows:0'),
    ('user', 'sees no download events', 'select 1 from public.download_events', 'rows:0'),
    ('user', 'cannot upload', format('insert into storage.objects (bucket_id, name) values (''application-logos'', %L)', ap || '/u.png'), 'error:42501'),
    ('user', 'cannot overwrite image', 'update storage.objects set name = name', 'rows:0'),
    ('user', 'cannot delete image', 'delete from storage.objects', 'rows:0'),
    ('admin', 'sees drafts', 'select 1 from public.applications where slug like ''zz-%''', 'rows:4'),
    ('admin', 'sees all 16 files', imgs, 'rows:16'),
    ('admin', 'cannot point logo at another app folder', format('update public.applications set logo_path = %L where id = %L', ad || '/unused.png', ap), 'error:23514'),
    ('admin', 'cannot point image at another app folder', format('insert into public.app_images (application_id, image_path) values (%L, %L)', ap, ad || '/unused.png'), 'error:23514'),
    ('admin', 'publishes draft', format('select public.publish_application(%L)', ad), 'rows:1'),
    ('anon', 'now sees only referenced files of 2 published apps', imgs, 'rows:4'),
    ('anon', 'still cannot see unused or other drafts', format('select 1 from storage.objects where name in (%L,%L)', ad || '/unused.png', ao || '/logo.png'), 'rows:0'),
    ('admin', 'archives it', format('select public.archive_application(%L)', ad), 'rows:1'),
    ('anon', 'archived files hidden again', imgs, 'rows:2'),
    ('admin', 'manages categories', 'insert into public.categories (name, slug) values (''Zz New'',''zz-new'')', 'rows:1'),
    ('admin', 'deletes category', 'delete from public.categories where slug = ''zz-new''', 'rows:1'),
    ('admin', 'cannot delete category in use', format('delete from public.categories where id = %L', cat), 'error:23503'),
    ('admin', 'cannot publish incomplete app', 'insert into public.applications (name, slug, developer_name, status) values (''n'',''zz-n'',''d'',''published'')', 'error:23514'),
    ('admin', 'duplicate version code rejected', format('insert into public.releases (application_id, version, version_code) values (%L, ''x'', 1)', ap), 'error:23505'),
    ('admin', 'http download url rejected', format('select public.update_release(%L, ''{"download_url":"http://x"}'')', rd), 'error:23514'),
    ('admin', 'malformed download url rejected', format('select public.update_release(%L, ''{"download_url":"https://a b"}'')', rd), 'error:23514'),
    ('admin', 'null feature rejected', format('select public.update_release(%L, ''{"features":[null]}'')', rd), 'error:23514'),
    ('admin', 'oversized feature rejected', format('select public.update_release(%L, jsonb_build_object(''features'', jsonb_build_array(repeat(''x'', 5001))))', rd), 'error:23514'),
    ('admin', 'cannot move release', format('select public.update_release(%L, ''{"application_id":null}'')', rd), 'error:22023'),
    ('admin', 'publishes release', format('select public.update_release(%L, ''{"download_url":"https://example.invalid/e","release_date":"2026-01-01","status":"published"}'')', rd), 'rows:1'),
    ('admin', 'uploads image', format('insert into storage.objects (bucket_id, name) values (''application-logos'', %L)', ap || '/new.png'), 'rows:1'),
    ('admin', 'bad file path rejected', 'insert into storage.objects (bucket_id, name) values (''application-logos'', ''loose.png'')', 'error:42501'),
    ('admin', 'cannot upload to other bucket', format('insert into storage.objects (bucket_id, name) values (''zz-other'', %L)', ap || '/a.png'), 'error:42501'),
    ('admin', 'renames image', format('update storage.objects set name = %L where name = %L', ap || '/newer.png', ap || '/new.png'), 'rows:1'),
    ('admin', 'deletes image', format('delete from storage.objects where name = %L', ap || '/newer.png'), 'rows:1'),
    ('admin', 'reads download events', format('select 1 from public.download_events where release_id = %L', rp), 'rows:2'),
    ('admin', 'activity was logged', format('select 1 from public.admin_activity where admin_id = %L limit 1', u_admin), 'rows:1'),
    ('admin', 'cannot erase activity', 'delete from public.admin_activity', 'error:42501'),
    ('admin', 'cannot change roles', format('update public.profiles set role = ''admin'' where id = %L', u_user), 'error:42501'),
    ('admin', 'deletes application', format('delete from public.applications where id = %L', ao), 'rows:1'),
    ('owner', 'no public table without RLS', 'select 1 from pg_class where relnamespace in (''public''::regnamespace, ''private''::regnamespace) and relkind = ''r'' and not relrowsecurity', 'rows:0'),
    ('owner', 'definer functions pin search_path', 'select 1 from pg_proc where pronamespace in (''public''::regnamespace, ''private''::regnamespace) and prosecdef and not coalesce(array_to_string(proconfig, '','') like ''%search_path=%'', false)', 'rows:0'),
    ('owner', 'anon can execute only these functions', 'select 1 from pg_proc where pronamespace in (''public''::regnamespace, ''private''::regnamespace) and has_function_privilege(''anon'', oid, ''execute'') and proname not in (''record_download'', ''is_published_image'')', 'rows:0'),
    ('owner', 'image buckets are private', 'select 1 from storage.buckets where id like ''application-%'' and not public', 'rows:2')
    ) as t(who, label, stmt, expected)
  loop
    perform set_config('request.jwt.claims', case c.who
      when 'admin' then json_build_object('sub', u_admin, 'role', 'authenticated')::text
      when 'user' then json_build_object('sub', u_user, 'role', 'authenticated', 'user_metadata', json_build_object('role', 'admin'))::text
      else '{"role":"anon"}' end, true);
    perform set_config('request.headers', case c.who
      when 'ip1' then '{"cf-connecting-ip":"203.0.113.1"}'
      when 'ip2' then '{"x-forwarded-for":"203.0.113.2, 10.0.0.1"}'
      else '{}' end, true);
    perform set_config('role', case when c.who = 'owner' then 'none' when c.who in ('admin', 'user') then 'authenticated' else 'anon' end, true);
    begin
      execute c.stmt;
      get diagnostics n = row_count;
      actual := 'rows:' || n;
    exception when others then
      actual := 'error:' || sqlstate;
    end;
    perform set_config('role', 'none', true);
    if actual = c.expected then ok := ok + 1;
    else failed := failed || to_jsonb(format('%s: %s (expected %s, got %s)', c.who, c.label, c.expected, actual)); end if;
  end loop;

  -- Flood: rotating addresses are capped per release, per minute.
  delete from private.download_rate;
  perform set_config('role', 'anon', true);
  n := 0;
  for i in 1..80 loop
    perform set_config('request.headers', json_build_object('cf-connecting-ip', '198.51.100.' || i)::text, true);
    if public.record_download(rp::uuid) then n := n + 1; end if;
  end loop;
  if n = 60 then ok := ok + 1; else failed := failed || to_jsonb('flood: per-release cap, counted ' || n); end if;

  -- One client across many releases is capped at 30 per hour.
  perform set_config('role', 'none', true);
  delete from private.download_rate;
  insert into public.releases (application_id, version, version_code, download_url, release_date, status)
  select ap::uuid, 'f' || g, 100 + g, 'https://example.invalid/f', current_date, 'published' from generate_series(1, 40) g;
  select string_agg(id::text, ',') into s from public.releases where version_code > 100 and application_id = ap::uuid;
  perform set_config('role', 'anon', true);
  perform set_config('request.headers', '{"cf-connecting-ip":"192.0.2.9"}', true);
  n := 0;
  foreach actual in array string_to_array(s, ',') loop
    if public.record_download(actual::uuid) then n := n + 1; end if;
  end loop;
  if n = 30 then ok := ok + 1; else failed := failed || to_jsonb('flood: per-client cap, counted ' || n); end if;
  perform set_config('role', 'none', true);

  select count(*) into n from private.download_rate where key like '%192.0.2.9%';
  if n = 0 then ok := ok + 1; else failed := failed || to_jsonb('raw IP stored'::text); end if;

  raise exception 'TEST_REPORT passed=% failed=%', ok, failed;
end
$test$;
rollback;
