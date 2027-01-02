import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/ios_share_origin.dart';

void main() {
  testWidgets('iPad share uses a non-empty anchor inside the active view',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Rect? origin;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(child: Builder(
          builder: (context) => FilledButton(
            onPressed: () => origin = nexaShareOrigin(context),
            child: const Text('Export'),
          ),
        )),
      ),
    ));
    await tester.tap(find.text('Export'));
    expect(origin, isNotNull);
    expect(origin!.width, 1);
    expect(origin!.height, 1);
    expect(const Rect.fromLTWH(0, 0, 1024, 768).contains(origin!.center), isTrue);
  });
}
