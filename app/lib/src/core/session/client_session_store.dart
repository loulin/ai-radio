import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'uuid_v4.dart';

/// Persists the anonymous client session id used for rate limits and
/// "is this my request" checks. It is an association id, not a credential.
class ClientSessionStore {
  ClientSessionStore(this._preferences, {this.random});

  static const String storageKey = 'ai_radio_client_session_id';

  final SharedPreferences _preferences;
  final Random? random;

  /// Returns the persisted id when it is already a valid UUID v4.
  String? peek() {
    final value = _preferences.getString(storageKey);
    if (value == null || !isValidUuidV4(value)) return null;
    return value;
  }

  /// Reads the persisted id or generates and persists a fresh UUID v4.
  Future<String> getOrCreate() async {
    final existing = peek();
    if (existing != null) return existing;

    final generated = generateUuidV4(random);
    final saved = await _preferences.setString(storageKey, generated);
    if (!saved) {
      throw StateError('Could not persist $storageKey');
    }
    return generated;
  }
}
