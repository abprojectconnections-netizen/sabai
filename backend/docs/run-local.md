# Run the whole stack locally (backend + seeded catalogue + web, beta mode)

This is for development only. Everything uses the **mock** payment provider; no real money or real supplier is involved.

## 1. Database

```bash
docker compose up -d mysql migrate          # MySQL 8.4 on :3308, applies database/migrations (see database/README.md)
```

Without Docker: create an empty database and run `MYSQL_HOST=… MYSQL_USER=… MYSQL_PASSWORD=… MYSQL_DATABASE=… database/migrate.sh up`.

## 2. Demo catalogue

```bash
cd backend
export MYSQL_DSN='travel:travel@tcp(127.0.0.1:3308)/travel_super_app?parseTime=true'
go run ./cmd/seed -yes          # idempotent; refuses when APP_ENV=prod|production; creates no login and no payment data
```

It adds one approved demo partner and four bookable items (tour, hotel, attraction ticket, airport transfer) plus one sold-out item
that must NOT appear in the catalogue, with availability for the next 90 days.

### One sign-in per role (optional, local/test only)

Easiest, from the repo root: `scripts/local.sh seed-accounts`. If no password is set it generates a random one,
saves it as `SEED_ACCOUNT_PASSWORD` in `config/env/local.env` (git-ignored), applies it to the accounts and prints it.
`scripts/local.sh seed-password` prints it again. Or by hand:

```bash
export SEED_ACCOUNT_PASSWORD='choose-a-local-password'   # at least 12 characters; there is no default
go run ./cmd/seed -yes -accounts                          # add -reset-passwords to set it again on existing accounts
```

| Account | Role | What it can do |
|---|---|---|
| `customer@sabai.test` | CUSTOMER | browse, book, pay (sandbox), trips, community |
| `staff@sabai.test` | STAFF | staff portal: bookings, tickets, disputes, partner review, moderation |
| `booking-officer@sabai.test` | BOOKING_OFFICER | bookings and tickets |
| `refund-officer@sabai.test` | REFUND_OFFICER | การเงิน: refund queue, approve up to 5,000 THB |
| `finance-manager@sabai.test` | FINANCE_MANAGER | การเงิน: refunds up to 50,000 THB, partner settlements |
| `cfo@sabai.test` | CFO_CEO | refunds without limit, commission policy, financial role approval, audit |
| `admin@sabai.test` / `system-admin@sabai.test` | ADMIN / SYSTEM_ADMIN | users, roles (request/approve), feature flags; no money permissions |
| `auditor@sabai.test` | AUDITOR | read-only audit log and ops alerts |
| `partner@sabai.test` | PARTNER | owner of the demo partner: ร้านของฉัน (products, bookings, settlements) |
| `partner-admin@sabai.test` | PARTNER_ADMIN | member of the demo partner: products and bookings |
| `partner-finance@sabai.test` | PARTNER_FINANCE | member of the demo partner: settlements |

The roles are granted directly (not through the two-person role request), so each grant is written to `audit_logs` as
`dev.seed.role_granted`. The command refuses when APP_ENV is beta, staging or production. Accounts use the reserved
`.test` domain, so no e-mail can ever be delivered to them.

## 3. API

```bash
export JWT_SECRET='dev-only-secret-change-me-0123456789' APP_ENV=development APP_PORT=8088
export CORS_ALLOWED_ORIGINS=http://localhost:5173
export FINANCIAL_TRANSACTIONS_ENABLED=true PAYMENT_PROVIDER=mock SUPPLIER_MODE=mock MOCK_PSP_SECRET=dev-psp-secret
go run ./cmd/api
```

`FINANCIAL_TRANSACTIONS_ENABLED=true` is what allows bookings and payments; it is `false` by default. The payment simulator
(`POST /dev/payments/simulate`) exists only with the mock provider and `APP_ENV` other than `prod`.

In a second terminal, run the scheduled jobs (`MYSQL_DSN` as above):

```bash
go run ./cmd/worker            # every minute; add -once to run a single pass
```

A booking holds its units for 15 minutes. Without the worker, unpaid bookings never give them back and dates look sold
out. With `docker compose up` the `worker` service does this for you.

## 4. Web (beta mode)

```bash
cd apps/web-prototype
VITE_APP_ENV=beta VITE_API_MODE=beta VITE_API_BASE_URL=http://localhost:8088/api/v1 npm run dev     # http://localhost:5173
```

Register in the app (or `POST /auth/register`), open Search, pick an item, pay. In this mode the booking, price, payment result and
refund all come from the API; the app only sends ids, a date, a quantity and a payment method.

## 5. Smoke test without a browser

```bash
cd backend && API=http://localhost:8088/api/v1 ./scripts/e2e-smoke.sh      # needs curl and jq
```

Registers a user, books a tour 5 days out, pays through the simulator and requests a refund (auto-approved: inside the free-cancellation window and under the auto limit).

## Things you will notice (they are the policy, not bugs)

- The web app books the **next available date**, which is tomorrow in the seed data: cancelling it is refused with "no refund is due under the cancellation policy" because the free-cancellation window is 48 hours.
- The wallet stays at 0.00 after a refund: refunds go back to the original payment method; the wallet only receives refund credit with the customer's recorded consent (needs approved legal wording, see design 0004).
- Ratings and review counts of catalogue items show 0 (no data source yet).

## Shortcut (scripts/local.sh)

`scripts/local.sh up | seed | api | worker | smoke | test | backup | restore <file> | status | down` wraps the steps above using
`config/env/local.env` (or `local.env.example` when you have no private copy). `make local-up`, `local-seed`, `local-api`
work the same. It refuses to run with `APP_ENV=prod|production`. Environment templates for local/test/staging/production and
their rules are in `config/env/README.md`.

## Stripe sandbox (optional)

The mock provider is the default and needs nothing. To try Stripe's **test mode** instead (no real money moves):

1. In the Stripe dashboard (test mode), copy a secret key `sk_test_...` (or a restricted key `rk_test_...` with write access to
   PaymentIntents and Refunds).
2. Forward webhooks to the API with the Stripe CLI and copy the `whsec_...` it prints:
   `stripe listen --forward-to localhost:8088/api/v1/webhooks/payments --events payment_intent.succeeded,payment_intent.payment_failed,refund.updated,refund.failed`
3. In your untracked `config/env/local.env`: `PAYMENT_PROVIDER=stripe`, `STRIPE_SECRET_KEY=sk_test_...`,
   `STRIPE_WEBHOOK_SECRET=whsec_...`, then restart the API.
4. Book, create a `PROMPTPAY_QR` intent: the response carries Stripe's QR data. In test mode the PromptPay instructions page
   from Stripe lets you authorise or fail the test payment; the signed webhook then moves the booking to `PAID`.

Rules enforced in code (`safety.Check`, `payment.NewStripeFromEnv`):
- without the four go-live approvals, Stripe runs only with a test key and `APP_ENV` other than production;
- the API refuses to start with a live key outside production, a test key in production, or a missing key or webhook secret;
- `/dev/payments/simulate` stays mock-only; partner payouts are refused (they would need Stripe Connect);
- `CARD` intents are created but not confirmed: card details must be collected by Stripe's client SDK, which the apps do not
  have yet, so in practice the sandbox is PromptPay.

Checked against Stripe's docs (2026-11-29): PromptPay needs the payer's e-mail at confirmation, amounts are in satang
(THB minimum 10.00), success is `payment_intent.succeeded`, and the QR string is `next_action.promptpay_display_qr_code.data`.

Refunds: Stripe refunds PromptPay payments **asynchronously** (the customer may be e-mailed for a bank account). A refund
Stripe answers as `pending` stays `PROCESSING` (`psp_refund_status = PENDING`) and nothing is booked as refunded until the signed
`refund.updated` (succeeded) arrives; then the payment's refunded amount, the booking cancellation and the seat release happen.
`refund.failed` (or status failed/canceled) puts the refund back to `APPROVED` with `psp_refund_status = FAILED` and an audit
entry; staff pay it out again with `POST /api/v1/portal/refunds/{id}/execute` (new attempt, new idempotency key). Add
`refund.updated,refund.failed` to the `stripe listen --events` list to test this locally.

Operating the API (health/readiness, alerts, backups, incidents): see [operations-runbook.md](operations-runbook.md).

Toolchain: Go 1.26 or newer (`go.mod`); CI and the Docker image use Go 1.27. CI fails on any vulnerability that `govulncheck` finds reachable from the code.
