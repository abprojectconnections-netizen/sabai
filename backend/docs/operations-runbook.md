# Operations runbook (API, worker, database)

For on-call engineers. Every SQL query here is **read-only**; anything that changes data goes through the API or the
approval flows, never through ad-hoc SQL. Production deployment and live payments stay disabled until the owner approves
them (see the go-live gates in `docs/design/0004-*`).

## 1. Health signals

| Endpoint | Meaning | Use for |
|---|---|---|
| `GET /health` | The process answers. Never touches dependencies. | Liveness (restart only if this fails). |
| `GET /ready` | MySQL answered a ping within 2 s. `503 {"status":"not_ready"}` otherwise; no error details. | Readiness / load balancer. Do **not** use it for liveness, or a database outage becomes a restart loop. |
| `travel-api -healthcheck` | Calls its own `/ready` (exit 0/1). | Container health check (the image is distroless, no curl). Docker Compose uses it. |

Shutdown: on SIGTERM the API stops accepting connections and gives in-flight requests **25 s** (`server.ShutdownTimeout`)
to finish, e.g. a payment webhook in the middle of its transaction. The orchestrator's grace period must be longer
(Compose: `stop_grace_period: 30s`; Kubernetes: `terminationGracePeriodSeconds` ≥ 30). The worker stops between runs.

Server timeouts: read header 10 s, read 30 s, write 60 s, idle 120 s (`internal/platform/server`).

### Metrics

Set `METRICS_ADDR` (e.g. `127.0.0.1:9090`, or `:9090` inside a private network) to serve `GET /metrics` in the Prometheus text
format on a **separate listener**; it is never exposed on the public API port, and is off when unset. Series:
`http_requests_total{method,route,status}`, `http_request_duration_seconds{method,route}` (histogram),
`http_requests_in_flight`, `payment_webhooks_total{provider,result}`, `go_goroutines`, `go_memstats_heap_alloc_bytes`,
`process_start_time_seconds`. Routes are templates (`/api/v1/bookings/:id`), so no id or personal data becomes a label.

Example alert expressions:

```
sum(rate(http_requests_total{status=~"5.."}[5m])) / sum(rate(http_requests_total[5m])) > 0.01
increase(payment_webhooks_total{result="REJECTED_SIGNATURE"}[15m]) > 0
histogram_quantile(0.95, sum by (le) (rate(http_request_duration_seconds_bucket[5m]))) > 1
```

**Alert rules and dashboard are code** (`monitoring/`): `prometheus/rules/sabai-api.rules.yml` (API down, 5xx > 1 %,
p95 > 1 s, webhook signature/replay rejected, webhooks failing to apply, restart loop, goroutine leak; each names the
runbook section to follow), unit-tested with `promtool test rules`, and the Grafana dashboard
`grafana/dashboards/sabai-api.json`. CI (`.github/workflows/monitoring.yml`) also fails when a rule or panel queries a
metric the API does not export. Try it locally: `docker compose --profile monitoring up -d`, then Grafana at
http://127.0.0.1:3001 (read-only without signing in) and Prometheus at http://127.0.0.1:9091/alerts. For staging and
production, load the same rule files and dashboard, scrape each API's `METRICS_ADDR`, and route alerts in that
environment's Alertmanager (critical and high: page on-call; warning: ticket). The webhook series start at 0 when the
API starts, so even the first rejected webhook after a deploy alerts.

The admin console shows the same checks without SQL: `GET /api/v1/admin/ops/alerts` (roles with `refund.approve`,
`settlement.review` or `audit.read`) returns late payments not refunded, PSP refunds pending > 3 days, failed refunds
awaiting a retry, verified webhooks rejected in 24 h and holds not released, each with up to 20 items (ids, amounts, times).

## 2. What to alert on

| Signal | Threshold (start here, tune later) | First action |
|---|---|---|
| `/ready` failing | 2 consecutive checks | §4 Database unreachable |
| HTTP 5xx rate | > 1 % of requests over 5 min | Logs by `X-Request-ID`; recent deploy? → §5 rollback |
| Webhooks rejected | any `REJECTED_SIGNATURE` in 15 min (`payment_webhooks_total` only: bad signatures are never stored); `REJECTED_REPLAY` / `REJECTED_UNKNOWN` also in query A | Webhook secret rotated or wrong endpoint → §6 |
| Refunds stuck in PSP | `PROCESSING` older than 3 days (query B) | §7 |
| Late payments | any `payment.late_success` (query C) | §7: money arrived for an expired booking; staff refund |
| Hold expiry not running | `PENDING_PAYMENT` bookings past `expires_at` + 10 min (query D) | Worker down → restart it, check logs |
| Backup age | last successful backup > 26 h | §3 |

```sql
-- A. webhook results in the last hour
SELECT provider, processing_result, COUNT(*) FROM payment_webhook_events
WHERE received_at > NOW() - INTERVAL 1 HOUR GROUP BY provider, processing_result;

-- B. refunds waiting for the PSP for more than 3 days
SELECT id, booking_id, approved_amount, updated_at FROM refund_requests
WHERE status = 'PROCESSING' AND psp_refund_status = 'PENDING' AND updated_at < NOW() - INTERVAL 3 DAY;

-- C. payments that arrived after their booking expired (customer was charged; staff must refund)
SELECT entity_id, occurred_at, field_changes_json FROM financial_audit_logs
WHERE action = 'payment.late_success' AND occurred_at > NOW() - INTERVAL 7 DAY;

-- D. holds the worker should already have released
SELECT COUNT(*) FROM bookings WHERE status = 'PENDING_PAYMENT' AND expires_at < NOW() - INTERVAL 10 MINUTE;
```

Every API response carries `X-Request-ID`; quote it in incidents and search the access log for it.

## 3. Backups and restore

- Logical backup: `database/backup.sh [file]` (consistent `mysqldump --single-transaction`, gzip, integrity-checked, written
  atomically). Locally: `scripts/local.sh backup`.
- Restore: `CONFIRM_DESTRUCTIVE=yes database/restore.sh <file>` only into an **empty** database. It refuses a non-empty
  target, a missing confirmation, and `APP_ENV=prod|production`. Locally: `scripts/local.sh restore <file>` restores into
  `<db>_restore` and never touches the original.
- CI proves the round trip on every backend change (row counts compared, refusals checked).
- Production (to set up before go-live): daily managed snapshots with point-in-time recovery (binary logs) **plus** a
  daily logical backup to separate storage, encrypted, kept 35 days; a restore drill into a scratch database once a month,
  recorded with the time it took (RTO) and the newest data recovered (RPO).
- Never restore over a live database. Restore next to it, verify, then switch the application's DSN.

## 4. Database unreachable (`/ready` = 503)

1. Is it all instances? If only one, take it out of rotation (readiness already does) and look at its network/DSN.
2. Check MySQL itself: up, connections (`SHOW STATUS LIKE 'Threads_connected'`, max 20 per API instance), disk space.
3. Payment webhooks that fail with 5xx are **retried by the PSP**; nothing is lost while the database is down, and the
   unique event id makes the retries safe.
4. Do not restart the API in a loop for a database problem: liveness (`/health`) stays green on purpose.

## 5. Deploy and rollback

- Migrations are forward-only and versioned (`database/migrations`, run by the `migrate` service before the API starts).
  Write them so the previous API version still works with the new schema (add columns/tables first, remove in a later
  release); then rolling back the API never needs a schema rollback.
- Rollback = redeploy the previous image tag. Only run a `.down.sql` with a fresh backup, a reviewed plan and approval.
- After a deploy: `/ready` green on every instance, 5xx rate flat, query A shows `APPLIED` webhooks.

## 6. Payment webhooks rejected

- `REJECTED_SIGNATURE` for every event: the signing secret changed. Stripe: copy the endpoint's current `whsec_...` into
  `STRIPE_WEBHOOK_SECRET` and restart. During a rotation Stripe signs with both secrets (several `v1=`) and the API accepts
  either, so update the secret before Stripe stops using the old one.
- `REJECTED_REPLAY`: the signature is older than 5 minutes. Check the server clock (NTP) first.
- `REJECTED_UNKNOWN`: the event refers to a payment or refund this system does not know (wrong environment pointing at this
  endpoint, or a test event). Amount mismatches are also recorded in `financial_audit_logs` (`*.webhook.amount_mismatch`)
  and are never booked: investigate with finance before doing anything.
- Missed events: the PSP retries for days; after the cause is fixed they apply automatically.

## 7. Money that needs a human

- **Refund stuck in `PROCESSING`** (query B): look it up in the PSP dashboard by the refund id in
  `refund_transactions.psp_reference`. If the PSP shows it succeeded or failed, the webhook was lost: re-send that event
  from the PSP dashboard (do not edit the database). For PromptPay, Stripe may be waiting for the customer's bank account.
- **Refund failed** (`refund.psp_failed` in the audit log): the request is back to `APPROVED`. After the cause is fixed,
  staff with `refund.approve` retry it with `POST /api/v1/portal/refunds/{id}/execute` (new attempt, new idempotency key).
  In the app: Admin console → Operations alerts → "คืนเงินอีกครั้ง" on the row (asks for confirmation). Each retry is audited
  with the person who triggered it (`financial_audit_logs.action = 'refund.execute.requested'`); a retry for one's own
  booking is refused (403), so another officer must do it.
- **Late payment** (query C): the customer paid after the hold expired; the booking is not revived. Staff refund it.

## 8. Secrets

`JWT_SECRET`, `MYSQL_DSN`, `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, `MOCK_PSP_SECRET` come from the environment
(secret manager in staging/production), never from git. Rotating `JWT_SECRET` signs everyone out. Stripe keys: test keys
only outside production; the API refuses to start with a live key outside production or a test key in production.
