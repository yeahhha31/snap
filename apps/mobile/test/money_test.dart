import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/finance_page.dart';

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
}
