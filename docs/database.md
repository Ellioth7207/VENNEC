# Database

All primary keys are UUIDs. All timestamps are `timestamptz`.

| Table | Purpose | Relationships | Key constraints |
|---|---|---|---|
| `profiles` | One row per auth user | `id` → `auth.users` (cascade) | `role` is `user` or `admin` |
| `categories` | App categories | | unique `name`, `slug` |
| `applications` | Catalogue entries | `category_id` → `categories` (restrict) | unique `slug`; `status` draft/published/archived |
| `releases` | Versions of an app | `application_id` → `applications` (cascade) | unique (`application_id`, `version_code`) |
| `app_images` | Screenshots | `application_id` → `applications` (cascade) | `display_order` >= 0 |
| `download_events` | One row per download click | `release_id` → `releases` (cascade) | no personal data |
| `admin_activity` | Audit trail | `admin_id` → `profiles` (set null) | written by triggers only |

Rules enforced by the database:

- Publishing an application needs a category, logo (`logo_path` or `logo_url`), short description and description.
- `applications.logo_path` and `app_images.image_path` are object names, `<application id>/<file>`.
- `features`: no null entries, at most 50 items and 5000 characters in total.
- Publishing a release needs a `download_url` and `release_date`.
- All URLs must start with `https://`. `file_size` is in bytes.
- Deleting an application also deletes its releases, images and download counts. Archive to keep them.

## Functions

| Function | Who | Effect |
|---|---|---|
| `publish_application(p_application_id)` | admin | Sets status to published |
| `archive_application(p_application_id)` | admin | Sets status to archived |
| `update_release(p_release_id, p_changes jsonb)` | admin | Changes listed fields only; unknown fields are rejected |
| `record_download(p_release_id)` | anyone | Counts a click on a publicly visible release, rate limited; returns `false` if not counted |

To publish a release:
`update_release(id, '{"status":"published","release_date":"2027-01-01","download_url":"https://..."}')`
