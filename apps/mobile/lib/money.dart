import 'package:intl/intl.dart';

int? minorUnits(String input, String currency) {
  final precision = NumberFormat.simpleCurrency(name: currency).decimalDigits!;
  final normalized = input.trim().replaceAll(',', '.');
  final match = RegExp(r'^(-?)([0-9]{1,16})(?:\.([0-9]+))?$')
      .firstMatch(normalized);
  if (match == null) return null;
  final fraction = match[3] ?? '';
  if (fraction.length > precision) return null;
  final digits = '${match[2]}${fraction.padRight(precision, '0')}';
  final value = int.tryParse('${match[1]}$digits');
  return value == null || value.abs() > 1000000000000000 ? null : value;
}

String moneyInput(int minor, String currency) {
  final precision = NumberFormat.simpleCurrency(name: currency).decimalDigits!;
  if (precision == 0) return minor.toString();
  final digits = minor.abs().toString().padLeft(precision + 1, '0');
  final sign = minor < 0 ? '-' : '';
  return '$sign${digits.substring(0, digits.length - precision)}.${digits.substring(digits.length - precision)}';
}

String formatMoney(int minor, String currency, String locale) =>
    formatExactMoney(BigInt.from(minor), currency, locale);

String formatExactMoney(BigInt minor, String currency, String locale) {
  final precision = NumberFormat.simpleCurrency(name: currency).decimalDigits!;
  final digits = minor.abs().toString().padLeft(precision + 1, '0');
  final format = NumberFormat.decimalPattern(locale);
  final integerDigits = digits.substring(0, digits.length - precision);
  final parsed = int.tryParse(integerDigits);
  final integer = parsed == null ? integerDigits : format.format(parsed);
  final decimals = precision == 0
      ? ''
      : '${format.symbols.DECIMAL_SEP}${digits.substring(digits.length - precision)}';
  return '${minor.isNegative ? '−' : ''}$integer$decimals $currency';
}
