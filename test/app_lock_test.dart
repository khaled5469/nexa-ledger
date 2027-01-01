import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:nexaledger/app_lock.dart';

class FakeCredential extends LockCredential {
  FakeCredential() : super(List.filled(16, 0), List.filled(32, 0));
  @override
  Future<bool> verify(String password) async =>
      password == 'correct passphrase';
}

class FakeStore extends LockStore {
  FakeStore() : super(File('not-used'));
  @override
  Future<LockCredential?> read() async => FakeCredential();
}

void main() {
  testWidgets('startup gate, incorrect password, unlock and manual lock',
      (tester) async {
    final request = ValueNotifier<int>(0);
    var now = DateTime(2027, 1, 1);
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => AppLock(
            store: FakeStore(),
            child: child!,
            request: request,
            clock: () => now),
        home: const Scaffold(body: Text('Private ledger'))));
    await tester.pumpAndSettle();
    expect(find.text('Private ledger'), findsNothing);
    await tester.enterText(find.byKey(const Key('lock-password')), 'wrong');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Passphrase incorrect.'), findsOneWidget);
    await tester.enterText(
        find.byKey(const Key('lock-password')), 'correct passphrase');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Private ledger'), findsOneWidget);
    request.value++;
    await tester.pumpAndSettle();
    expect(find.text('Private ledger'), findsNothing);
    expect(find.text('Unlock'), findsOneWidget);
    await tester.enterText(
        find.byKey(const Key('lock-password')), 'correct passphrase');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Private ledger'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    now = now.add(const Duration(seconds: 31));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Private ledger'), findsNothing);
    expect(find.text('Unlock'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    request.dispose();
  });
  test('PBKDF2-HMAC-SHA256 known test vector', () {
    final key = deriveLockKey('password', 'salt'.codeUnits, 1);
    expect(key.map((n) => n.toRadixString(16).padLeft(2, '0')).join(),
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b');
  });
  test(
      'credential is salted, persists, rejects bad input and fails closed on corruption',
      () async {
    final dir = await Directory.systemTemp.createTemp('nexa-lock-');
    try {
      final store = LockStore(File('${dir.path}/lock.json'));
      expect(await store.read(), isNull);
      await expectLater(LockCredential.create('short'), throwsFormatException);
      final c = await LockCredential.create('example passphrase');
      await store.write(c);
      expect(await store.file.readAsString(),
          isNot(contains('example passphrase')));
      final loaded = (await store.read())!;
      expect(await loaded.verify('example passphrase'), isTrue);
      expect(await loaded.verify('wrong passphrase'), isFalse);
      final second = await LockCredential.create('example passphrase');
      expect(second.salt, isNot(c.salt));
      await store.file.writeAsString('broken');
      await expectLater(store.read(), throwsFormatException);
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
