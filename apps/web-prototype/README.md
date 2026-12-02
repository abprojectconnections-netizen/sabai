# Sabai Travel — Web Prototype (User App MVP)

Interactive React prototype of the Travel Super App ("Sabai"), restructured from a single 3,700-line file into
modules with an environment-aware data layer, tests and docs. UI copy is Thai.

Flows: auth, home, search, AI planner, trips + secretary hub (calendar, conflicts, checklists, agenda),
multi-airline flight selection, Google Maps navigation, reminders, Google Calendar / `.ics` export,
booking, payment, wallet, coupons, reviews, notifications, community, help, settings, my bookings (cancel).

## Quick start
```bash
cd apps/web-prototype
npm install
npm run dev          # DEV, mock data (no backend needed)
npm run check        # lint + tests + build
```

| Script | Purpose |
|---|---|
| `dev` / `dev:beta` | Vite dev server (mock / BETA API) |
| `build` / `build:beta` / `build:prod` | Bundle for each environment |
| `lint`, `test`, `test:watch` | ESLint 9, Vitest |
| `check` | lint + test + build |

## Environments
See `docs/04-environments-and-release.md`. In short: DEV may use mock or beta API; BETA never uses production;
PRODUCTION requires `VITE_API_MODE=production` and an https, non-localhost `VITE_API_BASE_URL`.
Invalid configuration renders a ConfigError screen instead of starting. Only DEV defaults to mock.

## Layout
```
src/config        env parsing + validation
src/repositories  AppRepository contract, mock + HTTP implementations, error mapping
src/app           BootGate (config → repository → snapshot), EnvBadge, SabaiTravelApp (navigation/state)
src/domain        pure logic: dates, flights, trip plan, calendar export, reminders, bookings, maps
src/features      screens per feature
src/components    shared UI
src/data          catalog + fixtures (mock only)
tests/unit        domain, config, repositories
tests/ui          BootGate and auth flows
docs              audit, requirements, architecture, API, release, limitations
```

## Honest status
This is a **prototype**. Most data is in-memory mock data; flights are simulated; payments are not real.
Only auth (register/login) is wired to the real backend contract, and that integration is tested against a fake
`fetch`, **not** against a running server. See `docs/05-known-limitations.md`.

## Public demo on Firebase Hosting

`npm run build:demo` builds the app on the in-browser mock data (`.env.demo`: BETA badge, simulated payments, no API,
analytics off). `.github/workflows/firebase-demo.yml` tests it and publishes it to the Firebase Hosting **preview
channel** `demo` of project `absmart-350e5` on every change to `main` (or on demand from the Actions tab). The live site
of that project is never touched; the channel URL is printed in the run summary and expires 30 days after the last
deploy. Setup (owner, once): add the repository secret `FIREBASE_SERVICE_ACCOUNT_ABSMART_350E5` (JSON key of a service
account with the Firebase Hosting Admin role). Until then the workflow builds and tests but skips the deploy.

Manual alternative from your own machine: `npm run build:demo`, then at the repository root
`npx firebase-tools hosting:channel:deploy demo --expires 30d` (after `firebase login`).
