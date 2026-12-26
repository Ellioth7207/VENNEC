-- Run in the Supabase SQL editor only, after the person has signed in with Google once.
-- Replace the address. Exactly one row should be returned; zero means nothing changed.
update public.profiles p set role = 'admin'
where p.id = (
  select u.id from auth.users u
  join auth.identities i on i.user_id = u.id and i.provider = 'google'
  where lower(u.email) = lower('REPLACE_WITH_ADMIN_EMAIL')
)
returning p.id, p.email, p.role;

-- To remove admin rights: update public.profiles set role = 'user' where email = '...';
