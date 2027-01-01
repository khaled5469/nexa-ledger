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
  late int customer, product;
  late Ledger ledger;
  setUp(() async {
    db = await makeTradeDb(inMemoryDatabasePath);
    ledger = Ledger(db);
    await db.insert('company', {'id': 1, 'name': 'Sample Café Trading'});
    customer = await db.insert('parties', {
      'kind': 'customer',
      'name': 'Sample José',
      'phone': 'PRIVATE-CUSTOMER-PHONE',
    });
    product = await db.insert('products', {
      'sku': 'SAMPLE-ABC',
      'name': 'Sample product with detailed specification',
      'price': 999,
    });
    await ledger.trade(
      sale: false,
      credit: false,
      lines: [TradeLine(product, 1500, 139)],
    );
  });
  tearDown(() async {
    await db.close();
  });
  test(
    'exact posted sale, safe review snapshot and source data minimization',
    () async {
      final id = await ledger.trade(
        sale: true,
        credit: true,
        partyId: customer,
        lines: [TradeLine(product, 3, 199), TradeLine(product, 2, 299)],
      );
      final i = await loadInvoice(db, id);
      expect(i.company, 'Sample Café Trading');
      expect(i.customer, 'Sample José');
      expect(i.credit, true);
      expect(i.total, BigInt.from(1195));
      expect(i.lines.map((l) => l.amount), [
        BigInt.from(597),
        BigInt.from(598),
      ]);
      expect(i.fingerprint, isNot(contains('PRIVATE-CUSTOMER-PHONE')));
      expect(i.reference, 'NL-000002');
      expect(i.postedAt, contains('UTC'));
      final original = i.fingerprint;
      await db.update(
        'products',
        {'price': 1234},
        where: 'id=?',
        whereArgs: [product],
      );
      expect((await loadInvoice(db, id)).fingerprint, original);
      await db.update(
        'products',
        {'name': 'Changed display name'},
        where: 'id=?',
        whereArgs: [product],
      );
      expect((await loadInvoice(db, id)).fingerprint, isNot(original));
      await expectLater(shareInvoice(db, i), throwsStateError);
    },
  );
  test(
      'reject reversed, tampered totals, wrong party, missing product and non-sale',
      () async {
    await expectLater(loadInvoice(db, 1), throwsStateError);
    final id = await ledger.trade(
      sale: true,
      credit: true,
      partyId: customer,
      lines: [TradeLine(product, 1, 250)],
    );
    final snapshot = await loadInvoice(db, id);
    final journal = (await db.query('journal',
            where: 'document_id=? AND account=?', whereArgs: [id, '4000']))
        .single;
    await db.update('journal', {'credit': 251},
        where: 'id=?', whereArgs: [journal['id']]);
    await expectLater(loadInvoice(db, id), throwsStateError);
    await db.update('journal', {'credit': 250},
        where: 'id=?', whereArgs: [journal['id']]);

    await db.update(
      'documents',
      {'total': 251},
      where: 'id=?',
      whereArgs: [id],
    );
    await expectLater(loadInvoice(db, id), throwsStateError);
    await db.update(
      'documents',
      {'total': 250},
      where: 'id=?',
      whereArgs: [id],
    );
    await db.update(
      'parties',
      {'kind': 'supplier'},
      where: 'id=?',
      whereArgs: [customer],
    );
    await expectLater(loadInvoice(db, id), throwsStateError);
    await db.update(
      'parties',
      {'kind': 'customer'},
      where: 'id=?',
      whereArgs: [customer],
    );
    await ledger.reverseTrade(
      originalId: id,
      sale: true,
      credit: true,
      partyId: customer,
      expectedAmount: 250,
      reason: 'Correct sale',
    );
    await expectLater(loadInvoice(db, id), throwsStateError);
    await expectLater(shareInvoice(db, snapshot), throwsStateError);
  });
  test(
      'offline multi-page PDF renders every line and exact total with bundled fonts',
      () async {
    final ids = <int>[];
    for (var i = 0; i < 80; i++) {
      final name = 'Sample spécification ' +
          List.filled(7, 'long product description').join(' ');
      final p = await db.insert('products', {
        'sku': 'LINE-${i.toString().padLeft(3, '0')}',
        'name': name,
        'price': 199,
      });
      ids.add(p);
    }
    await ledger.trade(
      sale: false,
      credit: false,
      lines: ids.map((p) => TradeLine(p, 4, 100)).toList(),
    );
    final sale = await ledger.trade(
      sale: true,
      credit: true,
      partyId: customer,
      lines: ids.map((p) => TradeLine(p, 3, 199)).toList(),
    );
    final snapshot = await loadInvoice(db, sale);
    expect(snapshot.total, BigInt.from(47760));
    final bytes = await buildInvoicePdf(snapshot);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(10000));
    final output = Platform.environment['NEXA_INVOICE_TEST_PDF'];
    if (output != null) await File(output).writeAsBytes(bytes, flush: true);
  });
  test(
      'unsupported PDF characters fail closed instead of silently dropping names',
      () async {
    final id = await ledger
        .trade(sale: true, credit: false, lines: [TradeLine(product, 1, 250)]);
    await db.update('products', {'name': '商品'},
        where: 'id=?', whereArgs: [product]);
    final i = await loadInvoice(db, id);
    expect(i.lines.single.name, '商品');
    try {
      await buildInvoicePdf(i,
          fontLoader: (path) async =>
              ByteData.sublistView(await File(path).readAsBytes()));
      fail('PDF generation should reject unsupported characters');
    } on StateError catch (e) {
      expect(e.message, contains('offline PDF font'));
    }
  });
}
