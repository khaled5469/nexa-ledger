import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/invoice.dart';
import 'package:nexaledger/ledger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Database db;
  late Ledger ledger;
  late int supplier, product;
  setUp(() async {
    db = await makeTradeDb(inMemoryDatabasePath);
    ledger = Ledger(db);
    await db.insert('company', {'id': 1, 'name': 'Sample Café Trading'});
    supplier = await db.insert('parties', {
      'kind': 'supplier',
      'name': 'Sample José Supplies',
      'phone': 'PRIVATE-SUPPLIER-PHONE',
    });
    product = await db.insert('products', {
      'sku': 'SAMPLE-PR',
      'name': 'Sample materials',
      'price': 999,
    });
  });
  tearDown(() => db.close());
  Future<int> purchase({bool credit = true}) => ledger.trade(
    sale: false,
    credit: credit,
    partyId: credit ? supplier : null,
    lines: [TradeLine(product, 3, 199), TradeLine(product, 2, 299)],
  );

  test('purchase record uses exact acquisition prices, supplier and cash/credit terms, not catalogue prices', () async {
    final id = await purchase();
    final i = await loadPurchaseRecord(db, id);
    expect(i.sale, false);
    expect(i.partyId, supplier);
    expect(i.company, 'Sample Café Trading');
    expect(i.party, 'Sample José Supplies');
    expect(i.credit, true);
    expect(i.reference, 'NL-P-000001');
    expect(i.terms, 'Credit purchase');
    expect(i.total, BigInt.from(1195));
    expect(i.lines.map((l) => l.amount), [BigInt.from(597), BigInt.from(598)]);
    expect(i.disclaimer, contains('Internal purchase record only'));
    expect(i.fingerprint, isNot(contains('PRIVATE-SUPPLIER-PHONE')));
    expect(i.postedAt, contains('UTC'));
    final old = i.fingerprint;
    await db.update(
      'products',
      {'price': 4321},
      where: 'id=?',
      whereArgs: [product],
    );
    expect((await loadPurchaseRecord(db, id)).fingerprint, old);
    final cash = await purchase(credit: false);
    final c = await loadPurchaseRecord(db, cash);
    expect(c.party, 'Unnamed cash supplier');
    expect(c.terms, 'Cash purchase');
    await expectLater(loadInvoice(db, id), throwsStateError);
    final sale = await ledger.trade(
      sale: true,
      credit: false,
      lines: [TradeLine(product, 1, 250)],
    );
    await expectLater(loadPurchaseRecord(db, sale), throwsStateError);
  });
  test('tampered acquisition cost, posted amount, journal and wrong supplier fail closed; reversal blocks share', () async {
    final id = await purchase(), reviewed = await loadPurchaseRecord(db, id);
    final l = (await db.query(
      'document_lines',
      where: 'document_id=?',
      whereArgs: [id],
    )).first;
    await db.update(
      'document_lines',
      {'cost': 598},
      where: 'id=?',
      whereArgs: [l['id']],
    );
    await expectLater(loadPurchaseRecord(db, id), throwsStateError);
    await db.update(
      'document_lines',
      {'cost': l['cost']},
      where: 'id=?',
      whereArgs: [l['id']],
    );
    await db.update(
      'documents',
      {'total': 1196},
      where: 'id=?',
      whereArgs: [id],
    );
    await expectLater(loadPurchaseRecord(db, id), throwsStateError);
    await db.update(
      'documents',
      {'total': 1195},
      where: 'id=?',
      whereArgs: [id],
    );
    final j = (await db.query(
      'journal',
      where: 'document_id=? AND account=?',
      whereArgs: [id, '2000'],
    )).single;
    await db.update(
      'journal',
      {'credit': 1196},
      where: 'id=?',
      whereArgs: [j['id']],
    );
    await expectLater(loadPurchaseRecord(db, id), throwsStateError);
    await db.update(
      'journal',
      {'credit': 1195},
      where: 'id=?',
      whereArgs: [j['id']],
    );
    await db.update(
      'parties',
      {'kind': 'customer'},
      where: 'id=?',
      whereArgs: [supplier],
    );
    await expectLater(loadPurchaseRecord(db, id), throwsStateError);
    await db.update(
      'parties',
      {'kind': 'supplier'},
      where: 'id=?',
      whereArgs: [supplier],
    );
    await ledger.reverseTrade(
      originalId: id,
      sale: false,
      credit: true,
      partyId: supplier,
      expectedAmount: 1195,
      reason: 'Wrong purchase',
    );
    await expectLater(loadPurchaseRecord(db, id), throwsStateError);
    await expectLater(sharePurchaseRecord(db, reviewed), throwsStateError);
  });

  test('rechecks fingerprint before and after rendering; share only exact active record', () async {
    final id = await purchase();
    final i = await loadPurchaseRecord(db, id);
    var generated = 0, shared = 0;
    Future<Uint8List> pdf(InvoiceSnapshot v) async {
      generated++;
      expect(v.sale, false);
      return Uint8List.fromList([1, 2, 3]);
    }

    Future<void> share(Uint8List bytes, String name, String subject) async {
      shared++;
      expect(bytes, [1, 2, 3]);
      expect(name, 'NL-P-000001.pdf');
      expect(subject, 'NexaLedger purchase record NL-P-000001');
    }

    await shareTradeDocument(db, i, pdfBuilder: pdf, shareBytes: share);
    expect(generated, 1);
    expect(shared, 1);
    await db.update(
      'parties',
      {'name': 'Changed supplier'},
      where: 'id=?',
      whereArgs: [supplier],
    );
    await expectLater(
      shareTradeDocument(db, i, pdfBuilder: pdf, shareBytes: share),
      throwsStateError,
    );
    expect(generated, 1);
    expect(shared, 1);
    final refreshed = await loadPurchaseRecord(db, id);
    await expectLater(
      shareTradeDocument(
        db,
        refreshed,
        pdfBuilder: (v) async {
          final bytes = await pdf(v);
          await ledger.reverseTrade(
            originalId: id,
            sale: false,
            credit: true,
            partyId: supplier,
            expectedAmount: 1195,
            reason: 'Correct purchase',
          );
          return bytes;
        },
        shareBytes: share,
      ),
      throwsStateError,
    );
    expect(generated, 2);
    expect(shared, 1);
  });

  test('large purchase PDF is offline and carries exact posted values, not supplier official invoice', () async {
    final lines = <TradeLine>[];
    for (var i = 0; i < 80; i++) {
      final p = await db.insert('products', {
        'sku': 'PUR-${i.toString().padLeft(3, "0")}',
        'name':
            'Sample spécification ' +
            List.filled(7, 'long product description').join(' '),
        'price': 450,
      });
      lines.add(TradeLine(p, 3, 199));
    }
    final id = await ledger.trade(
      sale: false,
      credit: true,
      partyId: supplier,
      lines: lines,
    );
    final i = await loadPurchaseRecord(db, id);
    expect(i.total, BigInt.from(47760));
    final bytes = await buildInvoicePdf(
      i,
      fontLoader: (path) async =>
          ByteData.sublistView(await File(path).readAsBytes()),
    );
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(10000));
    final output = Platform.environment['NEXA_PURCHASE_TEST_PDF'];
    if (output != null) await File(output).writeAsBytes(bytes, flush: true);
    await db.update(
      'parties',
      {'name': '供应商'},
      where: 'id=?',
      whereArgs: [supplier],
    );
    final unsupported = await loadPurchaseRecord(db, id);
    await expectLater(
      buildInvoicePdf(
        unsupported,
        fontLoader: (path) async =>
            ByteData.sublistView(await File(path).readAsBytes()),
      ),
      throwsStateError,
    );
  });
}
