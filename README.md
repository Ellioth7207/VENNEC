# VENNEC

Android application distribution platform. Backend on Supabase (Postgres, Auth, Storage).
The frontend is not built yet.

- [Database schema and functions](docs/database.md)
- [Security and storage](docs/security.md)
- [Setup instructions](docs/setup.md)
- [Test results](docs/test-results.md)

```
supabase/migrations/   schema, security, functions, storage (apply in name order)
supabase/tests/        security_test.sql (rolls itself back)
supabase/scripts/      grant_admin.sql (manual, SQL editor only)
```
