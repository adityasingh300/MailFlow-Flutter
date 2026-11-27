/// Shared date, time, and email validation utilities for MailFlow.
class DateTimeUtils {
  static const List<String> weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  static const List<String> shortMonths = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static final RegExp _emailRegex = RegExp(
    r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
  );

  static bool isValidEmail(String email) => _emailRegex.hasMatch(email.trim());

  /// Formats [dt] as `DD/MM/YYYY`.
  static String formatDdMmYyyy(DateTime dt) {
    return '${dt.day.toString().padLeft(2, '0')}/'
        '${dt.month.toString().padLeft(2, '0')}/'
        '${dt.year}';
  }

  static String todayString() => formatDdMmYyyy(DateTime.now());

  /// Parses `DD/MM/YYYY` into a local [DateTime] at midnight, or `null` if invalid.
  static DateTime? parseDdMmYyyy(String dateStr) {
    final parts = dateStr.trim().split('/');
    if (parts.length != 3) return null;
    try {
      final day = int.parse(parts[0]);
      final month = int.parse(parts[1]);
      final year = int.parse(parts[2]);
      if (month < 1 || month > 12 || day < 1 || day > 31 || year < 1900) {
        return null;
      }
      final dt = DateTime(year, month, day);
      // Reject rolled-over dates like 31/02/2026
      if (dt.year != year || dt.month != month || dt.day != day) return null;
      return dt;
    } catch (_) {
      return null;
    }
  }

  static String getWeekdayString(String dateStr) {
    final dt = parseDdMmYyyy(dateStr);
    if (dt == null) return '';
    return weekdays[dt.weekday - 1];
  }

  /// Parses a 12-hour time string such as `09:30 AM` or `9:30 PM` into `(hour24, minute)`.
  static ({int hour, int minute})? parseTime12Hour(String timeString) {
    final trimmed = timeString.trim().toUpperCase();
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length != 2) return null;

    final amPm = parts[1];
    if (amPm != 'AM' && amPm != 'PM') return null;

    final hm = parts[0].split(':');
    if (hm.length != 2) return null;

    try {
      int hour = int.parse(hm[0]);
      final minute = int.parse(hm[1]);
      if (hour < 1 || hour > 12 || minute < 0 || minute > 59) return null;

      if (amPm == 'PM' && hour != 12) hour += 12;
      if (amPm == 'AM' && hour == 12) hour = 0;

      return (hour: hour, minute: minute);
    } catch (_) {
      return null;
    }
  }

  /// Parses `DD/MM/YYYY` and `HH:MM AM/PM` into a [DateTime].
  static DateTime? parseScheduleDateTime(String dateStr, String timeStr) {
    final date = parseDdMmYyyy(dateStr);
    final time = parseTime12Hour(timeStr);
    if (date == null || time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  static bool isFutureSchedule(
    String dateStr,
    String timeStr, {
    DateTime? now,
  }) {
    final dt = parseScheduleDateTime(dateStr, timeStr);
    if (dt == null) return false;
    return dt.isAfter(now ?? DateTime.now());
  }

  static bool isTimeArrived(
    String dateStr,
    String timeStr, {
    DateTime? now,
  }) {
    final dt = parseScheduleDateTime(dateStr, timeStr);
    if (dt == null) return false;
    final ref = now ?? DateTime.now();
    return !dt.isAfter(ref);
  }

  static bool isTimeOfDayArrived(String timeStr, {DateTime? now}) {
    final parsed = parseTime12Hour(timeStr);
    if (parsed == null) return false;
    final ref = now ?? DateTime.now();
    final nowMinutes = ref.hour * 60 + ref.minute;
    final scheduledMinutes = parsed.hour * 60 + parsed.minute;
    return nowMinutes >= scheduledMinutes;
  }

  /// Formats 24-hour time into `(hhMm, isAm)`.
  static ({String hhMm, bool isAm}) format12HourParts(int hour24, int minute) {
    final isAm = hour24 < 12;
    int hour12 = hour24 % 12;
    if (hour12 == 0) hour12 = 12;
    final hhMm =
        '${hour12.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
    return (hhMm: hhMm, isAm: isAm);
  }

  static String formatShortDate(String dateStr) {
    final dt = parseDdMmYyyy(dateStr);
    if (dt == null) return dateStr;
    return '${dt.day} ${shortMonths[dt.month - 1]}';
  }
}
