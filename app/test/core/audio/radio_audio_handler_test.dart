import 'package:ai_radio/src/core/audio/radio_audio_handler.dart';
import 'package:ai_radio/src/core/launch/guest_session.dart';
import 'package:ai_radio/src/core/launch/launch_api.dart';
import 'package:ai_radio/src/core/launch/launch_bootstrap.dart';
import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../launch/support/fake_timeline_port.dart';
import '../launch/support/launch_fixtures.dart';

Future<void> _settle([int ms = 30]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'handler exposes Now Playing and forwards play/pause, not seek',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final FakeTimelineAudioPort port = FakeTimelineAudioPort();
      final ProviderContainer container = ProviderContainer(
        overrides: [
          launchEnvironmentProvider.overrideWithValue(
            LaunchEnvironment.fromEnvironment(
              environment: const <String, String>{},
              isRelease: false,
            ),
          ),
          bootstrapFetcherProvider.overrideWithValue(
            FakeBootstrapFetcher((Uri url) async => bootstrapJson()),
          ),
          launchTransportProvider.overrideWithValue(
            FakeLaunchTransport((LaunchHttpRequest request) async {
              if (request.uri.path == '/v1/station/now') {
                return jsonResponse(200, nowJson(durationSec: 600));
              }
              return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
            }),
          ),
          timelineAudioPortProvider.overrideWithValue(port),
          guestTokenStorageProvider.overrideWithValue(
            InMemoryGuestTokenStorage(),
          ),
        ],
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);

      expect(handler.mediaItem.value, isNull);
      expect(
        handler.playbackState.value.controls.map((MediaControl c) => c.action),
        <MediaAction>[MediaAction.play],
      );

      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      await controller.start();
      await _settle();

      expect(handler.mediaItem.value?.title, 'Neon Rain on the Overpass');
      expect(handler.mediaItem.value?.album, 'Midnight FM');
      expect(handler.mediaItem.value?.isLive, isTrue);
      expect(handler.playbackState.value.playing, isTrue);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.ready,
      );
      expect(
        handler.playbackState.value.controls.map((MediaControl c) => c.action),
        <MediaAction>[MediaAction.pause],
      );
      expect(handler.playbackState.value.systemActions, isEmpty);

      await handler.pause();
      await _settle();
      expect(
        container.read(timelineControllerProvider).phase,
        TimelinePhase.paused,
      );
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.controls.map((MediaControl c) => c.action),
        <MediaAction>[MediaAction.play],
      );

      final int seeksBefore = port.seeks.length;
      final double positionBefore = container
          .read(timelineControllerProvider)
          .positionSec;
      await handler.seek(const Duration(seconds: 100));
      await handler.skipToNext();
      await _settle();
      expect(port.seeks.length, seeksBefore);
      expect(
        container.read(timelineControllerProvider).positionSec,
        positionBefore,
      );

      await handler.play();
      await _settle(80);
      expect(
        container.read(timelineControllerProvider).phase,
        TimelinePhase.playing,
      );
      expect(handler.playbackState.value.playing, isTrue);
      expect(port.playing, isTrue);
    },
  );

  test(
    'buffering / loading / reconnecting keep playing intent and Pause control',
    () {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final TimelineState playing = TimelineState.initial().copyWith(
        phase: TimelinePhase.playing,
        trackId: 'track-a',
        title: 'Track A',
        caption: 'A quiet song.',
        durationSec: 200,
        positionSec: 199.5,
        audioPath: '/tracks/track-a.m4a',
      );

      handler.updateFromTimeline(playing);
      expect(handler.playbackState.value.playing, isTrue);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.ready,
      );
      expect(
        handler.playbackState.value.controls.map((MediaControl c) => c.action),
        <MediaAction>[MediaAction.pause],
      );

      for (final TimelinePhase busyPhase in <TimelinePhase>[
        TimelinePhase.buffering,
        TimelinePhase.loading,
        TimelinePhase.reconnecting,
      ]) {
        handler.updateFromTimeline(playing.copyWith(phase: busyPhase));
        expect(
          handler.playbackState.value.playing,
          isTrue,
          reason: '$busyPhase must keep playback intent for the system',
        );
        expect(
          handler.playbackState.value.processingState,
          AudioProcessingState.buffering,
        );
        expect(
          handler.playbackState.value.controls.map(
            (MediaControl c) => c.action,
          ),
          <MediaAction>[MediaAction.pause],
          reason: '$busyPhase must keep the Pause control',
        );
      }

      handler.updateFromTimeline(playing.copyWith(phase: TimelinePhase.paused));
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.ready,
      );
      expect(
        handler.playbackState.value.controls.map((MediaControl c) => c.action),
        <MediaAction>[MediaAction.play],
      );

      handler.updateFromTimeline(
        playing.copyWith(
          phase: TimelinePhase.error,
          errorMessage: 'Playback is paused.',
        ),
      );
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.error,
      );
      expect(
        handler.playbackState.value.controls.map((MediaControl c) => c.action),
        <MediaAction>[MediaAction.play],
      );
    },
  );

  test(
    'real boundary buffering never emits playing=false on the media handler',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      const String trackA = '11111111-1111-4111-8111-111111111111';
      const String trackB = '22222222-2222-4222-8222-222222222222';
      int nowCalls = 0;
      final FakeTimelineAudioPort port = FakeTimelineAudioPort();
      final ProviderContainer container = ProviderContainer(
        overrides: [
          launchEnvironmentProvider.overrideWithValue(
            LaunchEnvironment.fromEnvironment(
              environment: const <String, String>{},
              isRelease: false,
            ),
          ),
          bootstrapFetcherProvider.overrideWithValue(
            FakeBootstrapFetcher((Uri url) async => bootstrapJson()),
          ),
          launchTransportProvider.overrideWithValue(
            FakeLaunchTransport((LaunchHttpRequest request) async {
              if (request.uri.path == '/v1/station/now') {
                nowCalls++;
                if (nowCalls == 1) {
                  return jsonResponse(
                    200,
                    nowJson(
                      trackId: trackA,
                      title: 'First Song',
                      durationSec: 200,
                      offsetSec: 50,
                    ),
                  );
                }
                return jsonResponse(
                  200,
                  nowJson(
                    trackId: trackB,
                    title: 'Second Song',
                    durationSec: 200,
                    offsetSec: 2,
                    audioPath: '/tracks/$trackB.m4a',
                  ),
                );
              }
              return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
            }),
          ),
          timelineAudioPortProvider.overrideWithValue(port),
          guestTokenStorageProvider.overrideWithValue(
            InMemoryGuestTokenStorage(),
          ),
        ],
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      await controller.start();
      await _settle();
      expect(handler.playbackState.value.playing, isTrue);

      final List<PlaybackState> emitted = <PlaybackState>[];
      final stateSubscription = handler.playbackState.listen(emitted.add);
      addTearDown(stateSubscription.cancel);

      // Reach the end of track A, then let the native completion event fire.
      port.emitPosition(const Duration(seconds: 199));
      await _settle();
      port.emitCompleted();
      await _settle(120);

      final TimelineState state = container.read(timelineControllerProvider);
      expect(state.phase, TimelinePhase.playing);
      expect(state.trackId, trackB);
      expect(state.title, 'Second Song');
      expect(port.loadCount, 2);
      expect(emitted, isNotEmpty);
      expect(
        emitted.any(
          (PlaybackState s) =>
              s.processingState == AudioProcessingState.buffering,
        ),
        isTrue,
        reason: 'the boundary transition must pass through buffering',
      );
      expect(
        emitted.every((PlaybackState s) => s.playing),
        isTrue,
        reason: 'playing=false during buffering would drop the Android FGS',
      );
      expect(
        emitted
            .where(
              (PlaybackState s) =>
                  s.processingState == AudioProcessingState.buffering,
            )
            .every(
              (PlaybackState s) => s.controls
                  .map((MediaControl c) => c.action)
                  .contains(MediaAction.pause),
            ),
        isTrue,
        reason: 'buffering must still advertise the Pause control',
      );
    },
  );
}
