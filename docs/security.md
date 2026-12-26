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

Both buckets are public: anyone who has a file's URL can read it, including images of
draft apps. Do not upload confidential images. APK files are not stored in Supabase.

## Known limits
- `record_download` is public and not rate limited, so counts can be inflated.
- Admin accounts depend on Google account security: use two-step verification.

## Secrets
Only the project URL and publishable key may appear in frontend code. Never commit
secret or `service_role` keys, database passwords or the Google client secret.
