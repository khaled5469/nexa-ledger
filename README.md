# NexaLedger
Offline-first Android business management and wholesale accounting development preview. See [status and roadmap](docs/STATUS.md).

Install Flutter, run `flutter pub get`, `flutter analyze lib`, and `flutter test`. CI creates the Android platform scaffold and builds a development APK. Use sample data only; verified v2/v3/v4/v5 backup restore is in development; production security remains incomplete.

The company home shows posted cash, month's sales and profit/loss to date, receivables, payables and inventory book value. Stock count and out-of-stock count reflect the current product records. The overview refreshes when you return from a module; search by name/SKU, contact/phone, or posted document/date/party. Search is local and never changes underlying records.
