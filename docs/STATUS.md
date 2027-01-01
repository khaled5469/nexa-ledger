# NexaLedger development preview

Offline-first Android Flutter and SQLite application for wholesale business. Use synthetic data only; it is not a production-ready accounting system.

## Implemented
- Local single-company setup in MYR. Optional app passphrase lock with salted PBKDF2, startup lock and auto-lock after backgrounding for 30 seconds. This is UI access control, not encryption; exported backups remain sensitive.
- Product/SKU, customer and supplier records.
- Cash/credit sales and purchases, stock-on-hand and moving-average stock value.
- Double-entry journals, customer/supplier statements and settlements.
- Cash movement corrections retain both original and linked opposite entries with mandatory reason; duplicate corrections are rejected.
- Owner contributions, owner withdrawals and operating expenses; reports distinguish drawings from expenses.
- All-time trial balance, gross profit, operating result before tax, balance sheet preview.
- PDF sales invoice sharing (not statutory e-Invoices), consistent local SQLite snapshot export and verified v2/v3/v4 restore, with private pre-restore backup and atomic replacement.
- Additive schema v4 migration preserves v2/v3 data; SQLite integration tests cover posting, rollback, settlement bounds and migration.

## Remaining work
- Device validation of backup migration and restore and app-lock lifecycle; database encryption/security, safe trade and settlement correction/reversal workflow, period filters and opening balances.
- Purchasing workflows, stock counts/adjustments, dashboard and search, and real device testing.
- Malaysian tax and e-invoicing compliance requires independent validation before business use. No production security or statutory reporting claims.

Build via Actions → Android development APK. Download the artifact ZIP and extract app-release.apk. Optimized development build remains test-only. Public APKs are signed separately for consistent future upgrades.
