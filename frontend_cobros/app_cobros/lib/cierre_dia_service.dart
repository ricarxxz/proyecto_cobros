import 'package:shared_preferences/shared_preferences.dart';

class CierreDiaService {
  static const String _storageKey = 'cierre_dia_timestamp';

  static bool shouldBlockActions(DateTime? closedAt, DateTime now) {
    if (closedAt == null) {
      return false;
    }

    final sameDay =
        closedAt.year == now.year &&
        closedAt.month == now.month &&
        closedAt.day == now.day;

    if (!sameDay) {
      return false;
    }

    final endOfDay = DateTime(now.year, now.month, now.day, 23, 59, 59);
    return now.isBefore(endOfDay);
  }

  static Future<DateTime?> getClosedAt() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_storageKey);
    if (value == null || value.isEmpty) {
      return null;
    }

    return DateTime.tryParse(value);
  }

  static Future<void> saveClosedAt(DateTime closedAt) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, closedAt.toIso8601String());
  }

  static Future<bool> isBlockedNow() async {
    final closedAt = await getClosedAt();
    return shouldBlockActions(closedAt, DateTime.now());
  }

  static Future<void> clearClosedAt() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_storageKey);
  }
}
