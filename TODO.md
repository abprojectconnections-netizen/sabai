# Travel Super App delivery checklist

## Foundation

- [x] Core MySQL schema: 95 tables and 37 foreign-key relationships.
- [x] Go/Gin starter: request IDs, response envelope, Auth and Trip routes.
- [x] OpenAPI baseline contract.
- [x] Docker Compose: MySQL, Redis, and API (MinIO removed 2026-12: images withdrawn upstream, never used by the API).
- [x] Flutter API client with Auth and Trip repositories.
- [x] Architecture, requirements, and developer documentation.
- [x] Docker verification: MySQL migration applied (95 tables), Redis and API healthy.

## Current vertical slice — Authentication and trips

- [x] Persist account registration in MySQL with a bcrypt password hash.
- [x] Implement signed JWT issue; authentication middleware is the next API security task.
- [x] Persist and list trips for the authenticated user.
- [x] Connect Flutter login and trip-planner UI to live endpoints.
- [x] Add unit and integration tests for this slice.

## Delivery backlog

- [x] Portal RBAC: Customer, Partner, Staff, and Admin roles enforced server-side.
- [x] Portal operational queue API: bookings, payments, partners, tickets, and disputes.
- [x] Audit trail records actor, action, affected entity, before/after state, IP, request ID, and timestamp.
- [ ] Bind authenticated Flutter session state to PortalRepository and replace dashboard fixture cards per role.
- [ ] OAuth adapters: Google, Facebook, and LINE.
- [x] Booking engine and availability locking: row lock + DB CHECK against overselling, 15-minute holds, worker releases expired holds (also in Docker Compose), late payments flagged for staff, only APPROVED partners can sell.
- [x] Public per-date availability API: `GET /catalog/items/{id}/availability`.
- [x] Flutter: date and quantity picker on the availability API (sold-out days shown, quantity capped by remaining units and 20).
- [x] Web prototype: same date and quantity picker (sold-out days disabled, quantity capped, 409 shown as sold out).
- [x] Stripe sandbox adapter (test mode, outside production): PromptPay QR, refunds, signed webhooks (`Stripe-Signature`), start-up checks.
- [x] Async PSP refunds: PROCESSING until the signed `refund.updated`/`refund.failed`; failed refunds go back to APPROVED and staff retry via `/portal/refunds/{id}/execute`.
- [x] Web prototype: PromptPay QR screen that waits for the server's PAID status.
- [x] Flutter: PromptPay QR screen that waits for the server's PAID status (qr_flutter); expired bookings no longer shown as paid.
- [ ] Payments still open: card collection with Stripe's client SDK in the apps, live PSP decision (design 0004 row 14).
- [ ] Wallet, coin, rewards, affiliate, commissions, and promotions.
- [ ] Chat, notifications, document storage, maps, live tracking, and AI adapters.
- [x] Operations basics: `/ready` (database) vs `/health` (liveness), graceful shutdown + server timeouts, container health check, operations runbook (`backend/docs/operations-runbook.md`) with alert queries; backups/restore already CI-tested.
- [x] Dependency scanning in CI: govulncheck (backend) and npm audit --audit-level=high (web); all findings fixed (Go 1.27, x/net, x/text, x/crypto, jwt v5.4.0; modular Firebase packages; cross-spawn).
- [x] Operations alerts: `GET /admin/ops/alerts` (refund.approve / settlement.review / audit.read) + Flutter admin screen: late payments not refunded, PSP refunds stuck > 3 days, failed refunds awaiting retry, rejected verified webhooks, holds not released.
- [x] Flutter: pubspec.lock committed, `--enforce-lockfile`, osv-scanner in CI (no findings).
- [x] Prometheus metrics on a separate listener (`METRICS_ADDR`): HTTP requests/latency by route template, in-flight, webhook results, Go runtime.
- [x] Monitoring as code: Prometheus alert rules (promtool unit-tested), Grafana dashboard, local `--profile monitoring`, CI check that rules/panels only use exported metrics.
- [x] Ops alerts: staff retry failed refunds from the console (confirmation, audited per person, never for one's own booking).
- [x] DAST: weekly + per-PR ZAP API scan of every OpenAPI operation (anonymous and signed-in customer); Medium/High fail unless accepted with reason + expiry (`security/zap/accepted.yml`). First run: no Medium/High; the two Low findings (nosniff, CORP) fixed with a security-headers middleware.
- [ ] Still open: Alertmanager routing per environment (who gets paged), production backup schedule + monthly restore drill.
- [ ] Object storage for uploads/documents (owner decision): S3-compatible store for local/staging (e.g. SeaweedFS, Garage, or a maintained MinIO build) and the production provider. Nothing uses it yet.
- [ ] Legacy root Flutter app (`lib/`, root `pubspec.yaml`, talks to PostgreSQL directly): retire or migrate? (owner decision; TODO line about PortalRepository refers to it).
- [x] Web prototype: Firebase Analytics behind PDPA opt-in consent (config from env, allow-listed events, withdraw in Settings).
- [ ] Firebase follow-ups: restrict the web API key by HTTP referrer, privacy notice / RoPA entry for Google Analytics, decide whether the Flutter app needs analytics too.
- [ ] Flutter Material migration (50 analyzer infos: `package:flutter/material.dart` deprecated in favour of `package:material_ui/material_ui.dart`, Flutter 3.47+). Deferred on purpose: `material_ui` 1.12.0 was days old when checked (2026-12-01) and dependencies that still import the old library (e.g. `qr_flutter`) need `MaterialUiCompatibilityBridge`. When done: `dart fix --apply --code=migrate_design_widgets`, add the bridge around legacy widgets, regenerate pubspec.lock, run the full widget suite.
