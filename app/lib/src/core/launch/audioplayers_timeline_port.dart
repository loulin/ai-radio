import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import 'timeline_port.dart';

/// Android audio context for the `audioplayers` player: it must NOT request
/// audio focus, because `audio_session` is the single Android focus owner.
///
/// `audio_session` requests focus through `AudioSession.setActive(true)` in
/// [AudioPlayersTimelinePort.play] and forwards interruptions / becoming noisy.
/// `audioplayers` 6.x otherwise asks for a second `AUDIOFOCUS_GAIN` from its
/// ModernFocusManager; Android immediately answers the first owner with
/// `AUDIOFOCUS_LOSS`, audio_session then reports an interruption and our
/// handler pauses the just-started stream. `mixWithOthers` maps to
/// `AndroidAudioFocus.none`, so audioplayers skips its duplicate request.
///
/// Returns null on non-Android platforms so the iOS AVAudioSession configured
/// by `audio_session` is not touched.
AudioContext? audioContextForPlatform(TargetPlatform platform) {
  if (platform != TargetPlatform.android) return null;
  return AudioContextConfig(
    focus: AudioContextConfigFocus.mixWithOthers,
  ).build();
}

/// [TimelineAudioPort] backed by a single `audioplayers` [AudioPlayer].
///
/// The HTTP timeline is played as a normal media file from the CDN origin
/// (AAC/`.m4a` on both Android and iOS). Audio focus is configured for
/// music playback; headphone unplug (becoming noisy) pauses locally.
class AudioPlayersTimelinePort implements TimelineAudioPort {
  AudioPlayersTimelinePort({AudioPlayer? player})
    : _player = player ?? AudioPlayer();

  final AudioPlayer _player;
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durations =
      StreamController<Duration>.broadcast();
  final StreamController<TimelineAudioEvent> _events =
      StreamController<TimelineAudioEvent>.broadcast();
  final List<StreamSubscription<dynamic>> _subscriptions =
      <StreamSubscription<dynamic>>[];

  AudioSession? _session;
  bool _initialized = false;
  bool _disposed = false;
  bool _suppressPausedEvent = false;
  double _volume = 1.0;
  bool _ducked = false;

  Future<void> _pauseFromSystem() async {
    try {
      await _player.pause();
    } catch (_) {
      // Best-effort pause on interruption / route change.
    }
  }

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    _initialized = true;

    try {
      final AudioSession session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
      _session = session;
      _subscriptions.add(
        session.becomingNoisyEventStream.listen((_) => _pauseFromSystem()),
      );
      _subscriptions.add(
        session.interruptionEventStream.listen((AudioInterruptionEvent event) {
          if (event.begin) {
            if (event.type == AudioInterruptionType.duck) {
              _ducked = true;
              unawaited(
                _player
                    .setVolume((_volume * 0.3).clamp(0.0, 1.0).toDouble())
                    .then((_) {}, onError: (Object _) {}),
              );
            } else {
              _ducked = false;
              unawaited(_pauseFromSystem());
            }
          } else if (event.type == AudioInterruptionType.duck && _ducked) {
            _ducked = false;
            unawaited(
              _player.setVolume(_volume).then((_) {}, onError: (Object _) {}),
            );
          }
          // Interruption end does not auto-resume: a play gesture must fetch a
          // fresh /v1/station/now and rejoin the live point.
        }),
      );
    } catch (_) {
      // Audio session setup is unavailable in tests / unsupported platforms;
      // playback still proceeds with platform defaults.
    }

    // Android: make audio_session the single audio-focus owner before the
    // first load/play. Skipped on iOS so its AVAudioSession stays as configured.
    try {
      final AudioContext? context = audioContextForPlatform(
        defaultTargetPlatform,
      );
      if (context != null) {
        await _player.setAudioContext(context);
      }
    } catch (_) {
      // Audio-context setup is best-effort; playback still proceeds.
    }

    _subscriptions.add(
      _player.onPositionChanged.listen(
        (Duration position) {
          if (!_positions.isClosed) _positions.add(position);
        },
        onError: (Object error) {
          if (!_events.isClosed) {
            _events.add(TimelineAudioEvent(TimelineAudioEventType.error));
          }
        },
      ),
    );
    _subscriptions.add(
      _player.onDurationChanged.listen((Duration duration) {
        if (!_durations.isClosed) _durations.add(duration);
      }),
    );
    _subscriptions.add(
      _player.onPlayerStateChanged.listen((PlayerState state) {
        if (_events.isClosed) return;
        switch (state) {
          case PlayerState.playing:
            _events.add(
              const TimelineAudioEvent(TimelineAudioEventType.playing),
            );
          case PlayerState.paused:
            if (!_suppressPausedEvent) {
              _events.add(
                const TimelineAudioEvent(TimelineAudioEventType.paused),
              );
            }
          case PlayerState.completed:
            _events.add(
              const TimelineAudioEvent(TimelineAudioEventType.completed),
            );
          case PlayerState.stopped:
            _events.add(
              const TimelineAudioEvent(TimelineAudioEventType.stopped),
            );
          case PlayerState.disposed:
            break;
        }
      }),
    );
    _player.eventStream.listen(
      (_) {},
      onError: (Object error) {
        if (!_events.isClosed) {
          _events.add(TimelineAudioEvent(TimelineAudioEventType.error));
        }
      },
    );
    _subscriptions.add(
      _player.onLog.listen((String log) {
        final String lower = log.toLowerCase();
        final bool looksLikeError =
            lower.contains('error') &&
            (lower.contains('failed') ||
                lower.contains('exception') ||
                lower.contains('unable') ||
                lower.contains('cannot'));
        if (looksLikeError && !_events.isClosed) {
          _events.add(TimelineAudioEvent(TimelineAudioEventType.error));
        }
      }),
    );
  }

  @override
  Stream<Duration> get positionStream => _positions.stream;

  @override
  Stream<Duration> get durationStream => _durations.stream;

  @override
  Stream<TimelineAudioEvent> get eventStream => _events.stream;

  @override
  Future<void> load(String url, {double volume = 1.0}) async {
    await _ensureInitialized();
    _volume = volume.clamp(0.0, 1.0).toDouble();
    _ducked = false;
    await _player.setReleaseMode(ReleaseMode.stop);
    await _player.setVolume(_volume);
    await _player.setSourceUrl(url);
  }

  @override
  Future<void> play() async {
    await _ensureInitialized();
    try {
      await _session?.setActive(true);
    } catch (_) {
      // Ignore focus activation failures; the player still attempts playback.
    }
    await _player.resume();
  }

  @override
  Future<void> pause() async {
    _suppressPausedEvent = true;
    try {
      await _player.pause();
    } finally {
      _suppressPausedEvent = false;
    }
  }

  @override
  Future<void> seek(Duration position) async {
    await _player.seek(position);
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0).toDouble();
    await _player.setVolume(_ducked ? _volume * 0.3 : _volume);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await _player.stop();
    } catch (_) {
      // Player may already be stopped or released.
    }
    for (final StreamSubscription<dynamic> subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    await _positions.close();
    await _durations.close();
    await _events.close();
    try {
      await _player.dispose();
    } catch (error) {
      debugPrint('AudioPlayersTimelinePort dispose: $error');
    }
  }
}
