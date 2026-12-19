// Strict JSON boundary helpers for the launch client.
//
// Every external payload (bootstrap, flags, timeline, library, requests,
// reports) is validated field by field before it reaches business logic.
// Errors are FormatExceptions carrying the field path for diagnostics;
// they are never rendered verbatim in the UI.

Map<String, dynamic> launchJsonObject(Object? value, String field) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map<String, dynamic>(
      (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
    );
  }
  throw FormatException('$field must be a JSON object');
}

Map<String, dynamic> launchJsonRequiredObject(
  Map<String, dynamic> map,
  String key, {
  String? path,
}) {
  final String field = path == null ? key : '$path.$key';
  if (!map.containsKey(key) || map[key] == null) {
    throw FormatException('$field is required');
  }
  return launchJsonObject(map[key], field);
}

int launchJsonInt(Map<String, dynamic> map, String key, {String? path}) {
  final String field = path == null ? key : '$path.$key';
  final Object? value = map[key];
  if (value is int) return value;
  if (value is num && value.isFinite && value == value.roundToDouble()) {
    return value.toInt();
  }
  throw FormatException('$field must be an integer');
}

int? launchJsonOptionalInt(
  Map<String, dynamic> map,
  String key, {
  String? path,
}) {
  if (!map.containsKey(key) || map[key] == null) return null;
  return launchJsonInt(map, key, path: path);
}

bool launchJsonBool(Map<String, dynamic> map, String key, {String? path}) {
  final String field = path == null ? key : '$path.$key';
  final Object? value = map[key];
  if (value is bool) return value;
  throw FormatException('$field must be a boolean');
}

bool? launchJsonOptionalBool(
  Map<String, dynamic> map,
  String key, {
  String? path,
}) {
  if (!map.containsKey(key) || map[key] == null) return null;
  return launchJsonBool(map, key, path: path);
}

String launchJsonString(Map<String, dynamic> map, String key, {String? path}) {
  final String field = path == null ? key : '$path.$key';
  final Object? value = map[key];
  if (value is String) return value;
  throw FormatException('$field must be a string');
}

String? launchJsonOptionalString(
  Map<String, dynamic> map,
  String key, {
  String? path,
}) {
  if (!map.containsKey(key) || map[key] == null) return null;
  return launchJsonString(map, key, path: path);
}

List<dynamic> launchJsonList(Map<String, dynamic> map, String key, {String? path}) {
  final String field = path == null ? key : '$path.$key';
  final Object? value = map[key];
  if (value is List) return value;
  throw FormatException('$field must be a JSON array');
}

List<String> launchJsonStringList(
  Map<String, dynamic> map,
  String key, {
  String? path,
}) {
  final String field = path == null ? key : '$path.$key';
  final List<dynamic> raw = launchJsonList(map, key, path: path);
  final List<String> out = <String>[];
  for (int i = 0; i < raw.length; i++) {
    final Object? item = raw[i];
    if (item is! String) {
      throw FormatException('$field[$i] must be a string');
    }
    out.add(item);
  }
  return out;
}

/// Parses an RFC 3339 timestamp into UTC milliseconds, accepting epoch ms too.
int launchJsonTimestampMs(
  Map<String, dynamic> map,
  String key, {
  String? path,
  bool required = true,
}) {
  final String field = path == null ? key : '$path.$key';
  final Object? value = map[key];
  if (value == null) {
    if (!required) return 0;
    throw FormatException('$field is required');
  }
  if (value is int) return value;
  if (value is String) {
    final DateTime? parsed = DateTime.tryParse(value);
    if (parsed == null) {
      throw FormatException('$field must be an ISO-8601 timestamp');
    }
    return parsed.toUtc().millisecondsSinceEpoch;
  }
  throw FormatException('$field must be an ISO-8601 timestamp or epoch ms');
}
