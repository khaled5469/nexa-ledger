# NexaLedger
Offline-first Android business management and wholesale accounting development preview. See [status and roadmap](docs/STATUS.md).

Install Flutter, run `flutter pub get`, `flutter analyze lib`, and `flutter test`. CI creates the Android platform scaffold and builds a development APK. Use sample data only; verified v2/v3/v4/v5/v6/v7/v8 backup restore is in development; production security remains incomplete.

The company home shows posted cash, month's sales and profit/loss to date, receivables, payables and inventory book value. Stock count and out-of-stock count reflect the current product records. The overview refreshes when you return from a module; search by name/SKU, contact/phone, or posted document/date/party. Search is local and never changes underlying records.

Opening balances: create your product/customer/supplier master records first, then enter a single verified opening batch before any document is posted. Opening cash, party balances and exact total inventory carrying values offset owner equity, not current revenue/expense. Opening cash is shown separately from operating cash movement. Opening setup is locked after the first posting; this is not an importer for historical transactions or a statutory closing process.

Customer and supplier statements: review actual receipts/payments before posting. Reverse mistaken or reversed settlements with a mandatory reason, keeping the original and exact opposite journal. The outstanding amount is restored, stock and operating result are unchanged. This does not transfer money.

Full trade corrections: reverse an incorrect posted sale or purchase only when every affected product has had no later stock posting and a credit correction leaves nonnegative outstanding. Original lines, exact cost and journal remain linked; the correction posts opposite journals and restores carrying value. This is not an invoice allocation, partial return or funds transfer. Reversed sales cannot be shared as active invoices.

Invoice review: open a posted, unreversed sale and review the exact quantity, unit-price and posted-total reconciliation before asking Android to share the PDF. Local date and UTC offset are shown. Multi-page A4 invoices repeat the table heading and carry a page number and development disclaimer. Names/SKUs come from current master records; posted amounts do not change. Receipts are not allocated to individual invoices, so no invoice-specific amount due is claimed. The PDF excludes stock costs, phone numbers and other records. The offline DejaVu fonts are included with their license.
The bundled font covers Latin and many other scripts, but not every language; unsupported name/SKU characters stop PDF creation rather than producing an incomplete document. The on-screen invoice still shows the locally saved text.
