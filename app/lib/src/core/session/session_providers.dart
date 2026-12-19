import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'client_session_store.dart';

/// Override in tests / bootstrap when a SharedPreferences instance is already
/// available. Otherwise the provider lazily loads the shared instance.
final FutureProvider<SharedPreferences> sharedPreferencesProvider =
    FutureProvider<SharedPreferences>(
      (Ref ref) async => SharedPreferences.getInstance(),
      retry: (_, _) => null,
    );

final FutureProvider<ClientSessionStore> clientSessionStoreProvider =
    FutureProvider<ClientSessionStore>((Ref ref) async {
      final preferences = await ref.watch(sharedPreferencesProvider.future);
      return ClientSessionStore(preferences);
    }, retry: (_, _) => null);

/// The anonymous X-Client-Session-Id value used by every control request.
final FutureProvider<String> clientSessionIdProvider = FutureProvider<String>((
  Ref ref,
) async {
  final store = await ref.watch(clientSessionStoreProvider.future);
  return store.getOrCreate();
}, retry: (_, _) => null);
