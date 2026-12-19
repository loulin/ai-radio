/// Strict JSON boundary helpers shared by the hand-written DTO parsers.
///
/// Every helper throws [FormatException] with a field path instead of
/// leaking a [TypeError] or silently substituting defaults. Unknown JSON keys
/// are deliberately left untouched and ignored by the DTO parsers.
library;

Object? readRequired(Map<String, dynamic> json, String key, String path) {
  if (!json.containsKey(key)) {
    throw FormatException('$path.$key is required');
  }
  return json[key];
}

Map<String, dynamic> asJsonObject(Object? value, String path) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    final result = <String, dynamic>{};
    for (final entry in value.entries) {
      final key = entry.key;
      if (key is! String) {
        throw FormatException('$path: JSON object keys must be strings');
      }
      result[key] = entry.value;
    }
    return result;
  }
  throw FormatException(
    '$path: expected a JSON object, got ${value.runtimeType}',
  );
}

Map<String, dynamic> readObject(
  Map<String, dynamic> json,
  String key,
  String path,
) {
  final fieldPath = '$path.$key';
  return asJsonObject(readRequired(json, key, path), fieldPath);
}

List<dynamic> readList(Map<String, dynamic> json, String key, String path) {
  final value = readRequired(json, key, path);
  if (value is List) return value;
  throw FormatException(
    '$path.$key: expected a JSON array, got ${value.runtimeType}',
  );
}

String readString(Map<String, dynamic> json, String key, String path) {
  final value = readRequired(json, key, path);
  if (value is String) return value;
  throw FormatException(
    '$path.$key: expected a string, got ${value.runtimeType}',
  );
}

String? readNullableString(Map<String, dynamic> json, String key, String path) {
  final value = readRequired(json, key, path);
  if (value == null) return null;
  if (value is String) return value;
  throw FormatException(
    '$path.$key: expected a string or null, got ${value.runtimeType}',
  );
}

int parseIntValue(Object? value, String path) {
  if (value is int) return value;
  if (value is double) {
    if (value.isFinite && value == value.truncateToDouble()) {
      return value.toInt();
    }
    throw FormatException('$path: expected an integer, got $value');
  }
  if (value is String) {
    final parsed = int.tryParse(value.trim());
    if (parsed != null) return parsed;
  }
  throw FormatException('$path: expected an integer, got ${value.runtimeType}');
}

int readInt(Map<String, dynamic> json, String key, String path) =>
    parseIntValue(readRequired(json, key, path), '$path.$key');

int? readNullableInt(Map<String, dynamic> json, String key, String path) {
  final value = readRequired(json, key, path);
  if (value == null) return null;
  return parseIntValue(value, '$path.$key');
}

bool readBool(Map<String, dynamic> json, String key, String path) {
  final value = readRequired(json, key, path);
  if (value is bool) return value;
  throw FormatException(
    '$path.$key: expected a boolean, got ${value.runtimeType}',
  );
}

num parseNumValue(Object? value, String path) {
  if (value is num && value.isFinite) return value;
  if (value is String) {
    final parsed = num.tryParse(value.trim());
    if (parsed != null && parsed.isFinite) return parsed;
  }
  throw FormatException(
    '$path: expected a finite number, got ${value.runtimeType}',
  );
}

num readNum(Map<String, dynamic> json, String key, String path) =>
    parseNumValue(readRequired(json, key, path), '$path.$key');

DateTime parseDateTimeValue(Object? value, String path) {
  if (value is String) {
    final parsed = DateTime.tryParse(value);
    if (parsed != null) return parsed;
  }
  throw FormatException('$path: expected an ISO-8601 timestamp, got $value');
}

DateTime readDateTime(Map<String, dynamic> json, String key, String path) =>
    parseDateTimeValue(readRequired(json, key, path), '$path.$key');

DateTime? readNullableDateTime(
  Map<String, dynamic> json,
  String key,
  String path,
) {
  final value = readRequired(json, key, path);
  if (value == null) return null;
  return parseDateTimeValue(value, '$path.$key');
}

List<String> readStringList(
  Map<String, dynamic> json,
  String key,
  String path,
) {
  final values = readList(json, key, path);
  final result = <String>[];
  for (var i = 0; i < values.length; i++) {
    final item = values[i];
    if (item is! String) {
      throw FormatException(
        '$path.$key[$i]: expected a string, got ${item.runtimeType}',
      );
    }
    result.add(item);
  }
  return List<String>.unmodifiable(result);
}

T enumFromWireValue<T>(Object? value, String path, Map<String, T> wireValues) {
  if (value is! String) {
    throw FormatException(
      '$path: expected a string enum value, got ${value.runtimeType}',
    );
  }
  final parsed = wireValues[value];
  if (parsed == null) {
    throw FormatException('$path: unknown enum value "$value"');
  }
  return parsed;
}

T readEnum<T>(
  Map<String, dynamic> json,
  String key,
  String path,
  Map<String, T> wireValues,
) => enumFromWireValue(readRequired(json, key, path), '$path.$key', wireValues);
