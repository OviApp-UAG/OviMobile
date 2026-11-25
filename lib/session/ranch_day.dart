/// Returns the current calendar day in the ranch's zone, or null if unavailable.
/// Production callers supply an authoritative reference. Previews may inject
/// an explicit synthetic day.
typedef RanchToday = String? Function(String ranchId);

const missingRanchDayMessage =
    'No se pudo determinar el día actual del rancho.';

bool hasValidRanchDay(String? value) => value != null && _validDate(value);

final _dateFormat = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');

bool _validDate(String value) {
  if (!_dateFormat.hasMatch(value)) return false;
  final parts = value.split('-').map(int.parse).toList();
  final parsed = DateTime.utc(parts[0], parts[1], parts[2]);
  return parts[0] > 0 &&
      parsed.year == parts[0] &&
      parsed.month == parts[1] &&
      parsed.day == parts[2];
}

String? occurredDateError(
  String date,
  String? ranchToday, {
  required String invalidMessage,
  required String futureMessage,
}) {
  final value = date.trim();
  if (!_validDate(value)) return invalidMessage;
  if (ranchToday == null || !_validDate(ranchToday)) {
    return missingRanchDayMessage;
  }
  // Validated ISO calendar labels sort chronologically without time zones.
  return value.compareTo(ranchToday) > 0 ? futureMessage : null;
}
