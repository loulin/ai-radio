import 'package:ai_radio/src/app/app_config.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppConfig.fromEnvironment', () {
    test('iOS defaults point at 127.0.0.1', () {
      final config = AppConfig.fromEnvironment(
        environment: const {},
        platform: TargetPlatform.iOS,
      );
      expect(config.controlBaseUri.toString(), 'http://127.0.0.1:3300');
      expect(config.mediaBaseUri.toString(), 'http://127.0.0.1:3310');
      expect(config.roomSlug, 'main');
      expect(
        config.roomSocketUri.toString(),
        'ws://127.0.0.1:3300/ws/rooms/main',
      );
      expect(
        config.listenUri.toString(),
        'ws://127.0.0.1:3310/ws/media/rooms/main/listen',
      );
    });

    test('Android defaults point at 10.0.2.2', () {
      final config = AppConfig.fromEnvironment(
        environment: const {},
        platform: TargetPlatform.android,
      );
      expect(config.controlBaseUri.toString(), 'http://10.0.2.2:3300');
      expect(config.mediaBaseUri.toString(), 'http://10.0.2.2:3310');
      expect(
        config.controlRoomUri.toString(),
        'http://10.0.2.2:3300/api/v1/rooms/main',
      );
    });

    test('explicit environment overrides and derives REST/WS URIs', () {
      final config = AppConfig.fromEnvironment(
        environment: const {
          'AI_RADIO_CONTROL_URL': ' https://radio.example.com/proxy/ ',
          'AI_RADIO_MEDIA_URL': 'https://media.example.com/',
          'AI_RADIO_ROOM_SLUG': 'studio',
        },
        platform: TargetPlatform.iOS,
      );
      expect(
        config.controlBaseUri.toString(),
        'https://radio.example.com/proxy',
      );
      expect(config.mediaBaseUri.toString(), 'https://media.example.com');
      expect(config.roomSlug, 'studio');
      expect(
        config.roomApiBaseUri.toString(),
        'https://radio.example.com/proxy/api/v1/rooms/studio',
      );
      expect(
        config.roomSocketUri.toString(),
        'wss://radio.example.com/proxy/ws/rooms/studio',
      );
      expect(
        config.listenUri.toString(),
        'wss://media.example.com/ws/media/rooms/studio/listen',
      );
      final mic = config.micUri('token value/plus');
      expect(mic.scheme, 'wss');
      expect(mic.path, '/ws/media/rooms/studio/mic');
      expect(mic.queryParameters['token'], 'token value/plus');
    });

    test('rejects invalid URLs and room slugs', () {
      expect(
        () => AppConfig.fromEnvironment(
          environment: const {
            'AI_RADIO_CONTROL_URL': 'ftp://radio.example.com',
          },
          platform: TargetPlatform.iOS,
        ),
        throwsFormatException,
      );
      expect(
        () => AppConfig.fromEnvironment(
          environment: const {'AI_RADIO_MEDIA_URL': 'http://'},
          platform: TargetPlatform.iOS,
        ),
        throwsFormatException,
      );
      expect(
        () => AppConfig.fromEnvironment(
          environment: const {
            'AI_RADIO_CONTROL_URL': 'http://radio.example.com?x=1',
          },
          platform: TargetPlatform.iOS,
        ),
        throwsFormatException,
      );
      expect(
        () => AppConfig.fromEnvironment(
          environment: const {'AI_RADIO_ROOM_SLUG': 'bad slug'},
          platform: TargetPlatform.iOS,
        ),
        throwsFormatException,
      );
      expect(
        () => AppConfig.fromEnvironment(
          environment: const {
            'AI_RADIO_CONTROL_URL': 'http://user:pass@radio.example.com',
          },
          platform: TargetPlatform.iOS,
        ),
        throwsFormatException,
      );
    });

    test('requires HTTPS when configured for release builds', () {
      expect(
        () => AppConfig.fromEnvironment(
          environment: const {
            'AI_RADIO_CONTROL_URL': 'http://radio.example.com',
          },
          platform: TargetPlatform.android,
          requireHttps: true,
        ),
        throwsFormatException,
      );
      expect(
        () => AppConfig.fromEnvironment(
          environment: const {'AI_RADIO_MEDIA_URL': 'http://media.example.com'},
          platform: TargetPlatform.iOS,
          requireHttps: true,
        ),
        throwsFormatException,
      );
      final config = AppConfig.fromEnvironment(
        environment: const {
          'AI_RADIO_CONTROL_URL': 'https://radio.example.com',
          'AI_RADIO_MEDIA_URL': 'https://media.example.com',
        },
        platform: TargetPlatform.android,
        requireHttps: true,
      );
      expect(config.roomSocketUri.scheme, 'wss');
      expect(config.listenUri.scheme, 'wss');
    });
  });
}
