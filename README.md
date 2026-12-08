# Pottery Planner

Design a pot's profile, see it fired and thrown, and get its capacity and the raw clay
weight to throw it. One library of designs, shared between a website and an iPhone app.

| Folder | What it is |
| --- | --- |
| `web/` | The website (plain JavaScript + Vite), hosted on Vercel |
| `ios/` | The iPhone app (SwiftUI) |
| `supabase/` | Database schema for the shared library (Supabase: Postgres + sign-in) |
| `shared/fixtures/` | Test designs with expected results, so both apps calculate the same numbers |
| `original/` | The original single-file Pottery Planner, kept as the reference calculator |

Setup steps for Supabase, Vercel, Sign in with Apple and Xcode are in [docs/SETUP.md](docs/SETUP.md).
How the library and sync work is in [docs/data-model.md](docs/data-model.md).

## Web development

```sh
cd web
cp .env.example .env.local   # fill in your Supabase URL and publishable key
npm install
npm run dev                  # http://localhost:5173
npm test                     # checks the calculator against the original app
```

Without a `.env.local` the site still works, with a library stored in the browser only.

## Calculations

All geometry is stored as **fired** sizes in cm. `web/src/geometry.js` is the reference
implementation, unchanged from the original app (the tests load `original/pottery-planner.html`
and compare). If you change it, run `npm run fixtures` in `web/` to regenerate
`shared/fixtures/geometry.json`, and the iPhone app's tests will tell you if the Swift port disagrees.
