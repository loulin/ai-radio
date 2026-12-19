import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api.dart';
import '../../core/format/format.dart';
import '../../core/models/models.dart';
import '../../core/room/room.dart';

/// Number of tracks requested per page by the library.
const int libraryPageSize = 30;

/// Debounce applied to the library search field.
const Duration librarySearchDebounce = Duration(milliseconds: 250);

/// The three text filters of the library screen.
///
/// The wire mapping matches `GET /tracks`: `all` omits `audio_status`,
/// `available` sends `available` and `evicted` sends `evicted`.
enum LibraryFilter {
  all('全部', null),
  available('随时可播', TrackAudioStatus.available),
  evicted('已归档', TrackAudioStatus.evicted);

  const LibraryFilter(this.label, this.audioStatus);

  final String label;
  final TrackAudioStatus? audioStatus;
}

const Object _unset = Object();

/// State owned by [LibraryController].
///
/// [tracks] and [total] always describe the last successful response. While
/// a fresh first page is in flight, [countLabel] shows an ellipsis instead of
/// flashing a stale count (or zero).
@immutable
class LibraryState {
  const LibraryState({
    this.tracks = const <TrackDto>[],
    this.total,
    this.query = '',
    this.filter = LibraryFilter.all,
    this.isLoadingFirst = true,
    this.isLoadingMore = false,
    this.hasMore = false,
    this.error,
    this.errorIsLoadMore = false,
    this.notice,
    this.noticeIsError = false,
    this.busyTrackIds = const <String>{},
  });

  final List<TrackDto> tracks;
  final int? total;
  final String query;
  final LibraryFilter filter;
  final bool isLoadingFirst;
  final bool isLoadingMore;
  final bool hasMore;

  /// User-facing copy for the latest failed request, if any.
  final String? error;

  /// True when [error] belongs to loading the next page (the old rows are
  /// still in [tracks]); false for a first-page failure.
  final bool errorIsLoadMore;

  /// Short action feedback (e.g. after play / pin / regenerate).
  final String? notice;
  final bool noticeIsError;

  /// Track ids with an in-flight row action; buttons are disabled meanwhile.
  final Set<String> busyTrackIds;

  /// Header count. Never shows 0 before the first page has completed.
  String get countLabel =>
      isLoadingFirst ? '\u2026' : (total?.toString() ?? '\u2026');

  bool get isEmptyResult => !isLoadingFirst && error == null && tracks.isEmpty;

  bool isBusy(String trackId) => busyTrackIds.contains(trackId);

  LibraryState copyWith({
    List<TrackDto>? tracks,
    Object? total = _unset,
    String? query,
    LibraryFilter? filter,
    bool? isLoadingFirst,
    bool? isLoadingMore,
    bool? hasMore,
    Object? error = _unset,
    bool? errorIsLoadMore,
    Object? notice = _unset,
    bool? noticeIsError,
    Set<String>? busyTrackIds,
  }) {
    return LibraryState(
      tracks: tracks ?? this.tracks,
      total: identical(total, _unset) ? this.total : total as int?,
      query: query ?? this.query,
      filter: filter ?? this.filter,
      isLoadingFirst: isLoadingFirst ?? this.isLoadingFirst,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      hasMore: hasMore ?? this.hasMore,
      error: identical(error, _unset) ? this.error : error as String?,
      errorIsLoadMore: errorIsLoadMore ?? this.errorIsLoadMore,
      notice: identical(notice, _unset) ? this.notice : notice as String?,
      noticeIsError: noticeIsError ?? this.noticeIsError,
      busyTrackIds: busyTrackIds ?? this.busyTrackIds,
    );
  }
}

/// Owns the library query: first page, debounced search, filter, pagination
/// and row actions. Every first-page request bumps a generation number so a
/// late response for an older query/filter is ignored.
class LibraryController extends Notifier<LibraryState> {
  Timer? _debounce;
  Timer? _noticeTimer;
  bool _disposed = false;
  bool _started = false;
  int _requestGeneration = 0;
  int _noticeGeneration = 0;

  @override
  LibraryState build() {
    _debounce?.cancel();
    _noticeTimer?.cancel();
    _debounce = null;
    _noticeTimer = null;
    _disposed = false;
    _started = false;
    _requestGeneration = 0;
    _noticeGeneration = 0;
    ref.onDispose(() {
      _disposed = true;
      _debounce?.cancel();
      _debounce = null;
      _noticeTimer?.cancel();
      _noticeTimer = null;
      _requestGeneration++;
      _noticeGeneration++;
    });
    scheduleMicrotask(() {
      if (_disposed || _started) return;
      unawaited(_loadFirstPage());
    });
    return const LibraryState();
  }

  /// Updates the search text immediately and requests the first page after
  /// [librarySearchDebounce]. In-flight responses for the previous query are
  /// discarded as soon as the text changes.
  void search(String value) {
    if (_disposed || value == state.query) return;
    _debounce?.cancel();
    _requestGeneration++;
    state = state.copyWith(
      query: value,
      isLoadingFirst: true,
      isLoadingMore: false,
      error: null,
      errorIsLoadMore: false,
    );
    _debounce = Timer(librarySearchDebounce, () {
      _debounce = null;
      if (_disposed) return;
      unawaited(_loadFirstPage());
    });
  }

  /// Switches the audio-status filter, resets pagination and loads page one
  /// immediately with the current query text.
  void setFilter(LibraryFilter filter) {
    if (_disposed || filter == state.filter) return;
    _debounce?.cancel();
    _debounce = null;
    state = state.copyWith(filter: filter);
    unawaited(_loadFirstPage());
  }

  Future<void> _loadFirstPage() async {
    if (_disposed) return;
    _debounce?.cancel();
    _debounce = null;
    final int generation = ++_requestGeneration;
    _started = true;
    final String query = state.query.trim();
    final LibraryFilter filter = state.filter;
    state = state.copyWith(
      isLoadingFirst: true,
      isLoadingMore: false,
      error: null,
      errorIsLoadMore: false,
    );
    try {
      final RadioApi api = await ref.read(radioApiProvider.future);
      final TrackListResponse response = await api.listTracks(
        query: query.isEmpty ? null : query,
        audioStatus: filter.audioStatus,
        limit: libraryPageSize,
        offset: 0,
      );
      if (_disposed || generation != _requestGeneration) return;
      final List<TrackDto> items = List<TrackDto>.unmodifiable(response.items);
      state = state.copyWith(
        tracks: items,
        total: response.total,
        isLoadingFirst: false,
        isLoadingMore: false,
        hasMore: items.isNotEmpty && items.length < response.total,
        error: null,
        errorIsLoadMore: false,
      );
    } catch (error) {
      if (_disposed || generation != _requestGeneration) return;
      state = state.copyWith(
        isLoadingFirst: false,
        isLoadingMore: false,
        error: _userMessage(error),
        errorIsLoadMore: false,
      );
    }
  }

  /// Requests the next page when the list is near its bottom.
  Future<void> loadMore() async {
    if (_disposed) return;
    final LibraryState current = state;
    if (current.isLoadingFirst ||
        current.isLoadingMore ||
        !current.hasMore ||
        current.error != null) {
      return;
    }
    await _loadMorePage();
  }

  Future<void> _loadMorePage() async {
    if (_disposed) return;
    final int generation = _requestGeneration;
    final String query = state.query.trim();
    final LibraryFilter filter = state.filter;
    final int offset = state.tracks.length;
    state = state.copyWith(
      isLoadingMore: true,
      error: null,
      errorIsLoadMore: false,
    );
    try {
      final RadioApi api = await ref.read(radioApiProvider.future);
      final TrackListResponse response = await api.listTracks(
        query: query.isEmpty ? null : query,
        audioStatus: filter.audioStatus,
        limit: libraryPageSize,
        offset: offset,
      );
      if (_disposed || generation != _requestGeneration) return;
      final Set<String> ids = state.tracks.map((t) => t.id).toSet();
      final List<TrackDto> appended = <TrackDto>[...state.tracks];
      for (final TrackDto item in response.items) {
        if (ids.add(item.id)) appended.add(item);
      }
      state = state.copyWith(
        tracks: List<TrackDto>.unmodifiable(appended),
        total: response.total,
        isLoadingMore: false,
        hasMore: response.items.isNotEmpty && appended.length < response.total,
        error: null,
        errorIsLoadMore: false,
      );
    } catch (error) {
      if (_disposed || generation != _requestGeneration) return;
      state = state.copyWith(
        isLoadingMore: false,
        error: _userMessage(error),
        errorIsLoadMore: true,
      );
    }
  }

  /// Retries whichever request failed while keeping the old list in place.
  Future<void> retry() async {
    if (_disposed) return;
    final LibraryState current = state;
    if (current.error == null) return;
    if (current.errorIsLoadMore && current.tracks.isNotEmpty) {
      await _loadMorePage();
    } else {
      await _loadFirstPage();
    }
  }

  /// Adds an available track to tonight's playback queue via `play-cached`.
  Future<void> playTrack(TrackDto track) async {
    if (_disposed || track.audioStatus != TrackAudioStatus.available) return;
    if (state.isBusy(track.id)) return;
    _setBusy(track.id, true);
    try {
      await ref.read(roomControllerProvider.notifier).playCached(track.id);
      _showNotice('已加入播放队列。');
    } catch (error) {
      _showNotice(_userMessage(error), isError: true);
    } finally {
      if (!_disposed) _setBusy(track.id, false);
    }
  }

  /// Flips the pin state, then writes the server's returned DTO back.
  Future<void> togglePin(TrackDto track) async {
    if (_disposed || track.audioStatus != TrackAudioStatus.available) return;
    if (state.isBusy(track.id)) return;
    _setBusy(track.id, true);
    try {
      final TrackDto updated = await ref
          .read(roomControllerProvider.notifier)
          .pin(track.id, !track.isPinned);
      if (_disposed) return;
      _replaceTrack(updated);
      _showNotice(updated.isPinned ? '已收藏，不会被自动清理。' : '已取消收藏。');
    } catch (error) {
      _showNotice(_userMessage(error), isError: true);
    } finally {
      if (!_disposed) _setBusy(track.id, false);
    }
  }

  /// Re-creates an evicted track and surfaces the queue ticket inline.
  Future<void> regenerateTrack(TrackDto track) async {
    if (_disposed || track.audioStatus != TrackAudioStatus.evicted) return;
    if (state.isBusy(track.id)) return;
    _setBusy(track.id, true);
    try {
      final CreateSongRequestResponse response = await ref
          .read(roomControllerProvider.notifier)
          .regenerate(track.id);
      if (_disposed) return;
      _showNotice(_regenerateNotice(response));
    } catch (error) {
      _showNotice(_userMessage(error), isError: true);
    } finally {
      if (!_disposed) _setBusy(track.id, false);
    }
  }

  String _regenerateNotice(CreateSongRequestResponse response) {
    if (response.outcome == CreateSongRequestOutcome.cacheHit) {
      return '曲库里已有这一首，已为你排入';
    }
    final SongRequestDto? request = response.request;
    if (request != null && request.queuePosition != null) {
      final String position = '已排第 ${request.queuePosition} 位';
      final int? eta = request.etaSeconds;
      return eta == null ? position : '$position · ${formatEtaLabel(eta)}';
    }
    return '已重新排入制作。';
  }

  void _replaceTrack(TrackDto updated) {
    final int index = state.tracks.indexWhere((t) => t.id == updated.id);
    if (index < 0) return;
    final List<TrackDto> next = List<TrackDto>.of(state.tracks);
    next[index] = updated;
    state = state.copyWith(tracks: List<TrackDto>.unmodifiable(next));
  }

  void _setBusy(String trackId, bool busy) {
    if (_disposed) return;
    final Set<String> next = Set<String>.of(state.busyTrackIds);
    if (busy) {
      next.add(trackId);
    } else {
      next.remove(trackId);
    }
    state = state.copyWith(busyTrackIds: Set<String>.unmodifiable(next));
  }

  void _showNotice(String message, {bool isError = false}) {
    if (_disposed) return;
    _noticeTimer?.cancel();
    final int generation = ++_noticeGeneration;
    state = state.copyWith(notice: message, noticeIsError: isError);
    _noticeTimer = Timer(
      isError
          ? const Duration(milliseconds: 4500)
          : const Duration(milliseconds: 2500),
      () {
        if (_disposed || generation != _noticeGeneration) return;
        state = state.copyWith(notice: null, noticeIsError: false);
      },
    );
  }

  String _userMessage(Object error) {
    return error is RadioApiException
        ? error.userMessage
        : kRadioUnknownErrorMessage;
  }
}

final NotifierProvider<LibraryController, LibraryState>
libraryControllerProvider = NotifierProvider<LibraryController, LibraryState>(
  LibraryController.new,
);
