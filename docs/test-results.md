# Test results (26 December 2026)

| Check | Result |
|---|---|
| `security_test.sql` on the Supabase project | 63 of 63 passed, rolled back |
| Same script on a local PostgreSQL 16 stand-in (before applying) | 63 of 63 passed |
| Catalog check | 7 tables, RLS on all, 6 foreign keys, 2 buckets |
| Leftover test data | 0 rows |
| Supabase security and performance advisors | no findings |

The tests simulate visitors, users and admins inside the database by switching
Postgres role and JWT claims. **Not tested:** real Google sign-in, requests through the
REST API, and real file uploads (so bucket size and type limits are configured but
not exercised).
