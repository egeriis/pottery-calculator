# Setup

Things only you can do, in order. Each takes a few minutes.

## 1. Supabase

1. Create a project at [supabase.com/dashboard](https://supabase.com/dashboard).
2. **Create the table**: open **SQL Editor → New query**, paste all of
   [`supabase/migrations/20261208000000_designs.sql`](../supabase/migrations/20261208000000_designs.sql)
   and press **Run**.
3. **Keys**: in **Project Settings → API Keys**, copy the **Project URL** and the **publishable key**
   (`sb_publishable_…`). Both are safe in a browser or app. Never use the secret key in either.
4. **Email sign-in with a code**: in **Authentication → Emails → Templates → Magic Link**, add the
   code to the email body, for example:

   ```html
   <h2>Your Pottery Planner sign-in code</h2>
   <p>Enter this code: <strong>{{ .Token }}</strong></p>
   <p>Or <a href="{{ .ConfirmationURL }}">sign in with this link</a> on the device you started from.</p>
   ```

   The iPhone app needs the code; the website accepts either.
5. **Sign-in addresses**: in **Authentication → URL Configuration**, set **Site URL** to your
   Vercel address (step 2 below, e.g. `https://pottery-calculator.vercel.app`) and add these
   **Redirect URLs**: your Vercel address, `https://*-egeriis.vercel.app/**` (preview deployments)
   and `http://localhost:5173`.

Supabase's built-in email sender only sends a few emails an hour. That's fine for you alone; for
more, add your own SMTP under **Authentication → Emails → SMTP Settings**.

## 2. Vercel

1. **Add New → Project**, import `egeriis/pottery-calculator`. Leave Root Directory as the repo
   root: `vercel.json` already tells Vercel to build `web/`.
2. Under **Environment Variables** add, for all environments:
   - `VITE_SUPABASE_URL` = the Project URL
   - `VITE_SUPABASE_PUBLISHABLE_KEY` = the publishable key
3. Deploy. If you add the variables after the first deploy, redeploy so they take effect.

## 3. Sign in with Apple

Native sign-in in the iPhone app needs only steps 1 and 5. The website needs all of them.

In [Apple Developer → Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list):

1. **App ID**: create one with bundle ID `me.egeriis.PotteryPlanner` (or your own; then change
   it in `ios/project.yml` too) and tick **Sign in with Apple**.
2. **Services ID** (for the website): create one, e.g. `me.egeriis.PotteryPlanner.web`, enable
   **Sign in with Apple**, press **Configure**, choose the App ID above, and add:
   - Domain: `<your-project-ref>.supabase.co`
   - Return URL: `https://<your-project-ref>.supabase.co/auth/v1/callback`
3. **Key**: under **Keys**, create one with **Sign in with Apple** enabled and download the `.p8` file.
   Note its Key ID and your Team ID (top right of the developer site).
4. **Secret**: generate the client secret from the `.p8` with the tool on
   [Supabase's Apple guide](https://supabase.com/docs/guides/auth/social-login/auth-apple)
   (use Chrome or Firefox, not Safari). Apple makes this expire after 6 months: put a reminder in
   your calendar to make a new one, or website sign-in with Apple stops working (email keeps working).
5. In Supabase **Authentication → Sign In / Providers → Apple**: enable it, and in **Client IDs**
   enter the Services ID **first**, then the bundle ID, comma separated:
   `me.egeriis.PotteryPlanner.web,me.egeriis.PotteryPlanner`. Paste the secret from step 4 in
   **Secret Key**. Save.

## 4. iPhone app

1. Install [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`.
2. In `ios/Config/`, copy `Secrets.example.xcconfig` to `Secrets.xcconfig` and fill in
   `SUPABASE_HOST` (just `xxxx.supabase.co`, no `https://`) and `SUPABASE_PUBLISHABLE_KEY`.
   This file isn't committed.
3. Run `xcodegen` in `ios/`, then open `PotteryPlanner.xcodeproj`. Run `xcodegen` again
   whenever you pull changes that add files.
4. Select the **PotteryPlanner** target → **Signing & Capabilities**, pick your team, and check the
   bundle ID matches the App ID from step 3.1. **Sign in with Apple** is already listed there.
5. Plug in your iPhone (or pick it over Wi-Fi), choose it as the run destination and press Run.
   The first time, allow the developer profile on the phone under
   **Settings → General → VPN & Device Management**.

For TestFlight later: **Product → Archive → Distribute App → TestFlight & App Store**.

The app keeps the library on the phone, so it works without signal in the studio. Changes sync
when it's back online, when you open the app, and when you pull down on the library.
