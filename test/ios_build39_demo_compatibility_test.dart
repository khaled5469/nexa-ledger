import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/agriculture_demo.dart';
import 'package:nexaledger/agriculture_demo_save.dart';
import 'package:nexaledger/database.dart';
import 'package:nexaledger/master_data.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  final file = Platform.environment['NEXA_IOS39_DEMO_PATH'];
  test('existing v11 Sri Lenggeng save restores exclusively into demo',
      () async {
    sqfliteFfiInit();
    final factory = databaseFactoryFfiNoIsolate;
    final real = await openNexaDatabase(inMemoryDatabasePath,
        factory: factory, singleInstance: false);
    await MasterData(real).createCompany('Fictional real-workspace guard');
    final demo = await openAgricultureDemo(
      factory: factory, asOf: DateTime(2027, 1, 2, 8),
    );
    try {
      final backup = await AgricultureDemoSave.read(file!, factory: factory);
      expect(backup.productCount, 32);
      expect(backup.documentCount, 1110);
      await expectLater(backup.replaceDemo(real), throwsStateError);
      await expectLater(
          RestoreSnapshot.read(file, factory: factory), throwsA(anything));
      await backup.replaceDemo(demo);
      expect((await demo.query('company')).single['name'], 'Sri Lenggeng');
      expect((await demo.query('products')).length, 32);
      expect((await demo.query('documents')).length, 1110);
      expect((await demo.query('product_reference_prices')).length, 32);
      expect((await real.query('company')).single['name'],
          'Fictional real-workspace guard');
      expect(await real.query('products'), isEmpty);
      expect(await real.query('documents'), isEmpty);
      expect(await demo.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    } finally {
      await demo.close();
      await real.close();
    }
  }, skip: file == null ? 'Private existing demo fixture not provided' : false);
}
