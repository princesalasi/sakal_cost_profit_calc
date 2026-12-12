# Sakal cost & profit calculator – notes for Claude Code

Single-page calculator for **Sakal Snacks** plantain chips (owner: Prince). Live: https://princesalasi.github.io/sakal_cost_profit_calc/
Sister project: the shared stock app in `princesalasi/sakal_stocks` (read its CLAUDE.md for the owner's preferences and design rules).

- No build step: `index.html` = whole app (vanilla JS, SVG charts). `sw.js` + `manifest.webmanifest` make it work offline – **bump `VERSION` in `sw.js` on every change**.
- Tabs: Calculator, History, Trends. History and Trends filter by all time / year / month / week / custom dates (year = the batch date's year).
- **Storage (Dec 2026):** batches live in the stock app's Supabase project (`config.js`, same public key) in `sakal.cost_batches`, created by `supabase-setup.sql` (owner runs it once in the SQL editor). Functions `calc_get`, `calc_save`, `calc_delete` – admins only; delete is a soft delete. Login = type the stock-app name + PIN (`calc_login`, no name list), admins only; a device stays logged in (session renewed for a year on each `calc_get`); wrong name and wrong PIN give the same message. The phone keeps a copy in localStorage and queues changes offline (`sakal.calc.pending.v1`), uploads when back online, polls every 60 s. First login on a phone uploads its existing local batches. CSV export/import still works (also reads the old wide CSV format).
- Inputs: plantain cost, oil containers × price, gas cylinders × price, packaging per pack, box price, transport, boxes produced, packs per box (48), selling price per box (200 GHS). Default batch number = YY + ISO week (e.g. 2644); same-week duplicates get -2, -3.
- Owner decided: no extra costs (labour, rent …) for now; no sales split (wholesale/retail removed).
