# Security

## Authorization
Admin rights come only from `profiles.role`, checked by `private.is_admin()`.
API roles have no permission to write that column. New accounts are always `user`;
user metadata and JWT claims are not consulted. No account is promoted automatically.

## Row Level Security (enabled on all seven tables)

| Table | Visitor | Signed-in user | Admin |
|---|---|---|---|
| categories | read | read | read, write |
| applications | read published | read published | all |
| releases | read published, of published apps | same | all |
| app_images | read, of published apps | same | all |
| profiles | none | read own; edit own name and avatar | read all; edit own name and avatar |
| download_events | none (count via function) | none | read |
| admin_activity | none | none | read |

Nobody can edit `admin_activity` or change roles through the API.

## Storage

| Bucket | Max size | Types | Write |
|---|---|---|---|
| `application-logos` | 1 MiB | PNG, JPEG, WebP | admin |
| `application-screenshots` | 5 MiB | PNG, JPEG, WebP | admin |

Both buckets are **private**. The public can read an object only while a published app
references it (`applications.logo_path` or `app_images.image_path`). Drafts, archived apps
and unreferenced uploads are admin only. A path must be inside its own app's folder
(`<application id>/<file>`), so publishing one app cannot expose another's files.

Frontend: do not use `getPublicUrl`. Use `createSignedUrl` with a short lifetime, or
`download` with the Supabase client.

Limits:
- A signed URL keeps working until it expires, even after the app is archived. Any visitor
  may sign a published image and choose a long lifetime. To cut access, delete or rename
  the file.
- Copies already downloaded or cached cannot be recalled.
- `logo_url` and `image_url` may hold external https links. Those are not protected by
  these policies; use the `*_path` columns for anything private until publication.
- APK files are not stored in Supabase.

## Download counting
`record_download` takes only a release id. Time comes from the database. It counts only
published releases of published apps, within these limits:

| Limit | Window | Depends on |
|---|---|---|
| 60 per release, all clients | 1 minute | nothing (always enforced) |
| 1 per client per release | 1 clock hour | gateway IP header |
| 30 per client, all releases | 1 clock hour | gateway IP header |

- The client address is read from `cf-connecting-ip`, else the first `x-forwarded-for`
  entry. **Which headers reach the database on this project, and whether a caller can
  forge them, has not been verified.** If forged, only the per-release limit holds.
- People behind one shared address (common on mobile networks) are counted once.
- Rotating addresses can still add up to 60 per minute per release, and using up that
  quota stops real clicks being counted for the rest of the minute.
- This limits what is **counted**, not how many requests reach the database. It is not
  DDoS protection. Stronger protection needs a CAPTCHA or an edge proxy.
- A salted hash of the address is stored for about two hours (purged on later clicks).
  Raw addresses are not stored by this function.

## Review notes
- `SECURITY DEFINER` functions (`is_admin`, `handle_auth_user`, `log_admin_activity`,
  `record_download`, and Supabase's `rls_auto_enable`) pin `search_path` and live outside
  the exposed API schema, except `rls_auto_enable`, whose API execute permission is revoked.
- New functions in Postgres are executable by everyone by default: every new migration must
  `revoke` and grant explicitly. The tests check what anonymous callers can execute.
- The advisor notes "RLS enabled, no policy" for the two `private` rate tables. Intentional.
- Role changes made in the SQL editor and file operations are not in `admin_activity`.
- Users can set their own `avatar_url` to any https address; do not treat it as trusted.
- Admin accounts depend on Google account security: use two-step verification.

## Secrets
Only the project URL and publishable key may appear in frontend code. Never commit
secret or `service_role` keys, database passwords or the Google client secret.
