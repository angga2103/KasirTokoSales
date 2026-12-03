import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

/// Helper format tanggal lokal Indonesia yang aman untuk widget dan unit test.
class DateHelper {
  DateHelper._();

  static bool _initialized = false;

  static Future<void> ensureInitialized() async {
    if (_initialized) return;
    await initializeDateFormatting('id_ID');
    _initialized = true;
  }

  static String formatDate(DateTime dt) {
    return DateFormat('dd MMM yyyy').format(dt);
  }

  static String formatDateTime(DateTime dt) {
    return DateFormat('dd MMM yyyy, HH:mm').format(dt);
  }

  static String formatTime(DateTime dt) {
    return DateFormat('HH:mm').format(dt);
  }
}
