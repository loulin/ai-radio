import 'package:ai_radio/src/core/launch/audioplayers_timeline_port.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android audioplayers context requests no audio focus', () {
    final AudioContext? context = audioContextForPlatform(
      TargetPlatform.android,
    );
    expect(context, isNotNull);
    expect(context!.android.audioFocus, AndroidAudioFocus.none);
    expect(context.android.audioFocus.value, 0);
    expect(context.android.usageType, AndroidUsageType.media);
    expect(context.android.contentType, AndroidContentType.music);
    expect(context.android.isSpeakerphoneOn, isFalse);
  });

  test('iOS audio context is untouched (audio_session owns the session)', () {
    expect(audioContextForPlatform(TargetPlatform.iOS), isNull);
    expect(audioContextForPlatform(TargetPlatform.macOS), isNull);
  });

  test(
    'port configures Android audioFocus none before its first play',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final List<MethodCall> calls = <MethodCall>[];
      final TestDefaultBinaryMessenger messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const MethodChannel methods = MethodChannel('xyz.luan/audioplayers');
      const MethodChannel global = MethodChannel(
        'xyz.luan/audioplayers.global',
      );
      const MethodChannel events = MethodChannel(
        'xyz.luan/audioplayers/events/focus-test-player',
      );
      messenger.setMockMethodCallHandler(methods, (MethodCall call) async {
        calls.add(call);
        return null;
      });
      messenger.setMockMethodCallHandler(
        global,
        (MethodCall call) async => null,
      );
      messenger.setMockMethodCallHandler(
        events,
        (MethodCall call) async => null,
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(methods, null);
        messenger.setMockMethodCallHandler(global, null);
        messenger.setMockMethodCallHandler(events, null);
      });

      final AudioPlayer player = AudioPlayer(playerId: 'focus-test-player');
      final AudioPlayersTimelinePort port = AudioPlayersTimelinePort(
        player: player,
      );
      addTearDown(port.dispose);

      await port.play();
      await Future<void>.delayed(Duration.zero);

      final int contextIndex = calls.indexWhere(
        (MethodCall call) => call.method == 'setAudioContext',
      );
      expect(contextIndex, greaterThanOrEqualTo(0));
      final int resumeIndex = calls.indexWhere(
        (MethodCall call) => call.method == 'resume',
      );
      expect(resumeIndex, greaterThan(contextIndex));

      final Map<Object?, Object?> args =
          calls[contextIndex].arguments as Map<Object?, Object?>;
      expect(args['playerId'], 'focus-test-player');
      expect(args['audioFocus'], AndroidAudioFocus.none.value);
      expect(args['usageType'], AndroidUsageType.media.value);
      expect(args['contentType'], AndroidContentType.music.value);
    },
  );
}
