/// Human-facing record dates, using the device's local timezone. Database
/// timestamps and immutable reference IDs are never rewritten for display.
String recordDate(Object? value) {
  final instant = value is DateTime
      ? value
      : value is String
          ? DateTime.tryParse(value)
          : null;
  if (instant == null) return 'Date not recorded';
  final local = instant.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.day)}/${two(local.month)}/${local.year} '
      '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
}
