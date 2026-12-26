// Pure helpers shared by UI and tests.

String formatBytes(num bytes) {
  if (bytes < 0) return '0 B';
  if (bytes < 1024) return '${bytes.round()} B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final precision = value >= 100 ? 0 : 1;
  return '${value.toStringAsFixed(precision)} ${units[unit]}';
}

String formatDateTime(DateTime? time) {
  if (time == null) return '-';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
}

/// Validates service ports. Mirrors SettingsStore.validatePorts in Kotlin.
class PortValidator {
  static const int minPort = 1024;
  static const int maxPort = 65535;

  static String? validateSingle(int? port, String name) {
    if (port == null) return '$name 端口必须是数字';
    if (port < minPort || port > maxPort) {
      return '$name 端口必须在 $minPort–$maxPort 之间';
    }
    return null;
  }

  static String? validateAll({
    required int? nginx,
    required int? apache,
    required int? php,
    required int? mysql,
  }) {
    final ports = [
      ('Nginx', nginx),
      ('Apache', apache),
      ('PHP-FPM', php),
      ('MariaDB', mysql),
    ];
    for (final (name, port) in ports) {
      final error = validateSingle(port, name);
      if (error != null) return error;
    }
    for (var i = 0; i < ports.length; i++) {
      for (var j = i + 1; j < ports.length; j++) {
        if (ports[i].$2 == ports[j].$2) {
          return '${ports[i].$1} 与 ${ports[j].$1} 不能使用同一端口';
        }
      }
    }
    return null;
  }
}

/// Trims a log line for display without breaking surrogate pairs.
String previewLine(String line, {int maxChars = 400}) {
  if (line.length <= maxChars) return line;
  var cut = maxChars;
  // Do not split a surrogate pair (e.g. an emoji) at the cut point.
  if (cut > 0) {
    final unit = line.codeUnitAt(cut - 1);
    if (unit >= 0xD800 && unit <= 0xDBFF) cut -= 1;
  }
  return '${line.substring(0, cut)}…';
}
