import 'package:intl/intl.dart';

/// Helper pemformatan mata uang Rupiah dan parsing input angka.
class CurrencyHelper {
  CurrencyHelper._();

  static final NumberFormat _rupiahFormat = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp ',
    decimalDigits: 0,
  );

  static String format(double amount) {
    if (amount < 0) {
      return '-${_rupiahFormat.format(amount.abs())}';
    }
    return _rupiahFormat.format(amount);
  }

  static String formatCompact(double amount) {
    final abs = amount.abs();
    final sign = amount < 0 ? '-' : '';
    if (abs >= 1000000000) {
      return '${sign}Rp ${(abs / 1000000000).toStringAsFixed(1)}M';
    }
    if (abs >= 1000000) {
      return '${sign}Rp ${(abs / 1000000).toStringAsFixed(1)}jt';
    }
    if (abs >= 1000) {
      return '${sign}Rp ${(abs / 1000).toStringAsFixed(0)}rb';
    }
    return format(amount);
  }

  static double parse(String input) {
    final digits = input.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return 0;
    return double.tryParse(digits) ?? 0;
  }
}
