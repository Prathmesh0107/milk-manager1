# Milk Manager

Mobile-first web app for a local milk-delivery business (India). React + TypeScript + Vite + Tailwind, Supabase (PostgreSQL + Auth), i18next (English / हिन्दी / मराठी), Render Static Site.

## Features
- **Home:** today's deliveries, stock loaded / delivered / remaining per product, pending work, collections and outstanding balances. Payments recorded here are for daily customers only; monthly customers pay against a bill.
- **Deliveries:** generate the day's list, mark Delivered / Absent / Skip with actual quantities, delivery WhatsApp message.
- **Customers** (register and monthly ledger), **Products** (loose milk in ml/L and packets), **Stock**.
- **Reports:** monthly customer-wise and product-wise consumption; per-customer calendar, date-wise ledger and Khata.
- **Billing** (monthly customers): actual (delivered quantity x rate saved on the delivery) or fixed fee. The current month is an estimate; completed months can be billed once; bills are frozen.
- **Payments:** full or partial, no overpayment, reversal with a reason.
- **WhatsApp:** manual. Opening WhatsApp never marks a message as sent. Demo customers on their demo number get a preview only.

## Setup
1. Node 22.18+, then `npm ci`.
2. In the Supabase SQL Editor run, in this order, only the files **not already applied**: `001_schema_and_rls`, `002_demo_batches`, `003_monthly_billing`, `004_stage5_hardening`, `005_packet_only_demo_seed`.
3. Copy `.env.example` to `.env` and set `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` (publishable/anon key only, never service-role).
4. `npm run dev`, sign up, complete onboarding.

To see what is already applied (true = applied):
```sql
select to_regclass('public.businesses') is not null as m001,
       to_regclass('public.demo_batches') is not null as m002,
       to_regclass('public.payment_reversals') is not null as m003,
       exists(select 1 from pg_trigger where tgname='t_cust_fee') as m004,
       exists(select 1 from pg_trigger where tgname='t_zz_demo') as m005;
```

### Adding a worker
Create the user under Supabase Authentication, then:
```sql
insert into business_members(business_id,user_id,full_name,role)
select '<business id>', id, 'Worker', 'worker' from auth.users where email = '<worker email>';
```

## Demo data (More → Demo data, owner only)
9 fictional customers (test numbers `+91 99999000NN`), 3 packet products (Cow 500 ml ₹30, Buffalo 500 ml ₹40, Cow 1 L ₹58), last month plus this month to date, stock, paid / part-paid / unpaid bills, one monthly customer (Rajesh) left unbilled to generate live, one paused customer.

- "Today" is the day you load it, so load it on the day of the demonstration.
- Loading twice does nothing. To refresh, Remove and Load again.
- An older demo batch is not replaced automatically: run 005, Remove, then Load.
- Anything recorded against a demo customer (payment, bill, delivery) is demo data and is removed with it. **Never turn a demo customer into a real one.**
- Removal refuses, deleting nothing, if a real record points at a demo record (for example a real customer with a demo product, or records created on demo customers before 005). Investigate; do not force it.

## Testing
- `npm run test:logic` : logic and static checks (Node).
- `npm test` : React component tests (Vitest).
- `npx tsc --noEmit` and `npm run build`.
- `npm run test:sql` : migrations 001-005 and behaviour checks on a local PostgreSQL with a Supabase shim (Linux, root).

## Deploy (Render)
New → Blueprint (`render.yaml`): `npm ci && npm run build`, publish `dist`, SPA rewrite, `NODE_VERSION=22`. Set the two `VITE_` variables in Render.

### Routing note (iPhone Safari / direct links)
The app uses `HashRouter`, so in-app routes are written after `#` (for example `/#/deliveries`). This prevents the static host from returning a 404 when Safari reloads or restores an app route. The Render `/*` → `/index.html` rewrite is retained as an additional fallback for legacy path URLs and future BrowserRouter use. If the Render service was created manually rather than from this Blueprint, confirm the rewrite is also present in the service dashboard.

## Remaining limitations
- Not verified against a live Supabase project by this repository's tests.
- Workers are limited in the UI and cannot run owner/manager functions, but database read policies let any active member read customers, bills and payments through the API.
- Database rules do not stop a signed-in member from setting `demo_batch_id` on rows they can already write.
- No staff invitation screen, CSV export, or stock carry-over between days.
- Dashboard outstanding balance loads all daily-customer delivery items (slow at large scale).
- Demo WhatsApp history rows are written by the browser.
