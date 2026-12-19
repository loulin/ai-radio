import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'launch_api.dart';
import 'launch_json.dart';

/// Anonymous guest bearer token issued by `POST /v1/session`.
@immutable
class GuestToken {
  const GuestToken({
    required this.token,
    required this.tokenId,
    required this.expiresAtMs,
  });

  final String token;
  final String tokenId;
  final int expiresAtMs;

  bool isExpiredAt(int nowMs, {int skewMs = 0}) =>
      expiresAtMs - skewMs <= nowMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'guest_token': token,
    'token_id': tokenId,
    'expires_at_ms': expiresAtMs,
  };

  factory GuestToken.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'guest_token');
    final String token = launchJsonString(map, 'guest_token');
    if (token.trim().isEmpty) {
      throw const FormatException('guest_token.guest_token must not be empty');
    }
    return GuestToken(
      token: token,
      tokenId: launchJsonString(map, 'token_id'),
      expiresAtMs: launchJsonInt(map, 'expires_at_ms'),
    );
  }
}

/// Storage port for the guest token.
abstract interface class GuestTokenStorage {
  Future<GuestToken?> read();
  Future<void> write(GuestToken token);
  Future<void> clear();
}

class InMemoryGuestTokenStorage implements GuestTokenStorage {
  GuestToken? _token;

  @override
  Future<GuestToken?> read() async => _token;

  @override
  Future<void> write(GuestToken token) async {
    _token = token;
  }

  @override
  Future<void> clear() async {
    _token = null;
  }
}

/// Keychain / Android Keystore backed storage for the guest bearer token.
class SecureGuestTokenStorage implements GuestTokenStorage {
  SecureGuestTokenStorage({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const String key = 'ai_radio_guest_token_v1';
  final FlutterSecureStorage _storage;

  @override
  Future<GuestToken?> read() async {
    final String? raw = await _storage.read(key: key);
    if (raw == null || raw.isEmpty) return null;
    try {
      return GuestToken.fromJson(jsonDecode(raw));
    } catch (_) {
      await _storage.delete(key: key);
      return null;
    }
  }

  @override
  Future<void> write(GuestToken token) async {
    await _storage.write(key: key, value: jsonEncode(token.toJson()));
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: key);
  }
}

/// Uses secure storage when the platform plugin is available and falls back
/// to an in-process store if the keystore/keychain rejects a call.
class ResilientGuestTokenStorage implements GuestTokenStorage {
  ResilientGuestTokenStorage({
    GuestTokenStorage? primary,
    InMemoryGuestTokenStorage? fallback,
  }) : primary = primary ?? SecureGuestTokenStorage(),
       _fallback = fallback ?? InMemoryGuestTokenStorage();

  final GuestTokenStorage primary;
  final InMemoryGuestTokenStorage _fallback;
  bool _usingFallback = false;

  /// True when the last operation had to use the in-memory fallback.
  bool get usingFallback => _usingFallback;

  @override
  Future<GuestToken?> read() async {
    if (!_usingFallback) {
      try {
        final GuestToken? token = await primary.read();
        if (token != null) {
          await _fallback.write(token);
          return token;
        }
      } catch (_) {
        _usingFallback = true;
      }
    }
    return _fallback.read();
  }

  @override
  Future<void> write(GuestToken token) async {
    await _fallback.write(token);
    if (_usingFallback) return;
    try {
      await primary.write(token);
    } catch (_) {
      _usingFallback = true;
    }
  }

  @override
  Future<void> clear() async {
    await _fallback.clear();
    if (_usingFallback) return;
    try {
      await primary.clear();
    } catch (_) {
      _usingFallback = true;
    }
  }
}

/// Lazily issues, stores and refreshes the anonymous guest token.
///
/// Concurrent callers share one in-flight session request. A token is
/// refreshed when it is within [refreshSkewMs] of expiry or after the API
/// rejects it with 401 ([invalidate] then [ensureToken]).
class GuestSession {
  GuestSession({
    required this.api,
    required this.storage,
    int Function()? now,
    this.refreshSkewMs = 60 * 1000,
  }) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final LaunchApi api;
  final GuestTokenStorage storage;
  final int Function() _now;
  final int refreshSkewMs;

  GuestToken? _cached;
  Future<String>? _inFlight;

  Future<String> ensureToken({bool forceRefresh = false}) {
    final Future<String>? existing = _inFlight;
    if (existing != null) return existing;
    final Future<String> future = _ensureToken(forceRefresh);
    _inFlight = future;
    return future.whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
    });
  }

  Future<String> _ensureToken(bool forceRefresh) async {
    final int nowMs = _now();
    if (!forceRefresh) {
      final GuestToken? cached = _cached;
      if (cached != null && !cached.isExpiredAt(nowMs, skewMs: refreshSkewMs)) {
        return cached.token;
      }
      try {
        final GuestToken? stored = await storage.read();
        if (stored != null) {
          _cached = stored;
          if (!stored.isExpiredAt(nowMs, skewMs: refreshSkewMs)) {
            return stored.token;
          }
        }
      } catch (_) {
        // Storage failures fall through to a fresh session.
      }
    }

    final SessionIssue issue = await api.issueSession();
    final GuestToken token = GuestToken(
      token: issue.guestToken,
      tokenId: issue.tokenId,
      expiresAtMs: issue.expiresAtMs,
    );
    if (token.isExpiredAt(_now())) {
      throw const FormatException('Session response contained an expired token');
    }
    _cached = token;
    try {
      await storage.write(token);
    } catch (_) {
      // The in-memory token still serves this process.
    }
    return token.token;
  }

  /// Returns a cached token without making a network request, if one exists.
  Future<String?> peekToken() async {
    final GuestToken? cached = _cached;
    if (cached != null && !cached.isExpiredAt(_now())) return cached.token;
    try {
      final GuestToken? stored = await storage.read();
      if (stored == null) return null;
      _cached = stored;
      if (stored.isExpiredAt(_now())) return null;
      return stored.token;
    } catch (_) {
      return null;
    }
  }

  /// Drops the current token after an authentication failure.
  Future<void> invalidate() async {
    _cached = null;
    try {
      await storage.clear();
    } catch (_) {
      // Ignore; the in-memory token is already cleared.
    }
  }

  Future<String> refreshAfterUnauthorized() async {
    await invalidate();
    return ensureToken(forceRefresh: true);
  }
}

final guestTokenStorageProvider = Provider<GuestTokenStorage>((Ref ref) {
  return ResilientGuestTokenStorage();
});

final guestSessionProvider = FutureProvider<GuestSession>((Ref ref) async {
  final LaunchApi api = await ref.watch(launchApiProvider.future);
  return GuestSession(api: api, storage: ref.watch(guestTokenStorageProvider));
});
