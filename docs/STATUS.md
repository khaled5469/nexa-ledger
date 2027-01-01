# NexaLedger development preview

Offline-first Android Flutter and SQLite application for wholesale business. Use synthetic data only; it is not a production-ready accounting system.

## Implemented
- Local single-company setup in MYR. Optional app passphrase lock with salted PBKDF2, startup lock and auto-lock after backgrounding for 30 seconds. This is UI access control, not encryption; exported backups remain sensitive.
- Company name, product/SKU/selling price, customer and supplier master editing with validation, stale/duplicate guards and stable IDs. Existing stock value and posted financial quantities/prices remain unchanged; historical invoice labels reflect current master records.
- Modern light/dark theme, grouped Home navigation and detailed product catalogue/editor with optional category, brand, barcode, stock unit label, description and reorder level; validated exact duplicates, stock/search filters and atomic metadata backup restore.
- Cash/credit sales and purchases, stock-on-hand and moving-average stock value. Physical count adjustments have an audited before/after quantity and valuation, confirmed gain/loss journal and mandatory reason.
- Double-entry journals, customer/supplier statements and settlements.
- Customer/supplier receipt and payment corrections restore outstanding amounts without changing stock or revenue; original records and reason-linked opposite journals remain. Cash movement corrections retain both original and linked opposite entries with mandatory reason; duplicate corrections are rejected.
- Audited full sale/purchase corrections preserve original stock cost, guard against subsequent stock activity and negative party balances, and post opposite journals.
- One-time initial cash, receivables/payables and exact inventory value against opening equity; no synthetic sales or purchases.
- Owner contributions, owner withdrawals and operating expenses; reports distinguish drawings from expenses.
- All-time, this-month, this-year and custom-date reports; period profit and loss/cash changes remain distinct from cumulative trial balance and balance sheet. Exact integer sen, local date boundaries.
- Reviewed, reconciled multi-page PDF sales invoice and internal purchase record sharing (not statutory e-Invoices or supplier-issued invoices), consistent local SQLite snapshot export and verified v2/v3/v4/v5/v6/v7/v8/v9 restore, with private pre-restore backup and atomic replacement.
- Additive schema v9 migration preserves v2/v3/v4/v5/v6/v7/v8 data; SQLite integration tests cover posting, rollback, settlement bounds and migration.

## Remaining work
- Device validation of backup migration and restore and app-lock lifecycle; database encryption/security, partial returns and credit-note workflow, broader historical import and period closing.
- Purchasing workflow refinements and real device testing.
- Malaysian tax and e-invoicing compliance requires independent validation before business use. No production security or statutory reporting claims.

Build via Actions → Android development APK. Download the artifact ZIP and extract app-release.apk. Optimized development build remains test-only. Public APKs are signed separately for consistent future upgrades.
