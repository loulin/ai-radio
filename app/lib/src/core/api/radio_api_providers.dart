import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_config.dart';
import '../session/session_providers.dart';
import 'radio_api.dart';

/// Shared Dio instance used by the app. Override in tests if preferred.
final Provider<Dio> dioProvider = Provider<Dio>((Ref ref) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: radioConnectTimeout,
      sendTimeout: radioSendTimeout,
      receiveTimeout: radioReceiveTimeout,
    ),
  );
  ref.onDispose(dio.close);
  return dio;
});

/// RadioApi waits for the persistent anonymous session id before it is built.
///
/// Consumers call `await ref.read(radioApiProvider.future)`.
final FutureProvider<RadioApi> radioApiProvider = FutureProvider<RadioApi>((
  Ref ref,
) async {
  final config = ref.watch(effectiveAppConfigProvider);
  final sessionId = await ref.watch(clientSessionIdProvider.future);
  final dio = ref.watch(dioProvider);
  return RadioApi(
    controlBaseUri: config.controlBaseUri,
    roomSlug: config.roomSlug,
    sessionId: sessionId,
    dio: dio,
  );
}, retry: (_, _) => null);

/// Convenience helper for async controller methods.
Future<RadioApi> readRadioApi(Ref ref) => ref.read(radioApiProvider.future);
