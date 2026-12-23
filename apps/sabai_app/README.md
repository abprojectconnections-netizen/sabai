# sabai_app — Sabai Travel Super App (Flutter)

Flutter port of `apps/web-prototype`, using the **same REST contract** (`backend/docs/openapi.yaml`) and the same safety rules:
the client never computes money (amounts are server strings, display only), checkout uses stable `Idempotency-Key`s, refunds are
requests the server decides, and the wallet is refund-credit only.

## Layout (feature-first)
```
lib/
  main.dart                      entry: config -> repository -> app (invalid config shows ConfigErrorApp)
  src/
    app.dart                     MaterialApp + Provider
    core/    config/ errors/ theme/ util/ widgets/ (shared design system)
    data/    models/ repositories/ (AppRepository, MockRepository, HttpRepository)
    state/   AppState (ChangeNotifier)
    features/ auth catalog booking wallet shell config
test/        unit (config, format, models, http repository with MockClient) + widget flow
```

## Design system and menus
Colours, radii and type follow the design tokens of `apps/web-prototype`. Screens import `core/widgets/sabai_ui.dart` and use its
widgets instead of styling their own:
- **Pages**: `ContentWidth` (900 px lists, `.form` 600 px), `SectionTitle`, `BottomActions`, `ModuleTabBar`.
- **Records**: `RecordCard` + `StatusChip` (colour from `statusTone()`) + `CardActions`. Main action filled, others outlined, destructive ones red.
- **States**: `LoadingState`, `EmptyState`, `ErrorState` (with retry). **Dialogs**: `confirmDialog`, `reasonDialog`.
- **Main menu**: one list, `_tabs` in `features/shell/home_shell.dart`; bottom bar on phones, side rail from 840 px.
- **Module menu**: one list, `_menu()` in `features/profile/profile_screen.dart`, in three sections; an entry shows only with the matching permission.

`test/core/design_system_test.dart` checks contrast and button size; `test/features/navigation_test.dart` opens every module per role at 320 px, light and dark.

## Run
Platform folders are not committed. Generate them once:
```
cd apps/sabai_app && flutter create --platforms=android,ios,web --project-name sabai_app .
flutter pub get
flutter run                                   # DEV: mock repository
flutter run --dart-define=APP_ENV=beta --dart-define=API_MODE=beta --dart-define=API_BASE_URL=http://10.0.2.2:8080
```
(`10.0.2.2` is the Android emulator's alias for the host; see `backend/docs/run-local.md` to start the API with seed data.)

## Verify
```
flutter analyze && flutter test
```
CI (`.github/workflows/sabai-app.yml`) runs both on every change under `apps/sabai_app/`.

## Status
Ported: configuration (DEV/BETA/PRODUCTION rules), catalogue, sign-in/register, booking + payment (real backend or local mock),
my bookings with refund request, wallet (read-only).
**Not built yet:** real flight inventory and a real payment provider (both simulated, see the flights and sandbox update below). See `apps/web-prototype/docs/05-known-limitations.md` for backend gaps that apply here too.

## Update: trips, profile, settings
- **Trips** use the real `/trips` API (list, detail with days and activities, create, delete, add/remove activity); the mock repository keeps them in memory.
- **Profile** shows the signed-in user and links to the wallet and settings.
- **Settings** are stored on this device only (theme, local reminders). Password change and account deletion are intentionally absent: the backend has no endpoints for them. Language/currency switching is not offered because the app has no localisation yet.

## Update: notifications and reviews
- **Notifications**: bell with unread count in the app bar, list, mark one/all as read (`/notifications`).
- **Reviews**: a confirmed or completed booking can be reviewed once (rating 1-5, optional text, optional tags via the central tagging API `/content/REVIEW/{id}/tags`); "my reviews" lists and deletes them. The reviews API does not verify that a subject exists, so the app only offers the user's own bookings.

## Update: community, coupons, help
- **Community** (tab "ชุมชน", sign-in required): posts show immediately (no pre-moderation); you can tag your own post (central tag system, type `COMMUNITY_POST`), delete it, and report other posts. A reported post disappears for the reporter. There is no staff moderation tool yet, so reports are only stored.
- **Coupons** (Profile > คูปองของฉัน): save a code and see its state (ACTIVE / EXPIRED / NOT_STARTED / EXHAUSTED / UNAVAILABLE). Display only: the app never sends a coupon with a booking and says so on screen. (The backend booking API itself still accepts `coupon_code`.)
- **Help** (Profile > ช่วยเหลือ): read-only FAQ. It states no refund windows, fees or contact channel because none is defined yet.
- The mock repository ships demo codes `SABAI10` (active) and `OLD10` (expired).

## Update: maps and trip planner
- **Maps**: in a trip, each activity has "open in Google Maps" (a search for its title) and each day with 2+ activities has "view the whole day's route" (the last stop is the destination, up to 9 waypoints, starting from the user's current location). These are deep links opened with `url_launcher`: no API key and no map inside the app. Activities store only a title (no coordinates), so Maps searches by that text and may pick a different place.
- **Planner**: "สร้างแผนจากแม่แบบ" on the Trips tab builds a starter itinerary from fixed templates (a curated 3-day Chiang Mai plan, a generic plan otherwise, 1-7 days) and saves it as an ordinary trip through `/trips`. It is **not AI** and says so on screen; it checks no opening hours, distances or prices. If some activities fail to save, the trip stays and the app reports how many were lost.

## Update: flights and sandbox payments
- **Flights** ("ค้นหาเที่ยวบิน" on the Search tab) are ordinary catalogue products of category `FLIGHT`, listed from `/catalog` and booked through the normal checkout and server-side pricing. The seeded flights are **simulated** (fictional carriers, generated times and prices; see `backend/cmd/seed`). No ticket is issued by anyone. Route and departure time are read from the listing title for filtering (display only; there are no structured flight fields yet).
- **Sandbox payments**: in `dev`/`beta` the checkout shows a SANDBOX notice, and a "simulate failed payment" button asks the server's mock provider for a `CHARGE_FAILED` event (`POST /dev/payments/simulate {outcome: FAILED}`). The booking then stays unpaid and expires on its own; the app says so and offers a retry (which creates a new booking). In `production` the button does not exist, the client refuses the call, and the server route is absent.
- Real flights still need a provider decision first (inventory, pricing, ticketing, refunds).

## Update: staff moderation (phones and desktop)
- Users whose `GET /me` shows both `portal.read` and `support.manage` get "ตรวจสอบรายงานชุมชน (เจ้าหน้าที่)" in Profile. It lists posts with open reports (most reported first); staff can **dismiss** (keep the post) or **remove** it, with an optional note. Both are audited by the server. The menu is only a convenience: the server enforces the permission on every call, and a customer who somehow opens the screen gets 403.
- The layout adapts: one column on phones, and on wide windows (desktop/tablet) a centred column up to 900 px with the actions beside each post. Desktop runners (Windows, web) use the same screens.
- Offline mock: signing in with an address starting `staff@` simulates a moderator with two sample reports.

## Update: admin console (phones and desktop)

Profile → **คอนโซลผู้ดูแล** appears only when `GET /me` reports `user.manage` (System Admin) or `audit.read` (Auditor, CFO). The server still checks every call; the app only hides what you cannot use.

- **Dashboard** (`GET /admin/dashboard`): live counts of users, bookings, payments by status and open work queues. Counts only, no money figures.
- **Users** (`user.manage`): search by e-mail, filter active/suspended, page through the list, open one account and **suspend** (a reason of at least 3 characters is required) or **reactivate** it. You cannot change your own account. Every change is audited by the server and takes effect on the next request.
- **Audit trail** (`audit.read`): read-only, newest first, filter by event name, expand a row to see before/after. System Admin deliberately cannot read it.
- Offline mock: sign in as `admin@…` (System Admin), `auditor@…` (Auditor) or `staff@…` (moderator) to try each role. The mock enforces the same rules (reason required, no self-change, no-op on repeat).
- Not included yet: role approval, work queues (bookings, tickets, disputes), partner approval and system settings.

## Update: staff work queues (phones and desktop)

Profile → **คิวงานเจ้าหน้าที่** appears when `/me` reports `booking.manage`, `support.manage` or `partner.review`; each tab appears only for its own permission (a Booking Officer sees bookings and disputes, not partners).

- **Bookings:** search by booking code, filter by status, confirm or cancel (with an optional note), open a dispute (reason required).
- **Disputes:** start review, then resolve or reject.
- **Partners:** approve or reject applications; suspend and reactivate approved partners.
- Every row shows only the actions the server lists in `next_statuses` (a PAID booking offers none), every change asks for confirmation and is audited by the server, and the list refreshes afterwards (also after a conflict, since the usual cause is a row someone else just moved).
- Offline mock: `staff@…` (all queues) or `officer@…` (bookings and disputes) with the same transition rules as the backend.
- Not included: support tickets (customers cannot open tickets yet), refunds and settlements (finance permissions, separate screens), role approval.

## Update: feature switches (admin console)

Console → **ฟีเจอร์ที่ปิดเปิดได้** appears when `/me` reports `config.manage` (System Admin). It lists the runtime flags from `GET /admin/feature-flags` (`community.posting`, `coupons.claiming`) as switches.

- Turning a flag **off** asks for a reason (at least 3 characters), which the server writes to the audit trail; turning it back on needs none. Repeating the current value changes nothing.
- While a flag is off the server answers `503 FEATURE_DISABLED` for that one action (posting, or claiming a coupon); reading and everything else keeps working. The app shows "ฟีเจอร์นี้ถูกปิดชั่วคราวโดยผู้ดูแลระบบ".
- After every switch the list is reloaded, so it always shows what the server holds, even after a failure.
- Offline mock: sign in as `admin@…`. Auditors and staff do not see the entry.
- Not included: hiding the post box or coupon field when a flag is off (`GET /config/flags` exists for that and is not used by the app yet), and system settings (no setting is read by anything yet).

## Update: support requests (customer and staff)

- **Customer** (signed in): Help → **คำขอความช่วยเหลือของฉัน**. Open a request (subject, category, description), follow the conversation, reply and close it. Staff replies show as "เจ้าหน้าที่" with no name, because the server never reveals who wrote them. At most 5 requests may be open at once. A reply to a request staff marked resolved reopens it; a closed request cannot be answered.
- **Staff** (`support.manage`): Staff queues → **ตั๋วช่วยเหลือ**. Active tickets first (oldest first), closed ones last; open one to read the description, reply, and change the status with the buttons the server allows. The first reply moves an open ticket to in-progress and assigns it to the replier. Closing asks for confirmation because the customer cannot answer afterwards.
- Offline mock: tickets live in the mock repository, so a request opened as `user@…` appears in the queue for `staff@…` after signing in again.
- Not included: linking a request to a booking from the app (the API supports it), notifying the customer when staff reply, and assigning a ticket to a specific colleague.

## Update: date and quantity picker
- The item screen loads `GET /catalog/items/{id}/availability` and shows the next 30 days as chips with the units left; sold-out days are shown and cannot be picked. The first day with stock is preselected.
- Quantity goes from 1 up to the units left that day, and never above 20 (the server's limit per booking line). The unit price for the chosen day is shown for information only: the payable total still comes from the server after the booking is created.
- The remaining count is a snapshot. If the day sells out between picking and paying, the booking answers 409 and the app says so ("ที่ว่างของวันที่เลือกไม่พอแล้ว…"). Coming back to the item screen reloads the calendar.
- The mock repository simulates stock: 7 days from each item's next date, 5 units a day, the third day full, and units are taken when a booking is created.

## Update: PromptPay QR with a real provider
- With a real provider (Stripe sandbox) the booking is still `PENDING_PAYMENT` after checkout. The checkout screen then shows the provider's QR (`qr_flutter`, rendered on the device), the server amount and a countdown to the intent's expiry, and asks the server every 4 s (`GET /bookings/{id}`). Only the server's status moves it on: PAID shows the success view; FAILED or CANCELLED/EXPIRED show a message and allow a new booking. A network error keeps waiting; the "check now" button asks at once.
- Fixed: a booking that came back CANCELLED or EXPIRED was shown as "จองสำเร็จ" (`isPaid` was "not PENDING_PAYMENT"); it now requires PAID / CONFIRMED / COMPLETED.


## Update: finance screens (phones and desktop)
- Profile → **การเงิน** appears for `refund.review` / `refund.approve` / `settlement.*` holders (Refund Officer, Finance Manager, CFO). Auditors, admins and staff do not see it.
- **คำขอคืนเงิน**: queue from `GET /portal/refunds` (default: awaiting approval), the person's approval limit, and only the actions the server computed for them (approve within the limit, reject, pay out again after a PSP failure; never their own refund). Approve/reject ask for confirmation and an audited reason.
- **รอบจ่ายพาร์ตเนอร์**: batches from `GET /portal/settlements` with review → approve → payout; whoever created or reviewed a batch is never offered "approve".
- Offline mock: `refund@…` (Refund Officer, limit ฿5,000) and `finance@…` (Finance Manager: refunds up to ฿50,000 and settlements). Against the real backend use the role accounts from `go run ./cmd/seed -yes -accounts` (backend/docs/run-local.md).

## Update: partner portal (phones and desktop)
- Profile → **ร้านของฉัน** for people who work for a partner (`partner.manage.own` / `settlement.read.own`). The server (`GET /partner/me`) says which partners and what of each: owner = products, bookings and settlements; partner admin = products and bookings; partner finance = settlements. Several partners: a picker at the top.
- Products (price from, next 30 days sold/remaining), paid-or-later bookings (customer first name only), settlement batches with the net amount and payout date.
- Owner and partner admin: tap a product → capacity and price per day; change one future day (never below what is sold; a new price applies to new bookings only). Audited by the server (`partner.availability.updated`).
- Bookings tab (owner, partner admin): a paid booking can be **confirmed** (the customer is notified) or marked **cannot serve** with a reason, which hands it to the Sabai team as a dispute — the partner never moves money; refunds stay in the normal refund flow.
- The owner and partner admins get an in-app notification (`PARTNER_NEW_BOOKING`) when a booking of theirs is paid.
- The bookings tab shows how many paid bookings wait for the partner (`bookings_to_confirm` from `/partner/me`) and has a **รอร้านยืนยัน** filter (`?to_confirm=true`).
- Same screen: **เพิ่มวันขาย** opens a range of days (at most 90; days that exist are left as they are) and a switch per item pauses or resumes selling (paused = hidden from the catalogue, new bookings refused; existing bookings untouched).
- Offline mock: `partner@…` (owner), `partner-admin@…`, `partner-finance@…`. Real backend: `partner@sabai.test`, `partner-admin@sabai.test`, `partner-finance@sabai.test` from `scripts/local.sh seed-accounts` (prints the password).
