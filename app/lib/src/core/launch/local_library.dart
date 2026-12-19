import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'launch_api.dart';
import 'timeline_controller.dart';

/// SharedPreferences keys for the per-device personal library.
const String localLibraryFavouritesKey = 'ai_radio_local_favourites_v1';
const String localLibraryRecentKey = 'ai_radio_local_recent_v1';
const int localLibraryRecentLimit = 20;

/// How long a track must actually be playing before it counts as recent.
const Duration localLibraryRecentThreshold = Duration(seconds: 5);

/// A track snapshot saved on this device only (no account / backend profile).
@immutable
class SavedTrack {
  const SavedTrack({
    required this.id,
    required this.title,
    required this.caption,
    required this.durationSec,
    required this.audioPath,
    required this.isAiGenerated,
    this.trackNo,
  });

  final String id;
  final String title;
  final String caption;
  final double durationSec;
  final String audioPath;
  final bool isAiGenerated;
  final int? trackNo;

  factory SavedTrack.fromStation(StationTrack track) => SavedTrack(
    id: track.id,
    title: track.title,
    caption: track.caption,
    durationSec: track.durationSec,
    audioPath: track.audioPath,
    isAiGenerated: track.isAiGenerated,
    trackNo: track.trackNo,
  );

  factory SavedTrack.fromLibrary(LibraryTrack track) => SavedTrack(
    id: track.id,
    title: track.title,
    caption: track.caption,
    durationSec: track.durationSec,
    audioPath: track.audioPath,
    isAiGenerated: track.isAiGenerated,
    trackNo: track.trackNo,
  );

  factory SavedTrack.fromRequest(RequestTrack track) => SavedTrack(
    id: track.id,
    title: track.title,
    caption: track.caption,
    durationSec: track.durationSec,
    audioPath: track.audioPath,
    isAiGenerated: track.isAiGenerated,
  );

  factory SavedTrack.fromTimeline(TimelineState state) => SavedTrack(
    id: state.trackId!,
    title: state.title,
    caption: state.caption,
    durationSec: state.durationSec,
    audioPath: state.audioPath,
    isAiGenerated: state.isAiGenerated,
  );

  /// Turns a saved snapshot back into the Library view row shape.
  LibraryTrack toLibraryTrack() => LibraryTrack(
    id: id,
    trackNo: trackNo ?? 0,
    title: title,
    caption: caption,
    durationSec: durationSec,
    tags: const <String>[],
    language: null,
    vocalStyle: null,
    playCount: 0,
    isPinned: false,
    audioPath: audioPath,
    isAiGenerated: isAiGenerated,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'caption': caption,
    'duration_sec': durationSec,
    'audio_path': audioPath,
    'is_ai_generated': isAiGenerated,
    'track_no': ?trackNo,
  };

  /// Strict boundary parse for persisted data; invalid entries are skipped.
  static SavedTrack? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final Object? id = raw['id'];
    final Object? title = raw['title'];
    final Object? caption = raw['caption'];
    final Object? duration = raw['duration_sec'];
    final Object? audioPath = raw['audio_path'];
    final Object? isAi = raw['is_ai_generated'];
    final Object? trackNo = raw['track_no'];
    if (id is! String || id.trim().isEmpty) return null;
    if (title is! String || title.trim().isEmpty) return null;
    if (caption != null && caption is! String) return null;
    if (duration is! num || !duration.isFinite || duration <= 0) return null;
    if (audioPath is! String || audioPath.trim().isEmpty) return null;
    if (isAi != null && isAi is! bool) return null;
    if (trackNo != null && trackNo is! int) return null;
    return SavedTrack(
      id: id,
      title: title,
      caption: caption is String ? caption : '',
      durationSec: duration.toDouble(),
      audioPath: audioPath,
      isAiGenerated: isAi is bool ? isAi : true,
      trackNo: trackNo is int ? trackNo : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SavedTrack &&
          other.id == id &&
          other.title == title &&
          other.caption == caption &&
          other.durationSec == durationSec &&
          other.audioPath == audioPath &&
          other.isAiGenerated == isAiGenerated &&
          other.trackNo == trackNo;

  @override
  int get hashCode => Object.hash(
    id,
    title,
    caption,
    durationSec,
    audioPath,
    isAiGenerated,
    trackNo,
  );
}

@immutable
class LocalLibraryState {
  const LocalLibraryState({
    required this.loaded,
    required this.favourites,
    required this.recent,
  });

  const LocalLibraryState.initial()
    : loaded = false,
      favourites = const <SavedTrack>[],
      recent = const <SavedTrack>[];

  final bool loaded;
  final List<SavedTrack> favourites;
  final List<SavedTrack> recent;

  bool isFavourite(String? trackId) =>
      trackId != null && favourites.any((SavedTrack t) => t.id == trackId);

  LocalLibraryState copyWith({
    bool? loaded,
    List<SavedTrack>? favourites,
    List<SavedTrack>? recent,
  }) => LocalLibraryState(
    loaded: loaded ?? this.loaded,
    favourites: favourites ?? this.favourites,
    recent: recent ?? this.recent,
  );
}

final localLibraryControllerProvider =
    NotifierProvider<LocalLibraryController, LocalLibraryState>(
      LocalLibraryController.new,
    );

/// Per-device favourites + Recently played (max 20, newest first, deduped).
class LocalLibraryController extends Notifier<LocalLibraryState> {
  bool _disposed = false;
  bool _loaded = false;
  Future<void>? _loadFuture;
  Timer? _tracker;
  String? _playingTrackId;
  int _playingSeconds = 0;

  @override
  LocalLibraryState build() {
    ref.onDispose(() {
      _disposed = true;
      _tracker?.cancel();
      _tracker = null;
    });
    _loadFuture = _load();
    _tracker = Timer.periodic(const Duration(seconds: 1), (_) => _onSecond());
    return const LocalLibraryState.initial();
  }

  Future<void> _load() async {
    List<SavedTrack> favourites = const <SavedTrack>[];
    List<SavedTrack> recent = const <SavedTrack>[];
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      favourites = _decodeList(prefs.getString(localLibraryFavouritesKey));
      recent = _decodeList(prefs.getString(localLibraryRecentKey));
    } catch (_) {
      // Corrupt / unavailable storage starts empty rather than crashing.
    }
    if (_disposed) return;
    _loaded = true;
    state = LocalLibraryState(
      loaded: true,
      favourites: favourites,
      recent: recent.take(localLibraryRecentLimit).toList(),
    );
  }

  List<SavedTrack> _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const <SavedTrack>[];
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! List) return const <SavedTrack>[];
      final List<SavedTrack> out = <SavedTrack>[];
      final Set<String> seen = <String>{};
      for (final Object? item in decoded) {
        final SavedTrack? track = SavedTrack.tryParse(item);
        if (track == null || !seen.add(track.id)) continue;
        out.add(track);
      }
      return out;
    } catch (_) {
      return const <SavedTrack>[];
    }
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    await (_loadFuture ??= _load());
  }

  /// Resolves once the persisted favourites / recent lists are loaded.
  Future<void> ready() => _ensureLoaded();

  Future<void> _persist() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        localLibraryFavouritesKey,
        jsonEncode(state.favourites.map((SavedTrack t) => t.toJson()).toList()),
      );
      await prefs.setString(
        localLibraryRecentKey,
        jsonEncode(state.recent.map((SavedTrack t) => t.toJson()).toList()),
      );
    } catch (_) {
      // Persistence is best-effort; in-memory state remains authoritative.
    }
  }

  Future<void> toggleFavourite(SavedTrack track) async {
    await _ensureLoaded();
    if (_disposed) return;
    final bool exists = state.favourites.any(
      (SavedTrack t) => t.id == track.id,
    );
    final List<SavedTrack> next = exists
        ? state.favourites.where((SavedTrack t) => t.id != track.id).toList()
        : <SavedTrack>[
            track,
            ...state.favourites.where((SavedTrack t) => t.id != track.id),
          ];
    state = state.copyWith(favourites: next);
    await _persist();
  }

  Future<void> addRecent(SavedTrack track) async {
    await _ensureLoaded();
    if (_disposed) return;
    final List<SavedTrack> next = <SavedTrack>[
      track,
      ...state.recent.where((SavedTrack t) => t.id != track.id),
    ];
    state = state.copyWith(recent: next.take(localLibraryRecentLimit).toList());
    await _persist();
  }

  Future<void> clearRecent() async {
    await _ensureLoaded();
    if (_disposed) return;
    state = state.copyWith(recent: const <SavedTrack>[]);
    await _persist();
  }

  void _onSecond() {
    if (_disposed) return;
    final TimelineState timeline = ref.read(timelineControllerProvider);
    if (!timeline.isPlaying || !timeline.hasTrack || timeline.trackId == null) {
      _playingTrackId = null;
      _playingSeconds = 0;
      return;
    }
    if (_playingTrackId != timeline.trackId) {
      _playingTrackId = timeline.trackId;
      _playingSeconds = 0;
    }
    _playingSeconds++;
    if (_playingSeconds == localLibraryRecentThreshold.inSeconds) {
      unawaited(addRecent(SavedTrack.fromTimeline(timeline)));
    }
  }
}
