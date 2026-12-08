# Setup

Things only you can do, in order. Each takes a few minutes.

## 1. Supabase

1. Create a project at [supabase.com/dashboard](https://supabase.com/dashboard).
2. **Create the table**: open **SQL Editor → New query**, paste all of
   [`supabase/migrations/20261208000000_designs.sql`](../supabase/migrations/20261208000000_designs.sql)
   and press **Run**.
3. **Keys**: in **Project Settings → API Keys**, copy the **Project URL** and the **publishable key**
   (`sb_publishable_…`). Both are safe in a browser or app. Never use the secret key in either.
4. **Email confirmation** (optional): by default Supabase emails new accounts a confirmation link
   before they can sign in. To skip that, turn off **Confirm email** under
   **Authentication → Sign In / Providers → Email**.
5. **Link addresses** (for confirmation and password-reset emails): in **Authentication → URL Configuration**, set **Site URL** to your
   Vercel address (step 2 below, e.g. `https://pottery-calculator.vercel.app`) and add these
   **Redirect URLs**: your Vercel address, `https://*-egeriis.vercel.app/**` (preview deployments)
   and `http://localhost:5173`.

Supabase's built-in email sender only sends a few emails an hour (confirmations and password resets).
That's fine for you alone; for more, add your own SMTP under **Authentication → Emails → SMTP Settings**.

## 2. Vercel

1. **Add New → Project**, import `egeriis/pottery-calculator`. Leave Root Directory as the repo
   root: `vercel.json` already tells Vercel to build `web/`.
2. Under **Environment Variables** add, for all environments:
   - `VITE_SUPABASE_URL` = the Project URL
   - `VITE_SUPABASE_PUBLISHABLE_KEY` = the publishable key
3. Deploy. If you add the variables after the first deploy, redeploy so they take effect.

## 3. iPhone app

1. Install [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`.
2. In `ios/Config/`, copy `Secrets.example.xcconfig` to `Secrets.xcconfig` and fill in
   `SUPABASE_HOST` (just `xxxx.supabase.co`, no `https://`) and `SUPABASE_PUBLISHABLE_KEY`.
   This file isn't committed.
3. Run `xcodegen` in `ios/`, then open `PotteryPlanner.xcodeproj`. Run `xcodegen` again
   whenever you pull changes that add files.
4. Select the **PotteryPlanner** target → **Signing & Capabilities** and pick your team. Change the
   bundle ID (`me.egeriis.PotteryPlanner` in `ios/project.yml`) if Xcode says it's taken.
5. Plug in your iPhone (or pick it over Wi-Fi), choose it as the run destination and press Run.
   The first time, allow the developer profile on the phone under
   **Settings → General → VPN & Device Management**.

For TestFlight later: **Product → Archive → Distribute App → TestFlight & App Store**.

The app keeps the library on the phone, so it works without signal in the studio. Changes sync
when it's back online, when you open the app, and when you pull down on the library.
