import 'dart:async';

import 'package:ai_radio/src/core/launch/guest_session.dart';
import 'package:ai_radio/src/core/launch/launch_api.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/launch_fixtures.dart';

Map<String, dynamic> sessionJson({
  required String token,
  required int expiresAtMs,
  String tokenId = 'token-id-1',
}) {
  return <String, dynamic>{
    'schema_version': 1,
    'guest_token': token,
    'token_id': tokenId,
    'expires_at': DateTime.fromMillisecondsSinceEpoch(
      expiresAtMs,
      isUtc: true,
    ).toIso8601String(),
  };
}

class ThrowingTokenStorage implements GuestTokenStorage {
  int reads = 0;
  int writes = 0;
  int clears = 0;

  @override
  Future<GuestToken?> read() async {
    reads++;
    throw StateError('keychain unavailable');
  }

  @override
  Future<void> write(GuestToken token) async {
    writes++;
    throw StateError('keychain unavailable');
  }

  @override
  Future<void> clear() async {
    clears++;
    throw StateError('keychain unavailable');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GuestSession', () {
    late int nowMs;
    late int issueCount;
    late List<String> issuedTokens;
    late FakeLaunchTransport transport;
    late LaunchApi api;
    late InMemoryGuestTokenStorage storage;
    late GuestSession session;

    setUp(() {
      nowMs = 1800000000000;
      issueCount = 0;
      issuedTokens = <String>[];
      transport = FakeLaunchTransport((LaunchHttpRequest request) async {
        issueCount++;
        final String token = 'guest-token-$issueCount';
        issuedTokens.add(token);
        return jsonResponse(
          200,
          sessionJson(
            token: token,
            tokenId: 'token-$issueCount',
            expiresAtMs: nowMs + 30 * 24 * 3600 * 1000,
          ),
        );
      });
      api = LaunchApi(
        transport: transport,
        apiOrigin: Uri.parse('http://127.0.0.1:3300'),
      );
      storage = InMemoryGuestTokenStorage();
      session = GuestSession(api: api, storage: storage, now: () => nowMs);
    });

    test(
      'ensureToken issues an app session without the web client header',
      () async {
        final String token = await session.ensureToken();
        expect(token, 'guest-token-1');
        expect(issueCount, 1);
        final LaunchHttpRequest request = transport.requests.single;
        expect(request.method, 'POST');
        expect(request.uri.path, '/v1/session');
        expect(
          request.headers.keys.map((String k) => k.toLowerCase()),
          isNot(contains('x-radio-client')),
        );
        expect(request.headers['Content-Type'], contains('application/json'));

        final GuestToken? stored = await storage.read();
        expect(stored, isNotNull);
        expect(stored!.token, 'guest-token-1');
        expect(stored.tokenId, 'token-1');
        expect(stored.expiresAtMs, nowMs + 30 * 24 * 3600 * 1000);
      },
    );

    test('reuses the in-memory token until near expiry', () async {
      await session.ensureToken();
      await session.ensureToken();
      expect(issueCount, 1);

      // 30 days minus a minute → within the 60s refresh skew.
      nowMs += 30 * 24 * 3600 * 1000 - 30000;
      final String refreshed = await session.ensureToken();
      expect(refreshed, 'guest-token-2');
      expect(issueCount, 2);
    });

    test(
      'uses the persisted token across session instances until it expires',
      () async {
        final String first = await session.ensureToken();
        expect(first, 'guest-token-1');

        final GuestSession second = GuestSession(
          api: api,
          storage: storage,
          now: () => nowMs + 1000,
        );
        final String again = await second.ensureToken();
        expect(again, 'guest-token-1');
        expect(issueCount, 1);

        nowMs += 30 * 24 * 3600 * 1000 + 1000;
        final String renewed = await second.ensureToken();
        expect(renewed, 'guest-token-2');
        expect(issueCount, 2);
      },
    );

    test(
      'invalidate clears the token so the next call issues a new one',
      () async {
        await session.ensureToken();
        await session.invalidate();
        expect(await storage.read(), isNull);
        final String next = await session.ensureToken();
        expect(next, 'guest-token-2');
        expect(issueCount, 2);
      },
    );

    test(
      'refreshAfterUnauthorized drops the old token and issues a new one',
      () async {
        await session.ensureToken();
        final String refreshed = await session.refreshAfterUnauthorized();
        expect(refreshed, 'guest-token-2');
        expect(issueCount, 2);
      },
    );

    test(
      'concurrent ensureToken calls share one in-flight session request',
      () async {
        final Completer<LaunchHttpResponse> completer =
            Completer<LaunchHttpResponse>();
        transport = FakeLaunchTransport(
          (LaunchHttpRequest request) => completer.future,
        );
        api = LaunchApi(
          transport: transport,
          apiOrigin: Uri.parse('http://127.0.0.1:3300'),
        );
        session = GuestSession(api: api, storage: storage, now: () => nowMs);

        final Future<String> a = session.ensureToken();
        final Future<String> b = session.ensureToken();
        final Future<String> c = session.ensureToken();
        completer.complete(
          jsonResponse(
            200,
            sessionJson(token: 'shared-token', expiresAtMs: nowMs + 3600000),
          ),
        );
        final List<String> results = await Future.wait<String>(<Future<String>>[
          a,
          b,
          c,
        ]);
        expect(results, everyElement('shared-token'));
        expect(transport.requests.length, 1);

        // A later call still reuses the shared token without another request.
        expect(await session.ensureToken(), 'shared-token');
        expect(transport.requests.length, 1);
      },
    );

    test('rejects an already-expired token from the server', () async {
      transport = FakeLaunchTransport((LaunchHttpRequest request) async {
        return jsonResponse(
          200,
          sessionJson(token: 'expired-token', expiresAtMs: nowMs - 1000),
        );
      });
      api = LaunchApi(
        transport: transport,
        apiOrigin: Uri.parse('http://127.0.0.1:3300'),
      );
      session = GuestSession(api: api, storage: storage, now: () => nowMs);
      await expectLater(session.ensureToken(), throwsFormatException);
      expect(await storage.read(), isNull);
    });

    test('peekToken never performs a network request', () async {
      expect(await session.peekToken(), isNull);
      expect(transport.requests, isEmpty);
      await session.ensureToken();
      expect(await session.peekToken(), 'guest-token-1');
      expect(transport.requests.length, 1);

      nowMs += 31 * 24 * 3600 * 1000;
      expect(await session.peekToken(), isNull);
      expect(transport.requests.length, 1);
    });
  });

  group('Guest token storage resilience', () {
    test(
      'falls back to memory when the secure storage plugin throws',
      () async {
        final ThrowingTokenStorage primary = ThrowingTokenStorage();
        final ResilientGuestTokenStorage resilient = ResilientGuestTokenStorage(
          primary: primary,
        );
        final GuestToken token = GuestToken(
          token: 'abc',
          tokenId: 'tid',
          expiresAtMs: 9999999999999,
        );
        await resilient.write(token);
        expect(resilient.usingFallback, isTrue);
        expect(primary.writes, 1);
        final GuestToken? read = await resilient.read();
        expect(read?.token, 'abc');
        await resilient.clear();
        expect(await resilient.read(), isNull);
      },
    );

    test('reads from primary and mirrors into memory when it works', () async {
      final InMemoryGuestTokenStorage primary = InMemoryGuestTokenStorage();
      final GuestToken token = GuestToken(
        token: 'securely-stored',
        tokenId: 'tid',
        expiresAtMs: 9999999999999,
      );
      await primary.write(token);
      final ResilientGuestTokenStorage resilient = ResilientGuestTokenStorage(
        primary: primary,
      );
      expect((await resilient.read())?.token, 'securely-stored');
      expect(resilient.usingFallback, isFalse);
    });

    test(
      'default secure storage gracefully falls back in the test VM',
      () async {
        final ResilientGuestTokenStorage resilient =
            ResilientGuestTokenStorage();
        final GuestToken token = GuestToken(
          token: 'vm-token',
          tokenId: 'tid',
          expiresAtMs: 9999999999999,
        );
        await resilient.write(token);
        expect((await resilient.read())?.token, 'vm-token');
      },
    );

    test('GuestSession still returns a token when storage fails', () async {
      int issued = 0;
      final FakeLaunchTransport transport = FakeLaunchTransport((
        LaunchHttpRequest request,
      ) async {
        issued++;
        return jsonResponse(
          200,
          sessionJson(token: 'mem-$issued', expiresAtMs: 9000000000000),
        );
      });
      final GuestSession session = GuestSession(
        api: LaunchApi(
          transport: transport,
          apiOrigin: Uri.parse('http://127.0.0.1:3300'),
        ),
        storage: ResilientGuestTokenStorage(primary: ThrowingTokenStorage()),
        now: () => 1000,
      );
      expect(await session.ensureToken(), 'mem-1');
      expect(await session.ensureToken(), 'mem-1');
      expect(issued, 1);
    });
  });
}
