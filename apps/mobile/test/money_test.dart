import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/money.dart';

void main() {
  test(
    'currency amounts are parsed exactly without floating point arithmetic',
    () {
      expect(minorUnits('12,34', 'EUR'), 1234);
      expect(minorUnits('-0.01', 'USD'), -1);
      expect(minorUnits('1200', 'JPY'), 1200);
      expect(minorUnits('1.001', 'KWD'), 1001);
      expect(minorUnits('1.1', 'JPY'), isNull);
      expect(minorUnits('1.001', 'EUR'), isNull);
    },
  );
  test('negative amounts round trip for supported currency precision', () {
    for (final currency in ['USD', 'JPY', 'KWD']) {
      for (final value in [
        -1000000000000000,
        -1001,
        -101,
        -10,
        -1,
        0,
        1,
        101,
      ]) {
        expect(minorUnits(moneyInput(value, currency), currency), value);
      }
    }
    expect(moneyInput(-1, 'USD'), '-0.01');
    expect(moneyInput(-1, 'JPY'), '-1');
    expect(moneyInput(-1, 'KWD'), '-0.001');
  });
}
