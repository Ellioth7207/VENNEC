# Setup

The migrations are already applied to the `VENNEC` project (`khhlxgiuvephckrfbgpl`).
For a new project: `supabase link --project-ref <ref>` then `supabase db push`.

## 1. Google OAuth client (Google Cloud Console)
1. Set up the OAuth consent screen (Google Auth Platform), with scopes `openid`, `email`, `profile`.
2. Create a client of type **Web application**.
3. Authorized JavaScript origin: the site address (intended `https://vennec.pages.dev`).
4. Authorized redirect URI: `https://khhlxgiuvephckrfbgpl.supabase.co/auth/v1/callback`
5. While the app is in "Testing", add each admin's address as a test user.

## 2. Supabase dashboard > Authentication
1. Sign In / Providers > Google: enable, paste the client ID and secret. Enter the secret only here.
2. Turn off the Email provider and anonymous sign-ins, so Google is the only way in.
3. URL Configuration: set Site URL to the site address, and add it (plus any local
   development address) to Redirect URLs.

## 3. Create the first administrator
Sign in once with Google, then run `supabase/scripts/grant_admin.sql` in the SQL editor.
Signing in needs a page that starts the login, so this waits for the frontend
(or a temporary local test page).

## 4. Images
Upload to `application-logos` or `application-screenshots` as `<application id>/<file>`,
then store that name in `logo_path` or `image_path`. Buckets are private; serve images
with signed URLs (see [security](security.md#storage)).

## 5. Verify on the live API (after the frontend or a test client exists)
1. Upload an image to a draft app. Without signing in, both the `/object/public/...` URL and
   a `createSignedUrl` call must fail. Publish the app: signing must succeed.
2. Try a wrong file type and an oversized file: both must be rejected.
3. Call `record_download` twice from one device: `true`, then `false`. Repeat with a made-up
   `x-forwarded-for` header: it should still return `false`. If it returns `true`, the
   per-client limits can be bypassed.

## 6. Run the security tests
Paste `supabase/tests/security_test.sql` into the SQL editor. It ends with an error
called `TEST_REPORT` by design; `failed=[]` means everything passed. Nothing is kept.
