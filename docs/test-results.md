# Test results (26 December 2026, after the security patch)

| Check | Result |
|---|---|
| `security_test.sql` on the Supabase project | 84 of 84 passed, rolled back |
| Same script on a local PostgreSQL 16 stand-in (before applying) | 84 of 84 passed |
| Test data left on the project | 0 rows |
| Buckets | both private |
| Supabase performance advisor | no findings |
| Supabase security advisor | 2 info notes: private rate tables have RLS and no policy (intended) |

Tests simulate visitors, users, admins and request headers inside the database.

**Not verified:**
- Real Google sign-in.
- Requests through the REST and Storage APIs, including signed and public URLs.
- Real file uploads, so size and MIME limits are configured but not exercised.
- Which client IP headers the live gateway passes on, and whether they can be forged.
- Rate limiting under concurrent load.
