import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../launch/timeline_controller.dart';

const List<String> _mediaArtNames = <String>[
  'media_art_lamp',
  'media_art_city',
  'media_art_forest',
];

/// Selects one of the curated Midnight FM square atmosphere artworks
/// deterministically for a given track so each song gets a stable cover.
String selectMediaArtName(String trackId) {
  int hash = 0;
  for (final int unit in trackId.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return _mediaArtNames[hash % _mediaArtNames.length];
}

/// Custom audio_service handler around the existing [TimelineController].
///
/// It exposes the current live track and play/pause to the system Now Playing
/// surface (Android media notification, iOS lock screen / Control Center) and
/// forwards remote play/pause back into the strict-live controller. There is
/// deliberately no seek or skip control: the progress display is read-only and
/// every play rejoins the live point from a fresh `/v1/station/now`.
class RadioAudioHandler extends BaseAudioHandler {
  RadioAudioHandler({
    required this.container,
    Future<Directory> Function()? temporaryDirectoryProvider,
    Future<ByteData> Function(String key)? assetLoader,
  }) : _temporaryDirectoryProvider =
           temporaryDirectoryProvider ?? getTemporaryDirectory,
       _assetLoader = assetLoader ?? rootBundle.load;

  final ProviderContainer container;
  final Future<Directory> Function() _temporaryDirectoryProvider;
  final Future<ByteData> Function(String key) _assetLoader;

  TimelineController get _controller =>
      container.read(timelineControllerProvider.notifier);
  TimelineState get _state => container.read(timelineControllerProvider);

  String? _lastMediaKey;
  bool? _lastPlaying;
  AudioProcessingState? _lastProcessing;
  String? _lastError;
  final Map<String, Uri> _cachedFileArtUris = <String, Uri>{};
  final Map<String, Future<Uri?>> _artLoads = <String, Future<Uri?>>{};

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

  Uri? _resolveImmediateArtUri(String artName) => _cachedFileArtUris[artName];

  Future<Uri?> _ensureFileArtUri(String artName) {
    if (kIsWeb) return Future<Uri?>.value();
    final Uri? cached = _cachedFileArtUris[artName];
    if (cached != null) return Future<Uri?>.value(cached);
    final Future<Uri?>? existing = _artLoads[artName];
    if (existing != null) return existing;
    final Future<Uri?> future = _loadFileArtUri(artName);
    _artLoads[artName] = future;
    return future.whenComplete(() {
      if (identical(_artLoads[artName], future)) _artLoads.remove(artName);
    });
  }

  Future<Uri?> _loadFileArtUri(String artName) async {
    try {
      final Directory directory = await _temporaryDirectoryProvider();
      final ByteData data = await _assetLoader('assets/images/$artName.jpg');
      final File outFile = File('${directory.path}/midnight_fm_$artName.jpg');
      if (!await outFile.exists() ||
          await outFile.length() != data.lengthInBytes) {
        await outFile.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      }
      final Uri uri = outFile.uri;
      _cachedFileArtUris[artName] = uri;
      return uri;
    } catch (error) {
      // Headless/unit test environments without bundled assets safely skip
      // file caching. Surface real packaging/path failures for device QA.
      debugPrint('Midnight FM artwork unavailable ($artName): $error');
      return null;
    }
  }

  void _loadArtworkForCurrentTrack(String artName) {
    unawaited(
      _ensureFileArtUri(artName).then((Uri? uri) {
        if (uri == null) return;
        final MediaItem? current = mediaItem.value;
        final String? currentTrackId = current?.id;
        if (current == null ||
            currentTrackId == null ||
            selectMediaArtName(currentTrackId) != artName ||
            current.artUri == uri) {
          return;
        }
        // Reconcile against whatever track is current when the shared load
        // finishes, not only the track that first requested this artwork.
        mediaItem.add(current.copyWith(artUri: uri));
      }),
    );
  }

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
      if (!state.hasTrack) {
        // Clear metadata left by a previous track, but do not publish a
        // needless null event during cold start before any track is known.
        if (mediaItem.value != null) {
          mediaItem.add(null);
        }
      } else {
        final String artName = selectMediaArtName(state.trackId!);
        final Uri? artUri = _resolveImmediateArtUri(artName);
        final String subtitle = state.isFallback
            ? 'Midnight FM · Backup'
            : 'Midnight FM · On Air';
        mediaItem.add(
          MediaItem(
            id: state.trackId!,
            album: 'Midnight FM',
            title: state.title,
            artist: subtitle,
            artUri: artUri,
            duration: Duration(
              milliseconds: (state.durationSec * 1000).round(),
            ),
            displayTitle: state.title,
            displaySubtitle: subtitle,
            displayDescription: state.caption,
            isLive: true,
            extras: <String, dynamic>{
              'source': state.source.name,
              'is_ai_generated': state.isAiGenerated,
            },
          ),
        );
        if (artUri == null) {
          _loadArtworkForCurrentTrack(artName);
        }
      }
    }

    // Playback *intent* for the system media surface, not instantaneous
    // audible state. During buffering / loading / reconnecting the listener
    // still wants playback to continue: reporting playing=false there makes
    // audio_service exit foreground at every track boundary, and Android 17
    // then denies re-entering the foreground service from the background
    // (ForegroundServiceStartNotAllowedException). Only paused / idle / error
    // mean "not playing"; controls keep showing Pause while buffering.
    // Busy only carries intent once a real track exists: a cold start still
    // loading its first snapshot has nothing to play yet and must not report
    // playing=true (or show Pause) to the system.
    final bool playing = state.isPlaying || (state.isBusy && state.hasTrack);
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
