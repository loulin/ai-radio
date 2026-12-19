import 'package:ai_radio/src/core/mic/mic_uplink.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('buildMicUplinkUri', () {
    test('uses http media base and ws scheme with encoded token', () {
      final uri = buildMicUplinkUri(
        mediaBaseUri: Uri.parse('http://127.0.0.1:3310'),
        roomSlug: 'main',
        token: 'lease token/1',
      );
      expect(uri.scheme, 'ws');
      expect(uri.host, '127.0.0.1');
      expect(uri.port, 3310);
      expect(uri.path, '/ws/media/rooms/main/mic');
      expect(uri.queryParameters['token'], 'lease token/1');
    });

    test('promotes https to wss and keeps existing ws schemes', () {
      final secure = buildMicUplinkUri(
        mediaBaseUri: Uri.parse('https://radio.example.com'),
        roomSlug: 'main',
        token: 't',
      );
      expect(secure.scheme, 'wss');
      expect(secure.path, '/ws/media/rooms/main/mic');

      final alreadyWs = buildMicUplinkUri(
        mediaBaseUri: Uri.parse('wss://radio.example.com/'),
        roomSlug: 'main',
        token: 't',
      );
      expect(alreadyWs.scheme, 'wss');
      expect(alreadyWs.path, '/ws/media/rooms/main/mic');
    });

    test('handles trailing slashes and a base path without doubling', () {
      final uri = buildMicUplinkUri(
        mediaBaseUri: Uri.parse('http://localhost:3310/media-prefix/'),
        roomSlug: 'main',
        token: 't',
      );
      expect(uri.path, '/media-prefix/ws/media/rooms/main/mic');
    });

    test('encodes the room slug and drops a base fragment', () {
      final uri = buildMicUplinkUri(
        mediaBaseUri: Uri.parse('https://example.com/#frag'),
        roomSlug: 'a b/c',
        token: 't',
      );
      expect(uri.path, '/ws/media/rooms/a%20b%2Fc/mic');
      expect(uri.hasFragment, isFalse);
    });

    test('rejects non-http websocket schemes', () {
      expect(
        () => buildMicUplinkUri(
          mediaBaseUri: Uri.parse('ftp://example.com'),
          roomSlug: 'main',
          token: 't',
        ),
        throwsArgumentError,
      );
    });
  });
}
