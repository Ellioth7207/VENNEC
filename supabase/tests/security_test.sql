-- VENNEC security tests. Run the whole file in the Supabase SQL editor (or via psql).
-- It ALWAYS ends with an error named TEST_REPORT: that error carries the results and
-- rolls back every fixture, so nothing is left behind.
begin;
do $test$
declare
  u_admin constant uuid := '00000000-0000-4000-8000-00000000000a';
  u_user  constant uuid := '00000000-0000-4000-8000-00000000000b';
  cat     constant uuid := '10000000-0000-4000-8000-000000000001';
  a_pub   constant uuid := '20000000-0000-4000-8000-000000000001';
  a_draft constant uuid := '20000000-0000-4000-8000-000000000002';
  r_pub   constant uuid := '30000000-0000-4000-8000-000000000001';
  r_draft constant uuid := '30000000-0000-4000-8000-000000000002';
  r_hid   constant uuid := '30000000-0000-4000-8000-000000000003';
  c record; n bigint; actual text; total int := 0; failed jsonb := '[]'; passed jsonb := '[]';
begin
  insert into auth.users (id, email, raw_user_meta_data) values
    (u_admin, 'admin@test.invalid', '{}'),
    (u_user,  'user@test.invalid',  '{"role":"admin","full_name":"Mallory"}');

  select count(*) into n from public.profiles where id in (u_admin, u_user) and role = 'user';
  total := total + 1;
  if n = 2 then passed := passed || to_jsonb('new accounts start as user, metadata role ignored'::text);
  else failed := failed || to_jsonb('new accounts did not start as user'::text); end if;

  update public.profiles set role = 'admin' where id = u_admin;  -- operator-only path
  insert into public.categories (id, name, slug) values (cat, 'Zz Test', 'zz-test');
  insert into public.applications (id, name, slug, short_description, description, logo_url, category_id, developer_name, status) values
    (a_pub,   'Pub',   'zz-pub',   's', 'd', 'https://example.invalid/l.png', cat, 'dev', 'published'),
    (a_draft, 'Draft', 'zz-draft', 's', 'd', 'https://example.invalid/l.png', cat, 'dev', 'draft');
  insert into public.releases (id, application_id, version, version_code, download_url, release_date, status) values
    (r_pub,   a_pub,   '1.0', 1, 'https://example.invalid/a', current_date, 'published'),
    (r_draft, a_pub,   '1.1', 2, null, null, 'draft'),
    (r_hid,   a_draft, '1.0', 1, 'https://example.invalid/b', current_date, 'published');
  insert into public.app_images (application_id, image_url) values
    (a_pub, 'https://example.invalid/1.png'), (a_draft, 'https://example.invalid/2.png');
  insert into public.admin_activity (admin_id, action, target_type, target_id) values (u_admin, 'insert', 'categories', cat);
  perform set_config('storage.allow_delete_query', 'true', true);  -- test policies, not the delete guard

  for c in
    select * from (values
    -- who, label, statement, expected ("rows:N" or "error:SQLSTATE")
    ('anon', 'sees only published applications', format('select 1 from public.applications where id in (%L,%L)', a_pub, a_draft), 'rows:1'),
    ('anon', 'sees only published releases of published apps', format('select 1 from public.releases where id in (%L,%L,%L)', r_pub, r_draft, r_hid), 'rows:1'),
    ('anon', 'sees only images of published apps', format('select 1 from public.app_images where application_id in (%L,%L)', a_pub, a_draft), 'rows:1'),
    ('anon', 'reads categories', format('select 1 from public.categories where id = %L', cat), 'rows:1'),
    ('anon', 'cannot read profiles', 'select 1 from public.profiles', 'error:42501'),
    ('anon', 'cannot read admin activity', 'select 1 from public.admin_activity', 'error:42501'),
    ('anon', 'cannot read download events', 'select 1 from public.download_events', 'error:42501'),
    ('anon', 'cannot insert category', 'insert into public.categories (name, slug) values (''x'',''x'')', 'error:42501'),
    ('anon', 'cannot update application', format('update public.applications set name = ''x'' where id = %L', a_pub), 'error:42501'),
    ('anon', 'cannot delete release', format('delete from public.releases where id = %L', r_pub), 'error:42501'),
    ('anon', 'cannot insert download event directly', format('insert into public.download_events (release_id) values (%L)', r_pub), 'error:42501'),
    ('anon', 'cannot call publish', format('select public.publish_application(%L)', a_draft), 'error:42501'),
    ('anon', 'records click on published release', format('select 1 where public.record_download(%L)', r_pub), 'rows:1'),
    ('anon', 'click on draft release ignored', format('select 1 where public.record_download(%L)', r_draft), 'rows:0'),
    ('anon', 'click on release of draft app ignored', format('select 1 where public.record_download(%L)', r_hid), 'rows:0'),
    ('anon', 'cannot upload image', 'insert into storage.objects (bucket_id, name) values (''application-logos'', ''zz/anon.png'')', 'error:42501'),

    ('user', 'sees only published applications', format('select 1 from public.applications where id in (%L,%L)', a_pub, a_draft), 'rows:1'),
    ('user', 'sees only own profile', 'select 1 from public.profiles', 'rows:1'),
    ('user', 'can edit own display name', format('update public.profiles set display_name = ''me'' where id = %L', u_user), 'rows:1'),
    ('user', 'cannot make self admin', format('update public.profiles set role = ''admin'' where id = %L', u_user), 'error:42501'),
    ('user', 'cannot insert a profile', 'insert into public.profiles (id, role) values (gen_random_uuid(), ''admin'')', 'error:42501'),
    ('user', 'cannot edit another profile', format('update public.profiles set display_name = ''x'' where id = %L', u_admin), 'rows:0'),
    ('user', 'cannot insert application', 'insert into public.applications (name, slug, developer_name) values (''x'',''zz-x'',''x'')', 'error:42501'),
    ('user', 'cannot update application', format('update public.applications set name = ''x'' where id = %L', a_pub), 'rows:0'),
    ('user', 'cannot delete release', format('delete from public.releases where id = %L', r_pub), 'rows:0'),
    ('user', 'cannot publish', format('select public.publish_application(%L)', a_draft), 'error:42501'),
    ('user', 'cannot archive', format('select public.archive_application(%L)', a_pub), 'error:42501'),
    ('user', 'cannot update release by function', format('select public.update_release(%L, ''{"version":"9"}'')', r_pub), 'error:42501'),
    ('user', 'sees no admin activity', 'select 1 from public.admin_activity', 'rows:0'),
    ('user', 'cannot forge admin activity', format('insert into public.admin_activity (action, target_type, target_id) values (''delete'',''x'',%L)', cat), 'error:42501'),
    ('user', 'cannot upload image', 'insert into storage.objects (bucket_id, name) values (''application-logos'', ''zz/user.png'')', 'error:42501'),

    ('admin', 'sees drafts', format('select 1 from public.applications where id in (%L,%L)', a_pub, a_draft), 'rows:2'),
    ('admin', 'manages categories: insert', 'insert into public.categories (name, slug) values (''Zz New'',''zz-new'')', 'rows:1'),
    ('admin', 'manages categories: update', 'update public.categories set description = ''d'' where slug = ''zz-new''', 'rows:1'),
    ('admin', 'manages categories: delete', 'delete from public.categories where slug = ''zz-new''', 'rows:1'),
    ('admin', 'cannot delete category in use', format('delete from public.categories where id = %L', cat), 'error:23503'),
    ('admin', 'creates application', 'insert into public.applications (name, slug, developer_name) values (''n'',''zz-n'',''d'')', 'rows:1'),
    ('admin', 'cannot publish incomplete application', 'update public.applications set status = ''published'' where slug = ''zz-n''', 'error:23514'),
    ('admin', 'creates release', format('insert into public.releases (application_id, version, version_code) values (%L, ''2'', 3)', a_pub), 'rows:1'),
    ('admin', 'duplicate version code rejected', format('insert into public.releases (application_id, version, version_code) values (%L, ''2b'', 3)', a_pub), 'error:23505'),
    ('admin', 'non-https download rejected', format('select public.update_release(%L, ''{"download_url":"http://x"}'')', r_draft), 'error:23514'),
    ('admin', 'cannot move release by function', format('select public.update_release(%L, ''{"application_id":null}'')', r_draft), 'error:22023'),
    ('admin', 'publishes release by function', format('select public.update_release(%L, ''{"download_url":"https://example.invalid/c","release_date":"2026-01-01","status":"published","features":["a"]}'')', r_draft), 'rows:1'),
    ('admin', 'publishes application', format('select public.publish_application(%L)', a_draft), 'rows:1'),
    ('admin', 'archives application', format('select public.archive_application(%L)', a_draft), 'rows:1'),
    ('admin', 'missing application reported', 'select public.publish_application(gen_random_uuid())', 'error:P0002'),
    ('admin', 'adds image', format('insert into public.app_images (application_id, image_url) values (%L, ''https://example.invalid/3.png'')', a_pub), 'rows:1'),
    ('admin', 'deletes release', format('delete from public.releases where id = %L', r_draft), 'rows:1'),
    ('admin', 'deletes application', format('delete from public.applications where id = %L', a_draft), 'rows:1'),
    ('admin', 'reads download events', format('select 1 from public.download_events where release_id = %L', r_pub), 'rows:1'),
    ('admin', 'activity was logged', format('select 1 from public.admin_activity where admin_id = %L and action = ''delete'' and target_type = ''applications''', u_admin), 'rows:1'),
    ('admin', 'cannot erase activity', 'delete from public.admin_activity', 'error:42501'),
    ('admin', 'cannot change roles through API', format('update public.profiles set role = ''admin'' where id = %L', u_user), 'error:42501'),
    ('admin', 'uploads logo', 'insert into storage.objects (bucket_id, name) values (''application-logos'', ''zz/a.png'')', 'rows:1'),
    ('admin', 'uploads screenshot', 'insert into storage.objects (bucket_id, name) values (''application-screenshots'', ''zz/a.png'')', 'rows:1'),
    ('admin', 'cannot upload to another bucket', 'insert into storage.objects (bucket_id, name) values (''zz-other'', ''a.png'')', 'error:42501'),

    ('user', 'cannot overwrite image', 'update storage.objects set name = ''zz/h.png'' where name = ''zz/a.png''', 'rows:0'),
    ('user', 'cannot delete image', 'delete from storage.objects where name = ''zz/a.png''', 'rows:0'),
    ('anon', 'cannot list images', 'select 1 from storage.objects where name = ''zz/a.png''', 'rows:0'),
    ('anon', 'cannot delete image', 'delete from storage.objects where name = ''zz/a.png''', 'rows:0'),
    ('admin', 'renames image', 'update storage.objects set name = ''zz/b.png'' where name = ''zz/a.png''', 'rows:2'),
    ('admin', 'deletes images', 'delete from storage.objects where name = ''zz/b.png''', 'rows:2')
    ) as t(who, label, stmt, expected)
  loop
    perform set_config('request.jwt.claims', case c.who
      when 'anon'  then '{"role":"anon"}'
      when 'admin' then json_build_object('sub', u_admin, 'role', 'authenticated')::text
      else json_build_object('sub', u_user, 'role', 'authenticated', 'user_metadata', json_build_object('role', 'admin'))::text
    end, true);
    perform set_config('role', case c.who when 'anon' then 'anon' else 'authenticated' end, true);
    begin
      execute c.stmt;
      get diagnostics n = row_count;
      actual := 'rows:' || n;
    exception when others then
      actual := 'error:' || sqlstate;
    end;
    perform set_config('role', 'none', true);
    total := total + 1;
    if actual = c.expected then passed := passed || to_jsonb(c.who || ': ' || c.label);
    else failed := failed || to_jsonb(format('%s: %s (expected %s, got %s)', c.who, c.label, c.expected, actual)); end if;
  end loop;

  raise exception 'TEST_REPORT total=% passed=% failed=%', total, jsonb_array_length(passed), failed;
end
$test$;
rollback;
