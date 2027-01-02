import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/backup.dart';
import 'package:nexaledger/company_reset.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/reset_confirmation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'company_reset_test.dart' show resetFixture, companyRows, resetFactory;

void main() {
  sqfliteFfiInit();
  const confirmKey = Key('reset-confirm-button'),
      phraseKey = Key('reset-confirm-phrase');
  bool enabled(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(confirmKey)).onPressed != null;

  testWidgets(
      'confirmation countdown is five seconds, typed RESET is exact and cancel restarts timer',
      (tester) async {
    String? result;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                    body: TextButton(
                  key: const Key('open-confirm'),
                  onPressed: () async {
                    result = await showDialog<String>(
                        context: context,
                        builder: (_) => const ResetCompanyConfirmDialog(
                              company: 'Synthetic fixture',
                              products: 1,
                              contacts: 1,
                              documents: 1,
                              backupName: 'nexaledger-123.db',
                            ));
                  },
                  child: const Text('Open confirmation'),
                )))));
    final open = find.byKey(const Key('open-confirm'));
    Future<void> show() async {
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.text('Reset company (5s)'), findsOneWidget);
      expect(enabled(tester), isFalse);
    }

    await show();
    await tester.enterText(find.byKey(phraseKey), 'RESET');
    await tester.pump();
    expect(enabled(tester), isFalse);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Reset company (1s)'), findsOneWidget);
    expect(enabled(tester), isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(enabled(tester), isTrue);
    expect(result, isNull); // Expiring countdown never presses the button.
    await tester.enterText(find.byKey(phraseKey), 'reset');
    await tester.pump();
    expect(enabled(tester), isFalse);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    await show();
    await tester.enterText(find.byKey(phraseKey), 'RESET');
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(enabled(tester), isTrue);
    await tester.tap(find.byKey(confirmKey));
    await tester.pumpAndSettle();
    expect(result, 'RESET');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      '320px real app More > Backup reset returns setup; private local restore restores full fixture',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    databaseFactory = resetFactory;
    late Directory dir;
    late Database db;
    late Map<String, List<Map<String, Object?>>> original;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('nexa-reset-ui-');
      db = await resetFixture(dir);
      original = await companyRows(db);
    });
    Future<void> waitFor(Finder f, {bool Function()? ready}) async {
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 60));
        if (f.evaluate().isNotEmpty && (ready == null || ready())) {
          await tester.pump(const Duration(milliseconds: 300));
          return;
        }
      }
      fail('Screen did not load: $f');
    }

    Future<void> tap(Finder f, {double? scroll}) async {
      if (f.evaluate().isEmpty && scroll != null)
        await tester.scrollUntilVisible(f, scroll,
            scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(f);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tap(f);
      await tester.pump(const Duration(milliseconds: 300));
    }

    try {
      await tester.pumpWidget(NexaLedger(db: db));
      await waitFor(find.text('Synthetic reset fixture'));
      await tap(find.byKey(const Key('workspace-floating-menu')));
      await tap(find.widgetWithText(ListTile, 'More').last);
      await waitFor(find.byType(WorkspaceHub));
      await tester.pumpAndSettle();
      await tap(find.widgetWithText(ListTile, 'Backup & restore'), scroll: 140);
      await waitFor(find.byType(BackupPage));
      await tester.pumpAndSettle();
      final reset = find.byKey(const Key('reset-company'));
      await tester.scrollUntilVisible(reset, 160,
          scrollable: find.byType(Scrollable).first);
      await waitFor(reset,
          ready: () => tester.widget<OutlinedButton>(reset).onPressed != null);
      await tap(reset);
      await waitFor(find.byKey(phraseKey));
      expect(find.text('Permanently reset this company?'), findsOneWidget);
      await tester.enterText(find.byKey(phraseKey), 'RESET');
      await tester.pump();
      expect(enabled(tester), isFalse);
      await tap(find.text('Cancel'));
      await tester.runAsync(() async {
        expect(await companyRows(db), original);
      });
      await tap(reset);
      await waitFor(find.byKey(phraseKey));
      await tester.enterText(find.byKey(phraseKey), 'RESET');
      await tester.pump(const Duration(seconds: 5));
      expect(enabled(tester), isTrue);
      await tap(find.byKey(confirmKey));
      await waitFor(find.text('Set up your company'));
      await tester.pumpAndSettle();
      expect(find.byType(BackupPage), findsNothing);
      expect(
          tester.state<NavigatorState>(find.byType(Navigator).first).canPop(),
          isFalse);
      late String oldBackupName;
      await tester.runAsync(() async {
        expect((await companyRows(db)).values.every((rows) => rows.isEmpty),
            isTrue);
        final all = await companyLocalBackups(db);
        expect(all.length, greaterThanOrEqualTo(2));
        oldBackupName = all.first.uri.pathSegments.last;
      });
      await tap(find.text('Restore an existing backup'));
      await waitFor(find.byType(BackupPage));
      await tester.pumpAndSettle();
      final load = find.byKey(const Key('restore-local-snapshot'));
      await tap(load, scroll: 150);
      await waitFor(find.text('Choose a private local snapshot'));
      await tap(find.text(oldBackupName));
      await waitFor(find.text('Replace company data?'));
      await tap(find.text('Restore').last);
      // Returning from setup can retain the Home list's scroll position.
      await waitFor(find.text('Business overview'));
      await tester.pumpAndSettle();
      expect(find.byType(BackupPage), findsNothing);
      await tester.scrollUntilVisible(
          find.text('Synthetic reset fixture'), -160,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Synthetic reset fixture'), findsOneWidget);
      await tester.runAsync(() async {
        expect(await companyRows(db), original);
      });
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
    }
  });
}
