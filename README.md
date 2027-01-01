# NexaLedger
Offline-first Android business management and wholesale accounting development preview. See [status and roadmap](docs/STATUS.md).

Install Flutter, run `flutter pub get`, `flutter analyze lib`, and `flutter test`. CI creates the Android platform scaffold and builds a development APK. Use sample data only; verified v2/v3/v4/v5/v6/v7 backup restore is in development; production security remains incomplete.

The company home shows posted cash, month's sales and profit/loss to date, receivables, payables and inventory book value. Stock count and out-of-stock count reflect the current product records. The overview refreshes when you return from a module; search by name/SKU, contact/phone, or posted document/date/party. Search is local and never changes underlying records.

Opening balances: create your product/customer/supplier master records first, then enter a single verified opening batch before any document is posted. Opening cash, party balances and exact total inventory carrying values offset owner equity, not current revenue/expense. Opening cash is shown separately from operating cash movement. Opening setup is locked after the first posting; this is not an importer for historical transactions or a statutory closing process.

Customer and supplier statements: review actual receipts/payments before posting. Reverse mistaken or reversed settlements with a mandatory reason, keeping the original and exact opposite journal. The outstanding amount is restored, stock and operating result are unchanged. This does not transfer money.
