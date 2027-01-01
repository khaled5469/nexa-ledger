import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/ledger.dart';
void main() {
  test('money uses integer sen', () {
    expect(parseMoney('12.34'),1234);
    expect(parseMoney('0.1'),10);
    expect(parseMoney('7'),700);
    expect(parseMoney('0'),0);
  });
  test('reject malformed amounts', () {
    for(final s in ['-1','1.001','NaN','1e3','']) {
      expect(()=>parseMoney(s),throwsFormatException);
    }
  });
}
