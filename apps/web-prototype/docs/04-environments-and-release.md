# Environments and release

| Env | API mode | Notes |
|---|---|---|
| DEV | mock (default) or beta | `.env.development` committed |
| BETA | mock or beta, never production | copy `.env.beta.example` |
| PRODUCTION | production only, https, non-local | copy `.env.production.example` |

Note: `vite build` itself succeeds without variables; the guard runs at app start (ConfigError screen).
The release pipeline must therefore supply the variables and smoke-test that the app boots.

## Release gates (status as of this change)
| Gate | Status |
|---|---|
| Lint | PASS (0 errors) |
| Web unit + UI tests | PASS — 89 tests / 11 files |
| Backend tests (Go, sqlmock) | PASS — see backend README; not run on real MySQL |
| Build (dev/beta/production modes) | PASS |
| Coverage measurement | NOT MEASURED |
| E2E against real backend | NOT VERIFIED |
| Backend against real MySQL (docker compose) | NOT VERIFIED |
| Security review, load, accessibility audit | NOT DONE |
| Deployment | NOT DONE — nothing was deployed |

## Firebase Analytics (optional)

Analytics is **off** unless all `VITE_FIREBASE_*` variables are set (see `.env.beta.example` / `.env.production.example`); a
partial or malformed set stops the app with the ConfigError screen. `.env.development` sets none, so DEV and the test suite
never load Firebase.

When configured, the app asks for consent once (Thailand PDPA opt-in): nothing is downloaded, initialised or sent before
"อนุญาต", and "ไม่อนุญาต" never loads the SDK. The choice is stored in `localStorage` (`sabai.analyticsConsent.v1`) and can be
withdrawn in การตั้งค่า > ความเป็นส่วนตัว, which turns collection off at once. Events are allow-listed in
`src/platform/analytics.js` and carry no personal data: `screen_view` (screen id only) and `booking_completed`
(item category, quantity). The SDK is loaded from npm (`firebase` 13.4.0) as a separate chunk after consent.

Before the first real release: restrict the Firebase web API key in Google Cloud console (APIs & Services > Credentials,
HTTP referrers = the app's domains, only the Firebase APIs it needs), turn on App Check if other Firebase products are added,
and record Google Analytics in the privacy notice and the record of processing activities (data processor: Google).
