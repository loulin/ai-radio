import 'dart:async';
import 'dart:math' show Random;

import 'package:ai_radio/src/core/launch/launch_api.dart';
import 'package:ai_radio/src/core/launch/launch_flags.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/launch_fixtures.dart';

LaunchConfigResponse _ok(Map<String, dynamic> json, {String? etag}) =>
    LaunchConfigResponse(json: json, etag: etag);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('LaunchFlags model', () {
    test(
      'safe defaults enable only zero-cost capabilities and use a 60s TTL',
      () {
        final LaunchFlags flags = LaunchFlags.safeDefault();
        expect(flags.schemaVersion, 1);
        expect(flags.ttlSec, 60);
        expect(flags.effectiveTtlSec, 60);
        expect(flags.radioPlayback.enabled, isTrue);
        expect(flags.textSongRequest.enabled, isTrue);
        expect(flags.textSongRequest.mode, 'library_match');
        expect(flags.liveSongGeneration.enabled, isFalse);
        expect(flags.voiceCallIn.enabled, isFalse);
        expect(flags.privateRoom.enabled, isFalse);
        expect(flags.reportButton.enabled, isTrue);
        expect(flags.libraryBrowse.enabled, isTrue);
        expect(flags.maintenance, isNull);
        expect(flags.release, isNull);
        expect(flags.textSongRequestAvailable, isTrue);
        expect(flags.reportAvailable, isTrue);
        expect(flags.libraryAvailable, isTrue);
        expect(flags.liveSongGenerationAvailable, isFalse);
      },
    );

    test('parses the full config document and round-trips toJson', () {
      final LaunchFlags flags = LaunchFlags.parse(
        configJson(
          flagsVersion: 9,
          ttlSec: 120,
          liveSongGeneration: true,
          workerOnline: true,
        ),
      );
      expect(flags.flagsVersion, 9);
      expect(flags.ttlSec, 120);
      expect(flags.liveSongGenerationAvailable, isTrue);
      expect(flags.modelProvider, 'ace_music_v1_flash');
      expect(
        (flags.toJson()['flags'] as Map<String, dynamic>)['text_song_request'],
        <String, dynamic>{'enabled': true, 'mode': 'library_match'},
      );
      expect(LaunchFlags.parse(flags.toJson()).toJson(), flags.toJson());
    });

    test('parses text_song_request when removed quota field is absent', () {
      final Map<String, dynamic> json = configJson();
      final Map<String, dynamic> flags =
          (json['flags'] as Map<String, dynamic>)['text_song_request']
              as Map<String, dynamic>;
      expect(flags.containsKey('max_per_token_per_day'), isFalse);

      final LaunchFlags parsed = LaunchFlags.parse(json);
      expect(parsed.textSongRequest.enabled, isTrue);
      expect(parsed.textSongRequest.mode, 'library_match');
      expect(
        (parsed.toJson()['flags'] as Map<String, dynamic>)['text_song_request'],
        <String, dynamic>{'enabled': true, 'mode': 'library_match'},
      );
    });

    test(
      'parses dynamic maintenance and release, and tolerates their absence',
      () {
        final LaunchFlags legacy = LaunchFlags.parse(configJson());
        expect(legacy.maintenance, isNull);
        expect(legacy.release, isNull);

        final LaunchFlags dynamic = LaunchFlags.parse(
          configJson(
            maintenance: true,
            maintenanceMessage: 'Back at 03:00.',
            minSupportedVersion: '1.2.0',
            latestVersion: '1.4.0',
          ),
        );
        expect(dynamic.maintenance!.enabled, isTrue);
        expect(dynamic.maintenance!.message, 'Back at 03:00.');
        expect(dynamic.release!.minSupportedVersion, '1.2.0');
        expect(dynamic.release!.latestVersion, '1.4.0');
        final LaunchFlags round = LaunchFlags.parse(dynamic.toJson());
        expect(round.maintenance!.enabled, isTrue);
        expect(round.release!.minSupportedVersion, '1.2.0');
      },
    );

    test('parses optional release store URLs and rejects invalid ones', () {
      final Map<String, dynamic> json = configJson(
        minSupportedVersion: '1.2.0',
        latestVersion: '1.4.0',
      );
      final Map<String, dynamic> release =
          json['release'] as Map<String, dynamic>;
      release['ios_store_url'] = 'https://apps.apple.com/app/id123';
      release['android_store_url'] =
          'https://play.google.com/store/apps/details?id=com.example';
      final LaunchFlags flags = LaunchFlags.parse(json);
      expect(flags.release!.iosStoreUrl, 'https://apps.apple.com/app/id123');
      expect(
        flags.release!.androidStoreUrl,
        'https://play.google.com/store/apps/details?id=com.example',
      );
      final LaunchFlags round = LaunchFlags.parse(flags.toJson());
      expect(round.release!.iosStoreUrl, flags.release!.iosStoreUrl);
      expect(round.release!.androidStoreUrl, flags.release!.androidStoreUrl);

      release['ios_store_url'] = '';
      release['android_store_url'] = '';
      expect(LaunchFlags.parse(json).release!.iosStoreUrl, isNull);
      expect(LaunchFlags.parse(json).release!.androidStoreUrl, isNull);

      release['ios_store_url'] = 'http://insecure.example/app';
      expect(() => LaunchFlags.parse(json), throwsFormatException);
    });

    test('effective TTL never drops below 60 seconds', () {
      expect(LaunchFlags.parse(configJson(ttlSec: 15)).effectiveTtlSec, 60);
      expect(LaunchFlags.parse(configJson(ttlSec: 60)).effectiveTtlSec, 60);
      expect(LaunchFlags.parse(configJson(ttlSec: 300)).effectiveTtlSec, 300);
    });

    test('rejects malformed config payloads', () {
      expect(() => LaunchFlags.parse(null), throwsFormatException);
      expect(
        () => LaunchFlags.parse(configJson()..['schema_version'] = 2),
        throwsFormatException,
      );
      expect(
        () => LaunchFlags.parse(configJson(ttlSec: 0)),
        throwsFormatException,
      );
      expect(
        () => LaunchFlags.parse(configJson()..remove('flags')),
        throwsFormatException,
      );
      expect(
        () => LaunchFlags.parse(configJson()..remove('kill_switch')),
        throwsFormatException,
      );
      final Map<String, dynamic> badMaintenance = configJson();
      badMaintenance['maintenance'] = <String, dynamic>{
        'enabled': 'yes',
        'message': '',
      };
      expect(() => LaunchFlags.parse(badMaintenance), throwsFormatException);
    });
  });

  group('LaunchFlagsSyncPolicy', () {
    test('refreshes every 60s when TTL is 60s and never faster than 60s', () {
      final LaunchFlagsSyncPolicy policy = LaunchFlagsSyncPolicy(
        random: Random(1),
      );
      expect(
        policy.refreshIntervalFor(LaunchFlags.safeDefault()),
        const Duration(seconds: 60),
      );
      expect(
        policy.refreshIntervalFor(LaunchFlags.parse(configJson(ttlSec: 30))),
        const Duration(seconds: 60),
      );
      expect(
        policy.refreshIntervalFor(LaunchFlags.parse(configJson(ttlSec: 300))),
        const Duration(seconds: 300),
      );
    });

    test('backoff steps are 5s → 15s → 30s → 60s with jitter and a cap', () {
      final LaunchFlagsSyncPolicy policy = LaunchFlagsSyncPolicy(
        random: Random(7),
      );
      const List<int> bases = <int>[5, 15, 30, 60, 60];
      for (int failures = 1; failures <= 6; failures++) {
        final Duration delay = policy.backoffFor(failures);
        final int base = bases[(failures - 1).clamp(0, bases.length - 1)];
        expect(delay.inMilliseconds, lessThanOrEqualTo(base * 1000));
        expect(delay.inMilliseconds, greaterThanOrEqualTo((base * 800)));
      }
    });
  });

  group('LaunchFlagsRepository cache-first + ETag', () {
    test(
      'loads cache immediately without network and revalidates with If-None-Match',
      () async {
        int now = 5000000;
        final LaunchFlagsRepository first = LaunchFlagsRepository(
          fetchConfig: ({String? etag}) async =>
              _ok(configJson(flagsVersion: 4, ttlSec: 60), etag: '"e1"'),
          now: () => now,
        );
        final FlagsSnapshot initial = await first.loadInitial();
        expect(initial.source, FlagsSource.network);
        expect(initial.etag, '"e1"');

        int calls = 0;
        String? seenEtag;
        final LaunchFlagsRepository second = LaunchFlagsRepository(
          fetchConfig: ({String? etag}) async {
            calls++;
            seenEtag = etag;
            if (etag == '"e1"') {
              return const LaunchConfigResponse(
                etag: '"e1"',
                notModified: true,
              );
            }
            return _ok(configJson(flagsVersion: 99));
          },
          now: () => now + 90000,
        );
        final FlagsSnapshot fromCache = await second.loadInitial();
        expect(
          calls,
          0,
          reason: 'cold start must use the last good cache first',
        );
        expect(fromCache.source, FlagsSource.cache);
        expect(fromCache.flags.flagsVersion, 4);
        expect(fromCache.stale, isTrue);

        final FlagsSnapshot touched = await second.refresh();
        expect(calls, 1);
        expect(seenEtag, '"e1"');
        expect(touched.flags.flagsVersion, 4);
        expect(touched.fetchedAtMs, now + 90000);
        expect(touched.stale, isFalse);
        expect(touched.etag, '"e1"');
        final FlagsSnapshot stored = (await const LaunchFlagsStore().read())!;
        expect(stored.etag, '"e1"');
        expect(stored.fetchedAtMs, now + 90000);
      },
    );

    test('a 200 response replaces the cached config and its ETag', () async {
      int now = 1000;
      final LaunchFlagsRepository repo = LaunchFlagsRepository(
        fetchConfig: ({String? etag}) async => etag == '"a"'
            ? _ok(configJson(flagsVersion: 8, maintenance: true), etag: '"b"')
            : _ok(configJson(flagsVersion: 5), etag: '"a"'),
        now: () => now,
      );
      final FlagsSnapshot first = await repo.loadInitial();
      expect(first.flags.flagsVersion, 5);
      now += 30000;
      final FlagsSnapshot second = await repo.refresh();
      expect(second.flags.flagsVersion, 8);
      expect(second.flags.maintenance!.enabled, isTrue);
      expect(second.etag, '"b"');
    });

    test('concurrent refresh calls share one in-flight request', () async {
      final Completer<LaunchConfigResponse> gate =
          Completer<LaunchConfigResponse>();
      int calls = 0;
      final LaunchFlagsRepository repo = LaunchFlagsRepository(
        fetchConfig: ({String? etag}) {
          calls++;
          return gate.future;
        },
        now: () => 1000,
      );
      final Future<FlagsSnapshot> first = repo.refresh();
      final Future<FlagsSnapshot> second = repo.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(calls, 1);
      gate.complete(_ok(configJson(flagsVersion: 6), etag: '"z"'));
      final FlagsSnapshot a = await first;
      final FlagsSnapshot b = await second;
      expect(a.flags.flagsVersion, 6);
      expect(b.flags.flagsVersion, 6);
      expect(calls, 1);
      await repo.refresh();
      expect(
        calls,
        2,
        reason: 'a finished request must not block later refreshes',
      );
    });

    test(
      'offline keeps the last good config and counts failures; no cache falls back safely',
      () async {
        int now = 7000000;
        bool fail = false;
        final LaunchFlagsRepository repo = LaunchFlagsRepository(
          fetchConfig: ({String? etag}) async {
            if (fail) throw Exception('offline');
            return _ok(configJson(flagsVersion: 5, ttlSec: 60), etag: '"x"');
          },
          now: () => now,
        );
        await repo.loadInitial();
        fail = true;
        now += 90000;
        await expectLater(repo.refresh(), throwsA(isA<Exception>()));
        expect(repo.failureCount, 1);
        final FlagsSnapshot kept = (await repo.cached())!;
        expect(kept.flags.flagsVersion, 5);
        expect(kept.source, FlagsSource.network);
        expect(kept.stale, isTrue);

        SharedPreferences.setMockInitialValues(<String, Object>{});
        final LaunchFlagsRepository cold = LaunchFlagsRepository(
          fetchConfig: ({String? etag}) async => throw Exception('offline'),
          now: () => 1000,
        );
        final FlagsSnapshot safe = await cold.loadInitial();
        expect(safe.source, FlagsSource.safeDefault);
        expect(safe.stale, isTrue);
        expect(safe.flags.flagsVersion, 0);
        expect(safe.flags.liveSongGeneration.enabled, isFalse);
      },
    );

    test(
      'corrupt cache is ignored and safe defaults apply on failure',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          launchFlagsCacheKey:
              '{"fetched_at_ms": 1, "config": {"schema_version": 9}}',
        });
        final LaunchFlagsRepository repo = LaunchFlagsRepository(
          fetchConfig: ({String? etag}) async => throw Exception('offline'),
          now: () => 1000,
        );
        final FlagsSnapshot snapshot = await repo.loadInitial();
        expect(snapshot.source, FlagsSource.safeDefault);
      },
    );
  });
}
