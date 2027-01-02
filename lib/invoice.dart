import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'workspace_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'ios_share_origin.dart';
import 'agriculture_demo.dart';
import 'package:sqflite/sqflite.dart';

import 'ledger.dart';
import 'report_data.dart';

class InvoiceLine {
  const InvoiceLine(this.sku, this.name, this.qty, this.price);
  final String sku, name;
  final int qty, price;
  BigInt get amount => BigInt.from(qty) * BigInt.from(price);
  List<Object> get snapshot => [sku, name, qty, price];
}

/// A read-only view of one actual posted trade. No private phone numbers,
/// unrelated inventory balances or ledger records enter the document.
class InvoiceSnapshot {
  InvoiceSnapshot({
    required this.id,
    this.sale = true,
    this.partyId,
    required this.company,
    required this.customer,
    required this.created,
    required this.credit,
    required this.total,
    required List<InvoiceLine> lines,
  }) : lines = List.unmodifiable(lines);
  final int id;
  final bool sale;
  final int? partyId;
  final String company, customer;
  String get party => customer;
  final DateTime created;
  final bool credit;
  final BigInt total;
  final List<InvoiceLine> lines;
  String get reference =>
      '${sale ? "NL" : "NL-P"}-${id.toString().padLeft(6, '0')}';
  String get title => sale ? 'Sales invoice' : 'Purchase record';
  String get heading => sale ? 'SALES INVOICE' : 'PURCHASE RECORD';
  String get partyLabel => sale ? 'Bill to' : 'Supplier';
  String get disclaimer => sale ? invoiceDisclaimer : purchaseDisclaimer;
  String get nameNote => sale ? invoiceNameNote : purchaseNameNote;
  String get settlementNote => sale
      ? 'Receipts are tracked at customer level; no invoice-specific outstanding is shown.'
      : 'Payments are tracked at supplier level; no purchase-specific outstanding is shown.';
  String get fingerprint => jsonEncode([
        id,
        sale,
        partyId,
        company,
        customer,
        created.toUtc().toIso8601String(),
        credit,
        total.toString(),
        lines.map((l) => l.snapshot).toList(),
      ]);
  String get postedAt => invoiceLocalDate(created);
  String get terms =>
      '${credit ? "Credit" : "Cash"} ${sale ? "sale" : "purchase"}';
}

String invoiceLocalDate(DateTime date) {
  final local = date.toLocal(), offset = local.timeZoneOffset;
  String pad(int n) => n.toString().padLeft(2, '0');
  final minutes = offset.inMinutes.abs();
  return '${pad(local.day)}/${pad(local.month)}/${local.year} '
      '${pad(local.hour)}:${pad(local.minute)} UTC${offset.isNegative ? '-' : '+'}${pad(minutes ~/ 60)}:${pad(minutes % 60)}';
}

String _invoiceText(Object? v, String label) {
  if (v is! String ||
      v.trim().isEmpty ||
      v.length > 500 ||
      v.runes.any(
        (c) =>
            c < 32 ||
            (c >= 127 && c <= 159) ||
            (c >= 0x202a && c <= 0x202e) ||
            (c >= 0x2066 && c <= 0x2069),
      )) {
    throw StateError('$label needs review before creating the PDF.');
  }
  return v;
}

Future<InvoiceSnapshot> loadInvoice(Database db, int id) =>
    _loadTradeReview(db, id, sale: true);
Future<InvoiceSnapshot> loadPurchaseRecord(Database db, int id) =>
    _loadTradeReview(db, id, sale: false);

Future<InvoiceSnapshot> _loadTradeReview(
  Database db,
  int id, {
  required bool sale,
}) =>
    db.transaction((tx) async {
      final kind = sale ? 'sale' : 'purchase',
          partyKind = sale ? 'customer' : 'supplier',
          label = sale ? 'Invoice' : 'Purchase record';
      if (id <= 0) throw StateError('Invalid $kind reference.');
      final docs = await tx.query(
        'documents',
        where: 'id=? AND kind=?',
        whereArgs: [id, kind],
      );
      if (docs.length != 1) throw StateError('Posted $kind not found.');
      if ((await tx.query(
        'trade_reversals',
        where: 'original_id=?',
        whereArgs: [id],
      ))
          .isNotEmpty)
        throw StateError(
          'This $kind was reversed. An active ${sale ? "invoice" : "purchase record"} cannot be shared.',
        );
      final doc = docs.single, credit = doc['credit'], amount = doc['total'];
      final created = DateTime.tryParse(doc['created']?.toString() ?? '');
      if (created == null ||
          ![0, 1].contains(credit) ||
          amount is! int ||
          amount <= 0 ||
          amount > 9000000000000000)
        throw StateError('Posted $kind needs review.');
      final companies =
          await tx.query('company', columns: ['name'], where: 'id=1');
      if (companies.length != 1) throw StateError('Set up your company first.');
      final companyName = _invoiceText(companies.single['name'], 'Company name');
      final company = isAgricultureDemo(db) ? 'DEMO - $companyName' : companyName;
      var customer = sale ? 'Cash customer' : 'Unnamed cash supplier';
      if (doc['party_id'] != null) {
        final parties = await tx.query(
          'parties',
          columns: ['name'],
          where: "id=? AND kind=?",
          whereArgs: [doc['party_id'], partyKind],
        );
        if (parties.length != 1)
          throw StateError(
              '${sale ? "Customer" : "Supplier"} record is missing.');
        customer = _invoiceText(
          parties.single['name'],
          sale ? 'Customer name' : 'Supplier name',
        );
      } else if (credit == 1) {
        throw StateError('Credit $partyKind is missing.');
      }
      // LEFT JOIN prevents a damaged product reference from hiding an item.
      final rows = await tx.rawQuery(
        'SELECT l.qty,l.unit_price,l.cost,p.name,p.sku FROM document_lines l LEFT JOIN products p ON p.id=l.product_id WHERE l.document_id=? ORDER BY l.id LIMIT 1001',
        [id],
      );
      if (rows.isEmpty || rows.length > 1000)
        throw StateError('$label lines are missing or exceed the limit.');
      final lines = <InvoiceLine>[];
      var total = BigInt.zero, costTotal = BigInt.zero;
      for (final r in rows) {
        final qty = r['qty'], price = r['unit_price'], cost = r['cost'];
        if (qty is! int ||
            qty <= 0 ||
            qty > 1000000 ||
            price is! int ||
            price <= 0 ||
            price > 999999999 ||
            cost is! int ||
            cost < 0 ||
            cost > 9000000000000000)
          throw StateError('$label quantities or prices do not reconcile.');
        final line = InvoiceLine(
          _invoiceText(r['sku'], 'Product SKU'),
          _invoiceText(r['name'], 'Product name'),
          qty,
          price,
        );
        if (!sale && BigInt.from(cost) != line.amount)
          throw StateError("Purchase line cost does not match posted amount.");
        lines.add(line);
        total += line.amount;
        costTotal += BigInt.from(cost);
      }
      if (total != BigInt.from(amount))
        throw StateError('$label line totals do not match the posted $kind.');
      final journal = await tx.query(
        'journal',
        columns: ['account', 'debit', 'credit'],
        where: 'document_id=?',
        whereArgs: [id],
      );
      if (!exactJournal(
          journal, tradeJournal(sale, credit == 1, total, costTotal)))
        throw StateError('Posted $kind journal does not reconcile.');
      return InvoiceSnapshot(
        id: id,
        sale: sale,
        partyId: doc['party_id'] as int?,
        company: company,
        customer: customer,
        created: created,
        credit: credit == 1,
        total: total,
        lines: lines,
      );
    }, exclusive: false);

const invoiceDisclaimer =
    'Development preview. Not an SST tax invoice or validated MyInvois e-Invoice.';
const invoiceNameNote =
    'Names and SKUs reflect current local master records. Amounts reflect the posted sale.';
const purchaseDisclaimer =
    'Internal purchase record only. Not a supplier-issued invoice or validated tax/e-Invoice.';
const purchaseNameNote =
    'Names and SKUs reflect current local master records. Amounts reflect the posted purchase. No payment is initiated.';
const _navy = PdfColor.fromInt(0xff17465b);
const _muted = PdfColor.fromInt(0xff536976);
const _line = PdfColor.fromInt(0xffd2dce1);

Future<Uint8List> buildInvoicePdf(
  InvoiceSnapshot invoice, {
  Future<ByteData> Function(String)? fontLoader,
}) async {
  final load = fontLoader ?? rootBundle.load;
  final regularData = await load('assets/fonts/DejaVuSans.ttf');
  final boldData = await load('assets/fonts/DejaVuSans-Bold.ttf');
  // Fail closed instead of replacing unsupported name/SKU characters with
  // missing-glyph boxes. Review remains available for every valid text name.
  final regularMap = TtfParser(regularData).charToGlyphIndexMap;
  final boldMap = TtfParser(boldData).charToGlyphIndexMap;
  bool supported(String value, Map<int, int> map) =>
      value.runes.every((c) => (map[c] ?? 0) > 0);
  if (!supported(invoice.company, boldMap) ||
      !supported(invoice.customer, boldMap) ||
      invoice.lines.any(
        (l) => !supported(l.sku, regularMap) || !supported(l.name, regularMap),
      )) {
    throw StateError(
      'The offline PDF font cannot represent every name or SKU character. No PDF was shared.',
    );
  }
  final regular = pw.Font.ttf(regularData), bold = pw.Font.ttf(boldData);
  final pdf = pw.Document(
    title: '${invoice.title} ${invoice.reference}',
    author: invoice.company,
  );
  final total = reportMoney(invoice.total);
  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(34, 30, 34, 34),
      maxPages: 250,
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      header: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Text(
                  invoice.company,
                  style: pw.TextStyle(
                    fontSize: 19,
                    fontWeight: pw.FontWeight.bold,
                    color: _navy,
                  ),
                ),
              ),
              pw.SizedBox(width: 16),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    invoice.heading,
                    style: pw.TextStyle(
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                      color: _navy,
                    ),
                  ),
                  pw.Text(
                    invoice.reference,
                    style: const pw.TextStyle(fontSize: 11, color: _muted),
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Divider(color: _line),
          pw.SizedBox(height: 8),
        ],
      ),
      footer: (context) => pw.Column(
        children: [
          pw.Divider(color: _line),
          pw.Row(
            children: [
              pw.Expanded(
                child: pw.Text(
                  invoice.disclaimer,
                  style: const pw.TextStyle(fontSize: 8, color: _muted),
                ),
              ),
              pw.Text(
                'Page ${context.pageNumber} / ${context.pagesCount}',
                style: const pw.TextStyle(fontSize: 8, color: _muted),
              ),
            ],
          ),
        ],
      ),
      build: (_) => [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    invoice.partyLabel.toUpperCase(),
                    style: const pw.TextStyle(fontSize: 9, color: _muted),
                  ),
                  pw.Text(
                    invoice.customer,
                    style: pw.TextStyle(
                      fontSize: 12,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(width: 14),
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'POSTED',
                    style: const pw.TextStyle(fontSize: 9, color: _muted),
                  ),
                  pw.Text(
                    invoice.postedAt,
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                  pw.Text(
                    invoice.terms,
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 18),
        pw.TableHelper.fromTextArray(
          headers: ['SKU / Product', 'Qty', 'Unit price (MYR)', 'Amount (MYR)'],
          data: invoice.lines
              .map(
                (r) => [
                  '${r.sku}\n${r.name}',
                  r.qty.toString(),
                  money(r.price),
                  reportMoney(r.amount),
                ],
              )
              .toList(),
          columnWidths: {
            0: const pw.FlexColumnWidth(3),
            1: const pw.FlexColumnWidth(.6),
            2: const pw.FlexColumnWidth(1.5),
            3: const pw.FlexColumnWidth(1.7),
          },
          headerStyle: pw.TextStyle(
            color: PdfColors.white,
            fontSize: 9,
            fontWeight: pw.FontWeight.bold,
          ),
          headerDecoration: const pw.BoxDecoration(color: _navy),
          cellStyle: const pw.TextStyle(fontSize: 9),
          cellAlignments: {
            0: pw.Alignment.centerLeft,
            1: pw.Alignment.centerRight,
            2: pw.Alignment.centerRight,
            3: pw.Alignment.centerRight,
          },
          cellPadding: const pw.EdgeInsets.symmetric(
            horizontal: 6,
            vertical: 7,
          ),
          border: pw.TableBorder(
            horizontalInside: const pw.BorderSide(color: _line, width: .5),
          ),
        ),
        pw.SizedBox(height: 16),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Container(
            color: _navy,
            padding: const pw.EdgeInsets.all(12),
            child: pw.Row(
              mainAxisSize: pw.MainAxisSize.min,
              children: [
                pw.Text(
                  'POSTED TOTAL',
                  style: const pw.TextStyle(
                    fontSize: 10,
                    color: PdfColors.white,
                  ),
                ),
                pw.SizedBox(width: 14),
                pw.Text(
                  total,
                  style: pw.TextStyle(
                    fontSize: 18,
                    color: PdfColors.white,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
        pw.SizedBox(height: 12),
        pw.Text(
          invoice.nameNote,
          style: const pw.TextStyle(fontSize: 8, color: _muted),
        ),
        if (invoice.credit)
          pw.Text(
            invoice.settlementNote,
            style: const pw.TextStyle(fontSize: 8, color: _muted),
          ),
      ],
    ),
  );
  return pdf.save();
}

Future<void> shareInvoice(Database db, InvoiceSnapshot reviewed) async {
  if (!reviewed.sale) throw StateError('Review a sales invoice first.');
  await shareTradeDocument(db, reviewed);
}

Future<void> sharePurchaseRecord(Database db, InvoiceSnapshot reviewed) async {
  if (reviewed.sale) throw StateError('Review a purchase record first.');
  await shareTradeDocument(db, reviewed);
}

/// Revalidate the exact shown record both before and after rendering the PDF.
/// The injected callbacks allow local tests to prove no sharing on stale data.
Future<void> shareTradeDocument(
  Database db,
  InvoiceSnapshot reviewed, {
  Future<Uint8List> Function(InvoiceSnapshot)? pdfBuilder,
  Future<void> Function(Uint8List, String, String)? shareBytes,
  Rect? sharePositionOrigin,
}) async {
  Future<InvoiceSnapshot> read() => reviewed.sale
      ? loadInvoice(db, reviewed.id)
      : loadPurchaseRecord(db, reviewed.id);
  final stale =
      '${reviewed.title} details changed. Review the current ${reviewed.sale ? "sale" : "purchase"} again.';
  final current = await read();
  if (current.fingerprint != reviewed.fingerprint) throw StateError(stale);
  final bytes = await (pdfBuilder ?? buildInvoicePdf)(current);
  final latest = await read();
  if (latest.fingerprint != reviewed.fingerprint) throw StateError(stale);
  final name = '${latest.reference}.pdf',
      subject = 'NexaLedger ${latest.title.toLowerCase()} ${latest.reference}';
  if (shareBytes != null) {
    await shareBytes(bytes, name, subject);
    return;
  }
  // OS share sheet is opened only following the user's explicit tap.
  await Share.shareXFiles(
    [XFile.fromData(bytes, mimeType: 'application/pdf', name: name)],
    fileNameOverrides: [name],
    subject: subject,
    sharePositionOrigin: sharePositionOrigin,
  );
}

typedef InvoiceShare = Future<void> Function(Database, InvoiceSnapshot);

class InvoicePage extends StatefulWidget {
  const InvoicePage({
    super.key,
    required this.db,
    required this.id,
    this.sale = true,
    this.onShare,
  });
  final Database db;
  final int id;
  final bool sale;
  final InvoiceShare? onShare;
  @override
  State<InvoicePage> createState() => _InvoicePageState();
}

class _InvoicePageState extends State<InvoicePage> {
  late Future<(InvoiceSnapshot?, String?)> data;
  Future<(InvoiceSnapshot?, String?)> readView() async {
    try {
      return (
        await (widget.sale
            ? loadInvoice(widget.db, widget.id)
            : loadPurchaseRecord(widget.db, widget.id)),
        null,
      );
    } on StateError catch (e) {
      return (null, e.message);
    } catch (_) {
      return (
        null,
        widget.sale ? 'Invoice unavailable.' : 'Purchase record unavailable.',
      );
    }
  }

  bool busy = false;
  @override
  void initState() {
    super.initState();
    data = readView();
  }

  void refresh() {
    if (mounted)
      setState(() {
        data = readView();
      });
  }

  Future<void> share(InvoiceSnapshot invoice) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final custom = widget.onShare;
      if (custom != null) {
        await custom(widget.db, invoice);
      } else {
        await shareTradeDocument(widget.db, invoice,
            sharePositionOrigin: nexaShareOrigin(context));
      }
    } on StateError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
        refresh();
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not prepare the PDF. Nothing was shared.'),
          ),
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        floatingActionButton:nexaWorkspaceMenu(context,WorkspaceSection.sales,enabled:!busy),
        appBar: AppBar(
          title:
              Text(widget.sale ? 'Review invoice' : 'Review purchase record'),
        ),
        body: FutureBuilder<(InvoiceSnapshot?, String?)>(
          future: data,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done)
              return const Center(child: CircularProgressIndicator());
            if (snapshot.data?.$1 == null)
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        snapshot.data?.$2 ??
                            (widget.sale
                                ? 'Invoice unavailable.'
                                : 'Purchase record unavailable.'),
                      ),
                      OutlinedButton(
                        onPressed: refresh,
                        child: Text(
                          widget.sale
                              ? 'Refresh invoice'
                              : 'Refresh purchase record',
                        ),
                      ),
                    ],
                  ),
                ),
              );
            final i = snapshot.data!.$1!;
            return ListView(
              padding: nexaPagePadding(context),
              children: [
                Text(i.company, style: Theme.of(context).textTheme.titleLarge),
                Text(i.title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(i.postedAt,
                    style: Theme.of(context).textTheme.titleMedium),
                Text('Reference ${i.reference}'),
                Text(i.terms),
                const SizedBox(height: 12),
                Text(i.partyLabel),
                Text(i.customer,
                    style: Theme.of(context).textTheme.titleMedium),
                const Divider(),
                for (final l in i.lines)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          l.name,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(l.sku),
                        Text('${l.qty} × ${money(l.price)}'),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            reportMoney(l.amount),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                const Divider(),
                Text(
                  'Posted total: ${reportMoney(i.total)}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                Text(i.disclaimer),
                Text(i.nameNote),
                if (i.credit) Text(i.settlementNote),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: busy ? null : () => share(i),
                  child: Text(
                    busy
                        ? 'Preparing PDF…'
                        : widget.sale
                            ? 'Share PDF invoice'
                            : 'Share purchase PDF',
                  ),
                ),
                OutlinedButton(
                  onPressed: busy ? null : refresh,
                  child: Text(
                    widget.sale ? 'Refresh invoice' : 'Refresh purchase record',
                  ),
                ),
              ],
            );
          },
        ),
      );
}
