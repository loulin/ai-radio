import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../launch/timeline_controller.dart';

/// Custom audio_service handler around the existing [TimelineController].
///
/// It exposes the current live track and play/pause to the system Now Playing
/// surface (Android media notification, iOS lock screen / Control Center) and
/// forwards remote play/pause back into the strict-live controller. There is
/// deliberately no seek or skip control: the progress display is read-only and
/// every play rejoins the live point from a fresh `/v1/station/now`.
class RadioAudioHandler extends BaseAudioHandler {
  RadioAudioHandler({required this.container});

  final ProviderContainer container;

  TimelineController get _controller =>
      container.read(timelineControllerProvider.notifier);
  TimelineState get _state => container.read(timelineControllerProvider);

  String? _lastMediaKey;
  bool? _lastPlaying;
  AudioProcessingState? _lastProcessing;
  String? _lastError;

  @override
  Future<void> play() async {
    final TimelineState state = _state;
    switch (state.phase) {
      case TimelinePhase.idle:
        await _controller.start();
      case TimelinePhase.paused:
        await _controller.resume();
      case TimelinePhase.error:
        await _controller.retry();
      case TimelinePhase.loading:
      case TimelinePhase.buffering:
      case TimelinePhase.playing:
      case TimelinePhase.reconnecting:
      case TimelinePhase.fallback:
        break;
    }
  }

  @override
  Future<void> pause() async {
    await _controller.pause();
  }

  @override
  Future<void> stop() async {
    await _controller.pause();
    await super.stop();
  }

  /// Strict live: user seek is not supported. Remote seek commands are
  /// ignored rather than pretending to move within the broadcast.
  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> skipToNext() async {}

  @override
  Future<void> skipToPrevious() async {}

  /// Pushes controller state to the system media surface. Called by
  /// [attachRadioAudioHandler] on every timeline state change.
  void updateFromTimeline(TimelineState state) {
    final String mediaKey = <String>[
      state.trackId ?? '',
      state.title,
      state.caption,
      state.durationSec.toString(),
      state.source.name,
      state.isAiGenerated.toString(),
    ].join('|');
    if (mediaKey != _lastMediaKey) {
      _lastMediaKey = mediaKey;
      if (state.trackId == null || state.title.isEmpty) {
        mediaItem.add(null);
      } else {
        mediaItem.add(
          MediaItem(
            id: state.trackId!,
            album: 'Midnight FM',
            title: state.title,
            artist: 'Midnight FM',
            duration: Duration(
              milliseconds: (state.durationSec * 1000).round(),
            ),
            displayTitle: state.title,
            displaySubtitle: state.isFallback
                ? 'Backup playlist'
                : 'Live radio',
            displayDescription: state.caption,
            isLive: true,
            extras: <String, dynamic>{
              'source': state.source.name,
              'is_ai_generated': state.isAiGenerated,
            },
          ),
        );
      }
    }

    // Playback *intent* for the system media surface, not instantaneous
    // audible state. During buffering / loading / reconnecting the listener
    // still wants playback to continue: reporting playing=false there makes
    // audio_service exit foreground at every track boundary, and Android 17
    // then denies re-entering the foreground service from the background
    // (ForegroundServiceStartNotAllowedException). Only paused / idle / error
    // mean "not playing"; controls keep showing Pause while buffering.
    final bool playing = state.isPlaying || state.isBusy;
    final AudioProcessingState processing = state.isError
        ? AudioProcessingState.error
        : state.isBusy
        ? AudioProcessingState.buffering
        : state.hasTrack
        ? AudioProcessingState.ready
        : AudioProcessingState.idle;
    final String? error = state.isError ? state.errorMessage : null;
    if (playing == _lastPlaying &&
        processing == _lastProcessing &&
        error == _lastError) {
      return;
    }
    _lastPlaying = playing;
    _lastProcessing = processing;
    _lastError = error;
    playbackState.add(
      playbackState.value.copyWith(
        controls: <MediaControl>[
          playing ? MediaControl.pause : MediaControl.play,
        ],
        androidCompactActionIndices: const <int>[0],
        systemActions: const <MediaAction>{},
        processingState: processing,
        playing: playing,
        errorMessage: error,
      ),
    );
  }
}

/// Keeps a [RadioAudioHandler] in sync with the timeline controller.
ProviderSubscription<TimelineState> attachRadioAudioHandler(
  ProviderContainer container,
  RadioAudioHandler handler,
) {
  return container.listen<TimelineState>(timelineControllerProvider, (
    TimelineState? previous,
    TimelineState next,
  ) {
    handler.updateFromTimeline(next);
  }, fireImmediately: true);
}
