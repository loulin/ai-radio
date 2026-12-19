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
    'cold-start loading without a track never reports playing or emits metadata',
    () async {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final List<PlaybackState> states = <PlaybackState>[];
      final List<MediaItem?> items = <MediaItem?>[];
      final stateSubscription = handler.playbackState.listen(states.add);
      final itemSubscription = handler.mediaItem.listen(items.add);
      addTearDown(stateSubscription.cancel);
      addTearDown(itemSubscription.cancel);

      handler.updateFromTimeline(
        TimelineState.initial().copyWith(
          phase: TimelinePhase.loading,
          statusMessage: 'Tuning in to Midnight FM…',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(handler.mediaItem.value, isNull);
      expect(
        items.whereType<MediaItem>(),
        isEmpty,
        reason: 'no track means no MediaItem, not an empty-title placeholder',
      );
      final PlaybackState playback = handler.playbackState.value;
      expect(playback.playing, isFalse);
      expect(playback.controls.map((MediaControl c) => c.action), <MediaAction>[
        MediaAction.play,
      ]);
      expect(states.every((PlaybackState s) => !s.playing), isTrue);
    },
  );

  test('busy phases without a real track carry no playing intent', () async {
    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    final RadioAudioHandler handler = RadioAudioHandler(container: container);

    for (final TimelineState busy in <TimelineState>[
      TimelineState.initial().copyWith(phase: TimelinePhase.loading),
      TimelineState.initial().copyWith(phase: TimelinePhase.buffering),
      TimelineState.initial().copyWith(phase: TimelinePhase.reconnecting),
      TimelineState.initial().copyWith(
        phase: TimelinePhase.buffering,
        trackId: 'track-without-title',
      ),
      TimelineState.initial().copyWith(
        phase: TimelinePhase.reconnecting,
        title: 'Title without id',
      ),
    ]) {
      final String label =
          '${busy.phase.name} id=${busy.trackId} title="${busy.title}"';
      handler.updateFromTimeline(busy);
      expect(busy.hasTrack, isFalse, reason: label);
      expect(handler.mediaItem.value, isNull, reason: label);
      expect(handler.playbackState.value.playing, isFalse, reason: label);
      expect(
        handler.playbackState.value.controls.map((MediaControl c) => c.action),
        <MediaAction>[MediaAction.play],
        reason: label,
      );
    }
    await Future<void>.delayed(Duration.zero);
  });

  test(
    'every phase maps to playback intent only when audio is intended or busy with a track',
    () {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final TimelineState withTrack = TimelineState.initial().copyWith(
        phase: TimelinePhase.playing,
        trackId: 'track-a',
        title: 'Track A',
        durationSec: 200,
      );
      const Map<TimelinePhase, bool> expectedWithTrack = <TimelinePhase, bool>{
        TimelinePhase.idle: false,
        TimelinePhase.loading: true,
        TimelinePhase.buffering: true,
        TimelinePhase.playing: true,
        TimelinePhase.paused: false,
        TimelinePhase.reconnecting: true,
        TimelinePhase.fallback: true,
        TimelinePhase.error: false,
      };

      for (final TimelinePhase phase in TimelinePhase.values) {
        final TimelineState state = withTrack.copyWith(phase: phase);
        handler.updateFromTimeline(state);
        final PlaybackState playback = handler.playbackState.value;
        expect(
          playback.playing,
          expectedWithTrack[phase],
          reason: 'with track: $phase',
        );
        expect(
          playback.controls.map((MediaControl c) => c.action),
          <MediaAction>[
            expectedWithTrack[phase]! ? MediaAction.pause : MediaAction.play,
          ],
          reason: 'with track controls: $phase',
        );
      }

      // playing/fallback without a track is unreachable: the controller sets
      // the track before those phases. Cover every reachable empty state.
      for (final TimelinePhase phase in <TimelinePhase>[
        TimelinePhase.idle,
        TimelinePhase.loading,
        TimelinePhase.buffering,
        TimelinePhase.paused,
        TimelinePhase.reconnecting,
        TimelinePhase.error,
      ]) {
        final TimelineState state = TimelineState.initial().copyWith(
          phase: phase,
        );
        handler.updateFromTimeline(state);
        final PlaybackState playback = handler.playbackState.value;
        expect(playback.playing, isFalse, reason: 'without track: $phase');
        expect(
          playback.controls.map((MediaControl c) => c.action),
          <MediaAction>[MediaAction.play],
          reason: 'without track controls: $phase',
        );
        expect(
          playback.processingState,
          phase == TimelinePhase.error
              ? AudioProcessingState.error
              : phase == TimelinePhase.loading ||
                    phase == TimelinePhase.buffering ||
                    phase == TimelinePhase.reconnecting
              ? AudioProcessingState.buffering
              : AudioProcessingState.idle,
          reason: 'without track processing: $phase',
        );
      }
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
