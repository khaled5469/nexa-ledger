import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/master_data.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/invoice.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  test('master edits preserve posted lines, exact stock and parties across restore', () async {
    final dir = await Directory.systemTemp.createTemp('master-test');
    final path = '${dir.path}/source.db';
    final db = await makeTradeDb(path);
    final target = await makeTradeDb(inMemoryDatabasePath);
    try {
      final master = MasterData(db), ledger = Ledger(db);
      await master.createCompany('Initial company');
      final p = await master.addProduct('Sample', 'P1', '3.03');
      final c = await master.addParty('customer', 'Customer', '123');
      final s = await master.addParty('supplier', 'Supplier', '456');
      await ledger.trade(
        sale: false,
        credit: true,
        partyId: s,
        lines: [TradeLine(p, 3, 101)],
      );
      final sale = await ledger.trade(
        sale: true,
        credit: true,
        partyId: c,
        lines: [TradeLine(p, 1, 303)],
      );
      final originalInvoice = await loadInvoice(db, sale);
      final oldProduct = (await db.query('products')).single;
      final oldContacts = await db.query('parties', orderBy: 'id');
      final tables = ['documents', 'document_lines', 'journal'];
      final before = {
        for (final t in tables) t: await db.query(t, orderBy: 'id'),
      };
      await master.renameCompany('Initial company', ' Updated company ');
      await expectLater(
        master.editProduct(oldProduct, 'Updated item', 'P2', '4.56'),
        throwsStateError,
      );
      expect((await db.query('products')).single, oldProduct);
      await master.editProduct(oldProduct, 'Updated item', 'P2', '3.03');
      await master.editParty(oldContacts[0], 'Updated customer', '');
      await master.editParty(oldContacts[1], 'Updated supplier', '789');
      expect((await db.query('products')).single, {
        ...oldProduct,
        'name': 'Updated item',
        'sku': 'P2',
        'price': 303,
      });
      expect((await db.query('parties', orderBy: 'id')).map((r) => r['kind']), [
        'customer',
        'supplier',
      ]);
      expect((await db.query('parties', orderBy: 'id')).map((r) => r['id']), [
        c,
        s,
      ]);
      for (final t in tables) {
        expect(await db.query(t, orderBy: 'id'), before[t]);
      }
      final invoice = await loadInvoice(db, sale);
      expect(invoice.company, 'Updated company');
      expect(invoice.customer, 'Updated customer');
      expect(invoice.lines.single.sku, 'P2');
      expect(invoice.lines.single.name, 'Updated item');
      expect(invoice.lines.single.price, 303);
      expect(invoice.total, originalInvoice.total);
      expect(invoice.fingerprint, isNot(originalInvoice.fingerprint));
      final snapshot = await RestoreSnapshot.read(
        path,
        factory: databaseFactoryFfi,
      );
      await snapshot.replace(target);
      expect((await target.query('company')).single['name'], 'Updated company');
      expect(await target.query('products'), await db.query('products'));
      for (final t in tables) {
        expect(await target.query(t, orderBy: 'id'), before[t]);
      }
      expect((await ledger.statement(c)).single['id'], sale);
      expect(await target.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    } finally {
      await target.close();
      await db.close();
      await dir.delete(recursive: true);
    }
  });

  test('duplicate keys, stale edits, invalid fields and failed writes preserve current data', () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final master = MasterData(db);
      await master.createCompany('Company');
      await expectLater(
        master.createCompany('Replacement'),
        throwsA(isA<DatabaseException>()),
      );
      final p = await master.addProduct('A', 'SKU-A', '1');
      await master.addProduct('B', 'SKU-B', '2');
      final c = await master.addParty('customer', 'C', '');
      final old = (await db.query(
        'products',
        where: 'id=?',
        whereArgs: [p],
      )).single;
      final contact = (await db.query(
        'parties',
        where: 'id=?',
        whereArgs: [c],
      )).single;
      await expectLater(
        master.editProduct(old, 'A', 'SKU-B', '99'),
        throwsArgumentError,
      );
      await expectLater(
        master.addProduct('C', 'SKU-A', '1'),
        throwsArgumentError,
      );
      await expectLater(
        master.editProduct(old, ' ', 'A', '1'),
        throwsArgumentError,
      );
      await expectLater(
        master.editProduct(old, 'A', 'A', '1.001'),
        throwsFormatException,
      );
      await expectLater(
        master.editProduct(old, 'A', 'A', '10000000'),
        throwsArgumentError,
      );
      await expectLater(
        master.editParty(contact, 'C', 'x' * 251),
        throwsArgumentError,
      );
      expect(() => masterText('a\nb', 'Name'), throwsArgumentError);
      expect(() => masterText('x' * 501, 'Name'), throwsArgumentError);
      await master.editProduct(old, 'A', 'SKU-A', '1.01');
      await expectLater(
        master.editProduct(old, 'Stale', 'SKU-A', '2'),
        throwsStateError,
      );
      await master.editParty(contact, 'Changed', '');
      await expectLater(
        master.editParty(contact, 'Stale', ''),
        throwsStateError,
      );
      await master.renameCompany('Company', 'Changed company');
      await expectLater(
        master.renameCompany('Company', 'Stale company'),
        throwsStateError,
      );
      final current = (await db.query(
        'products',
        where: 'id=?',
        whereArgs: [p],
      )).single;
      await db.execute(
        "CREATE TRIGGER reject_master BEFORE UPDATE ON products BEGIN SELECT RAISE(ABORT,'synthetic'); END",
      );
      await expectLater(
        master.editProduct(current, 'Failure', 'SKU-A', '4'),
        throwsA(isA<DatabaseException>()),
      );
      expect(
        (await db.query('products', where: 'id=?', whereArgs: [p])).single,
        current,
      );
      expect(current['price'], 101);
      expect((await db.query('company')).single['name'], 'Changed company');
      expect((await db.query('parties')).single['name'], 'Changed');
      expect(await db.query('journal'), isEmpty);
    } finally {
      await db.close();
    }
  });
}
