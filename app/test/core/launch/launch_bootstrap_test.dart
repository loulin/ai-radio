import 'dart:async';

import 'package:ai_radio/src/core/launch/launch_bootstrap.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/launch_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('LaunchEnvironment', () {
    test('debug defaults target local 127.0.0.1 stack', () {
      final LaunchEnvironment env = LaunchEnvironment.fromEnvironment(
        environment: const <String, String>{},
        isRelease: false,
      );
      expect(
        env.bootstrapUrl.toString(),
        'http://127.0.0.1:3320/bootstrap.json',
      );
      expect(env.apiOrigin.toString(), 'http://127.0.0.1:3300');
      expect(env.cdnOrigin.toString(), 'http://127.0.0.1:3300');
      expect(env.webOrigin.toString(), 'http://127.0.0.1:3320');
      expect(env.isRelease, isFalse);
    });

    test('release defaults use production HTTPS origins', () {
      final LaunchEnvironment env = LaunchEnvironment.fromEnvironment(
        environment: const <String, String>{},
        isRelease: true,
      );
      expect(
        env.bootstrapUrl.toString(),
        'https://radio.lodejs.org/bootstrap.json',
      );
      expect(env.apiOrigin.toString(), 'https://radio-api.lodejs.org');
      expect(env.cdnOrigin.toString(), 'https://radio-cdn.lodejs.org');
      expect(env.webOrigin.toString(), 'https://radio.lodejs.org');
      expect(env.isRelease, isTrue);
    });

    test('compile-time overrides replace defaults', () {
      final LaunchEnvironment env = LaunchEnvironment.fromEnvironment(
        environment: const <String, String>{
          'AI_RADIO_BOOTSTRAP_URL': 'http://192.168.1.20:3320/bootstrap.json',
          'AI_RADIO_API_ORIGIN': 'http://192.168.1.20:3300/',
          'AI_RADIO_CDN_ORIGIN': 'http://192.168.1.20:3301',
          'AI_RADIO_WEB_ORIGIN': 'http://192.168.1.20:3320',
        },
        isRelease: false,
      );
      expect(
        env.bootstrapUrl.toString(),
        'http://192.168.1.20:3320/bootstrap.json',
      );
      expect(env.apiOrigin.toString(), 'http://192.168.1.20:3300');
      expect(env.cdnOrigin.toString(), 'http://192.168.1.20:3301');
      expect(env.webOrigin.toString(), 'http://192.168.1.20:3320');
    });

    test('release build rejects cleartext overrides', () {
      expect(
        () => LaunchEnvironment.fromEnvironment(
          environment: const <String, String>{
            'AI_RADIO_API_ORIGIN': 'http://radio-api.lodejs.org',
          },
          isRelease: true,
        ),
        throwsFormatException,
      );
    });

    test('rejects origins with a path, query, fragment or credentials', () {
      for (final String bad in <String>[
        'http://example.com/base',
        'http://example.com?x=1',
        'http://user:pass@example.com',
        'ftp://example.com',
        'not-a-url',
      ]) {
        expect(
          () => LaunchEnvironment.fromEnvironment(
            environment: <String, String>{'AI_RADIO_API_ORIGIN': bad},
            isRelease: false,
          ),
          throwsFormatException,
          reason: bad,
        );
      }
    });
  });

  group('LaunchBootstrap validation', () {
    test('parses a valid bootstrap document', () {
      final LaunchBootstrap b = LaunchBootstrap.parse(
        bootstrapJson(
          apiOrigin: 'https://radio-api.lodejs.org',
          cdnOrigin: 'https://radio-cdn.lodejs.org',
          webOrigin: 'https://radio.lodejs.org',
        ),
        requireHttps: true,
      );
      expect(b.schemaVersion, 1);
      expect(b.apiOrigin.toString(), 'https://radio-api.lodejs.org');
      expect(b.cdnOrigin.toString(), 'https://radio-cdn.lodejs.org');
      expect(b.webOrigin.toString(), 'https://radio.lodejs.org');
      expect(b.privacyPolicyUrl.toString(), 'https://radio.lodejs.org/privacy');
      expect(b.termsOfUseUrl.toString(), 'https://radio.lodejs.org/terms');
      expect(b.supportEmail, 'radio-support@lodejs.org');
      expect(b.minSupportedVersion, '1.0.0');
      expect(b.latestVersion, '1.0.0');
      expect(b.maintenanceEnabled, isFalse);
      expect(
        b.fallbackPlaylistUrl.toString(),
        'https://radio-api.lodejs.org/manifests/fallback.json',
      );
      expect(
        b.updatedAtMs,
        DateTime.utc(2026, 12, 18, 12).millisecondsSinceEpoch,
      );
      expect(
        b.cdnUrlFor('/tracks/a.m4a').toString(),
        'https://radio-cdn.lodejs.org/tracks/a.m4a',
      );
    });

    test('round-trips through toJson', () {
      final LaunchBootstrap original = LaunchBootstrap.parse(bootstrapJson());
      final LaunchBootstrap again = LaunchBootstrap.parse(original.toJson());
      expect(again.toJson(), original.toJson());
    });

    test('rejects malformed documents explicitly', () {
      Map<String, dynamic> base() => bootstrapJson();

      expect(() => LaunchBootstrap.parse('nope'), throwsFormatException);

      final Map<String, dynamic> schema = base()..['schema_version'] = 2;
      expect(() => LaunchBootstrap.parse(schema), throwsFormatException);

      final Map<String, dynamic> badApi = base()..['api_origin'] = 'ftp://x';
      expect(() => LaunchBootstrap.parse(badApi), throwsFormatException);

      final Map<String, dynamic> noHost = base()..['cdn_origin'] = 'https://';
      expect(() => LaunchBootstrap.parse(noHost), throwsFormatException);

      final Map<String, dynamic> pathOrigin = base()
        ..['web_origin'] = 'http://x/y';
      expect(() => LaunchBootstrap.parse(pathOrigin), throwsFormatException);

      final Map<String, dynamic> badLegal = base();
      (badLegal['legal'] as Map<String, dynamic>)['privacy_url'] = 'not a url';
      expect(() => LaunchBootstrap.parse(badLegal), throwsFormatException);

      final Map<String, dynamic> badEmail = base();
      (badEmail['legal'] as Map<String, dynamic>)['support_email'] =
          'not-an-email';
      expect(() => LaunchBootstrap.parse(badEmail), throwsFormatException);

      final Map<String, dynamic> badVersion = base()..['latest_version'] = 'v1';
      expect(() => LaunchBootstrap.parse(badVersion), throwsFormatException);

      final Map<String, dynamic> badFallback = base()
        ..['fallback_playlist_url'] = 'relative/path.json';
      expect(() => LaunchBootstrap.parse(badFallback), throwsFormatException);

      final Map<String, dynamic> noMaintenance = base()..remove('maintenance');
      expect(() => LaunchBootstrap.parse(noMaintenance), throwsFormatException);

      final Map<String, dynamic> wrongType = base();
      (wrongType['maintenance'] as Map<String, dynamic>)['enabled'] = 'no';
      expect(() => LaunchBootstrap.parse(wrongType), throwsFormatException);
    });

    test('release validation requires https for every URL', () {
      expect(
        () => LaunchBootstrap.parse(bootstrapJson(), requireHttps: true),
        throwsFormatException,
      );
      expect(
        () => LaunchBootstrap.parse(
          bootstrapJson(
            apiOrigin: 'https://radio-api.lodejs.org',
            cdnOrigin: 'https://radio-cdn.lodejs.org',
            webOrigin: 'https://radio.lodejs.org',
          ),
          requireHttps: true,
        ),
        returnsNormally,
      );
    });

    test(
      'requiresUpdate compares the installed version to min_supported_version',
      () {
        LaunchBootstrap withMin(String min) =>
            LaunchBootstrap.parse(bootstrapJson(minSupportedVersion: min));
        expect(withMin('1.0.0').requiresUpdate, isFalse);
        expect(withMin('0.9.9').requiresUpdate, isFalse);
        expect(withMin('1.0.1').requiresUpdate, isTrue);
        expect(withMin('2.0.0').requiresUpdate, isTrue);
        expect(compareLaunchVersions('1.0.0', '1.0.0'), 0);
        expect(compareLaunchVersions('1.0.0', '1.2.0'), lessThan(0));
        expect(compareLaunchVersions('2.0.0', '1.9.9'), greaterThan(0));
        expect(compareLaunchVersions('1.0.0', '1.0.0-beta'), 0);
      },
    );

    test(
      'built-in fallback is contract-shaped and uses CDN origin for fallback playlist',
      () {
        final LaunchEnvironment env = LaunchEnvironment.fromEnvironment(
          environment: const <String, String>{
            'AI_RADIO_API_ORIGIN': LaunchEnvironment.debugApiOrigin,
            'AI_RADIO_CDN_ORIGIN': 'http://192.168.1.20:3301',
            'AI_RADIO_WEB_ORIGIN': LaunchEnvironment.debugWebOrigin,
          },
          isRelease: false,
        );
        final LaunchBootstrap b = builtinFallbackBootstrap(env);
        expect(b.schemaVersion, 1);
        expect(b.apiOrigin, env.apiOrigin);
        expect(b.cdnOrigin, env.cdnOrigin);
        expect(b.webOrigin, env.webOrigin);
        expect(b.privacyPolicyUrl, joinLaunchUrl(env.webOrigin, '/privacy'));
        expect(b.termsOfUseUrl, joinLaunchUrl(env.webOrigin, '/terms'));
        expect(b.supportEmail, launchDefaultSupportEmail);
        expect(b.maintenanceEnabled, isFalse);
        expect(
          b.fallbackPlaylistUrl,
          joinLaunchUrl(env.cdnOrigin, '/manifests/fallback.json'),
        );
        expect(b.requiresUpdate, isFalse);
        expect(LaunchBootstrap.parse(b.toJson()).toJson(), b.toJson());
      },
    );

    test('joinLaunchUrl keeps origin paths and normalises slashes', () {
      expect(
        joinLaunchUrl(
          Uri.parse('https://radio-api.lodejs.org'),
          '/v1/config',
        ).toString(),
        'https://radio-api.lodejs.org/v1/config',
      );
      expect(
        joinLaunchUrl(Uri.parse('https://x.test/base'), 'v1/config').toString(),
        'https://x.test/base/v1/config',
      );
    });
  });

  group('LaunchBootstrapRepository', () {
    LaunchEnvironment debugEnv() => LaunchEnvironment.fromEnvironment(
      environment: const <String, String>{},
      isRelease: false,
    );

    test(
      'network success returns network source and writes the cache',
      () async {
        final LaunchBootstrapRepository repo = LaunchBootstrapRepository(
          environment: debugEnv(),
          fetcher: FakeBootstrapFetcher(
            (Uri url) async => bootstrapJson(
              apiOrigin: 'http://10.0.0.5:3300',
              cdnOrigin: 'http://10.0.0.5:3300',
              webOrigin: 'http://10.0.0.5:3320',
            ),
          ),
        );
        final BootstrapResolution resolution = await repo.load();
        expect(resolution.source, BootstrapSource.network);
        expect(
          resolution.bootstrap.apiOrigin.toString(),
          'http://10.0.0.5:3300',
        );
        final LaunchBootstrap? cached = await LaunchBootstrapStore().read();
        expect(cached, isNotNull);
        expect(cached!.apiOrigin.toString(), 'http://10.0.0.5:3300');
        expect(cached.privacyPolicyUrl.toString(), 'http://10.0.0.5:3320/privacy');
      },
    );

    test('network timeout/failure falls back to the cached document', () async {
      await LaunchBootstrapStore().write(
        LaunchBootstrap.parse(
          bootstrapJson(
            apiOrigin: 'http://10.9.9.9:3300',
            cdnOrigin: 'http://10.9.9.9:3300',
            webOrigin: 'http://10.9.9.9:3320',
          ),
        ),
      );
      int calls = 0;
      final LaunchBootstrapRepository repo = LaunchBootstrapRepository(
        environment: debugEnv(),
        fetcher: FakeBootstrapFetcher((Uri url) async {
          calls++;
          throw TimeoutException('bootstrap timed out');
        }),
      );
      final BootstrapResolution resolution = await repo.load();
      expect(calls, 1);
      expect(resolution.source, BootstrapSource.cache);
      expect(resolution.bootstrap.apiOrigin.toString(), 'http://10.9.9.9:3300');
    });

    test(
      'network failure with corrupt cache uses the built-in fallback',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          LaunchBootstrapStore.key: '{not-json',
        });
        final LaunchBootstrapRepository repo = LaunchBootstrapRepository(
          environment: debugEnv(),
          fetcher: FakeBootstrapFetcher(
            (Uri url) async => throw Exception('offline'),
          ),
        );
        final BootstrapResolution resolution = await repo.load();
        expect(resolution.source, BootstrapSource.fallback);
        expect(
          resolution.bootstrap.apiOrigin.toString(),
          'http://127.0.0.1:3300',
        );
        expect(
          resolution.bootstrap.fallbackPlaylistUrl.toString(),
          'http://127.0.0.1:3300/manifests/fallback.json',
        );
      },
    );

    test('invalid network payload is ignored in favour of cache', () async {
      await LaunchBootstrapStore().write(
        LaunchBootstrap.parse(bootstrapJson()),
      );
      final LaunchBootstrapRepository repo = LaunchBootstrapRepository(
        environment: debugEnv(),
        fetcher: FakeBootstrapFetcher(
          (Uri url) async => <String, dynamic>{'schema_version': 99},
        ),
      );
      final BootstrapResolution resolution = await repo.load();
      expect(resolution.source, BootstrapSource.cache);
      expect(resolution.bootstrap.schemaVersion, 1);
    });

    test(
      'invalid network payload without cache uses built-in fallback',
      () async {
        final LaunchBootstrapRepository repo = LaunchBootstrapRepository(
          environment: debugEnv(),
          fetcher: FakeBootstrapFetcher(
            (Uri url) async => <String, dynamic>{'schema_version': 99},
          ),
        );
        final BootstrapResolution resolution = await repo.load();
        expect(resolution.source, BootstrapSource.fallback);
      },
    );

    test('repository fetches the configured bootstrap URL', () async {
      final FakeBootstrapFetcher fetcher = FakeBootstrapFetcher(
        (Uri url) async => bootstrapJson(),
      );
      await LaunchBootstrapRepository(
        environment: debugEnv(),
        fetcher: fetcher,
      ).load();
      expect(
        fetcher.requests.single.toString(),
        LaunchEnvironment.debugBootstrapUrl,
      );
    });

    test(
      'release build throws instead of falling back to hardcoded origins when uncached',
      () async {
        final LaunchEnvironment releaseEnv = LaunchEnvironment.fromEnvironment(
          environment: const <String, String>{},
          isRelease: true,
        );
        final LaunchBootstrapRepository repo = LaunchBootstrapRepository(
          environment: releaseEnv,
          fetcher: FakeBootstrapFetcher(
            (Uri url) async => throw TimeoutException('bootstrap unreachable'),
          ),
        );
        await expectLater(repo.load(), throwsA(isA<TimeoutException>()));
      },
    );

    test(
      'release build still uses valid cached bootstrap when network fails',
      () async {
        await LaunchBootstrapStore(requireHttps: true).write(
          LaunchBootstrap.parse(
            bootstrapJson(
              apiOrigin: LaunchEnvironment.releaseApiOrigin,
              cdnOrigin: LaunchEnvironment.releaseCdnOrigin,
              webOrigin: LaunchEnvironment.releaseWebOrigin,
            ),
            requireHttps: true,
          ),
        );
        final LaunchEnvironment releaseEnv = LaunchEnvironment.fromEnvironment(
          environment: const <String, String>{},
          isRelease: true,
        );
        final LaunchBootstrapRepository repo = LaunchBootstrapRepository(
          environment: releaseEnv,
          fetcher: FakeBootstrapFetcher(
            (Uri url) async => throw Exception('offline'),
          ),
        );
        final BootstrapResolution resolution = await repo.load();
        expect(resolution.source, BootstrapSource.cache);
        expect(
          resolution.bootstrap.apiOrigin.toString(),
          LaunchEnvironment.releaseApiOrigin,
        );
      },
    );
  });

  group('LaunchBootstrapController.refreshSilently', () {
    test('respects cooldown unless forced and updates state on new origins', () async {
      int calls = 0;
      String currentApi = LaunchEnvironment.debugApiOrigin;
      final ProviderContainer container = ProviderContainer(
        overrides: [
          launchEnvironmentProvider.overrideWithValue(
            LaunchEnvironment.fromEnvironment(
              environment: const <String, String>{},
              isRelease: false,
            ),
          ),
          bootstrapFetcherProvider.overrideWithValue(
            FakeBootstrapFetcher((Uri url) async {
              calls++;
              return bootstrapJson(apiOrigin: currentApi);
            }),
          ),
        ],
      );
      addTearDown(container.dispose);

      final BootstrapResolution initial = await container.read(
        launchBootstrapControllerProvider.future,
      );
      expect(calls, 1);
      expect(
        initial.bootstrap.apiOrigin.toString(),
        LaunchEnvironment.debugApiOrigin,
      );

      // Within cooldown: skipped.
      currentApi = 'http://10.0.0.5:3300';
      await container
          .read(launchBootstrapControllerProvider.notifier)
          .refreshSilently();
      expect(calls, 1);
      expect(
        container
            .read(launchBootstrapControllerProvider)
            .value!
            .bootstrap
            .apiOrigin
            .toString(),
        LaunchEnvironment.debugApiOrigin,
      );

      // Forced refresh: fetches immediately and updates state.
      await container
          .read(launchBootstrapControllerProvider.notifier)
          .refreshSilently(force: true);
      expect(calls, 2);
      expect(
        container
            .read(launchBootstrapControllerProvider)
            .value!
            .bootstrap
            .apiOrigin
            .toString(),
        'http://10.0.0.5:3300',
      );
    });
  });
}
