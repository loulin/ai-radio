import 'dart:async';

import 'package:ai_radio/src/core/api/api.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/room/room.dart';
import 'package:ai_radio/src/features/library/library_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/library_test_support.dart';

ProviderContainer _container(FakeLibraryApi api) {
  final ProviderContainer container = ProviderContainer(
    overrides: [
      radioApiProvider.overrideWith((Ref ref) async => api),
      roomControllerProvider.overrideWith(() => FakeLibraryRoomController(api)),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxPumps = 40,
}) async {
  for (int i = 0; i < maxPumps && !condition(); i++) {
    await tester.pump();
  }
  expect(condition(), isTrue, reason: 'condition was not reached');
  await tester.pump();
}

List<TrackDto> _page(String prefix, int count, {int trackNoStart = 1}) {
  return List<TrackDto>.generate(
    count,
    (int i) => libraryTrack(
      id: '$prefix-$i',
      trackNo: trackNoStart + i,
      title: '$prefix 曲目 $i',
    ),
  );
}

void main() {
  testWidgets(
    'first load requests 30 items at offset 0 and hides a zero count',
    (WidgetTester tester) async {
      final FakeLibraryApi api = FakeLibraryApi(
        listHandler: (LibraryListRequest request) async => TrackListResponse(
          items: _page('t', 30, trackNoStart: 100),
          total: 100,
        ),
      );
      final ProviderContainer container = _container(api);
      container.read(libraryControllerProvider);
      LibraryState read() => container.read(libraryControllerProvider);

      expect(read().isLoadingFirst, isTrue);
      expect(read().countLabel, '\u2026');
      expect(read().tracks, isEmpty);

      await _pumpUntil(tester, () => !read().isLoadingFirst);
      expect(api.listRequests, hasLength(1));
      final LibraryListRequest request = api.listRequests.single;
      expect(request.limit, 30);
      expect(request.offset, 0);
      expect(request.query, isNull);
      expect(request.audioStatus, isNull);
      expect(request.pinned, isNull);

      final LibraryState state = read();
      expect(state.tracks, hasLength(30));
      expect(state.total, 100);
      expect(state.countLabel, '100');
      expect(state.hasMore, isTrue);
      expect(state.error, isNull);
      expect(state.isEmptyResult, isFalse);
    },
  );

  testWidgets('search debounces 250ms and restarts the timer on each edit', (
    WidgetTester tester,
  ) async {
    final FakeLibraryApi api = FakeLibraryApi(
      listHandler: (LibraryListRequest request) async {
        if (request.query == null) {
          return TrackListResponse(
            items: <TrackDto>[libraryTrack(id: 'base')],
            total: 1,
          );
        }
        return TrackListResponse(
          items: <TrackDto>[
            libraryTrack(
              id: 'q-${request.query}',
              title: '结果 ${request.query}',
            ),
          ],
          total: 1,
        );
      },
    );
    final ProviderContainer container = _container(api);
    final LibraryController controller = container.read(
      libraryControllerProvider.notifier,
    );
    LibraryState read() => container.read(libraryControllerProvider);
    await _pumpUntil(
      tester,
      () => api.listRequests.length == 1 && !read().isLoadingFirst,
    );

    controller.search('雨');
    await tester.pump(const Duration(milliseconds: 200));
    expect(api.listRequests, hasLength(1));

    controller.search('雨夜');
    await tester.pump(const Duration(milliseconds: 200));
    expect(api.listRequests, hasLength(1));
    expect(read().query, '雨夜');
    expect(read().countLabel, '\u2026');
    expect(
      read().tracks.single.id,
      'base',
      reason: 'old rows stay until replaced',
    );

    await tester.pump(const Duration(milliseconds: 50));
    await _pumpUntil(tester, () => api.listRequests.length == 2);
    await _pumpUntil(tester, () => !read().isLoadingFirst);
    expect(api.listRequests.last.query, '雨夜');
    expect(api.listRequests.last.offset, 0);
    expect(api.listRequests.last.limit, 30);
    expect(read().tracks.single.title, '结果 雨夜');
    expect(read().countLabel, '1');
  });

  testWidgets('stale first-page response is ignored when the query changes', (
    WidgetTester tester,
  ) async {
    final List<Completer<TrackListResponse>> completers =
        <Completer<TrackListResponse>>[];
    final FakeLibraryApi api = FakeLibraryApi(
      listHandler: (LibraryListRequest request) {
        final Completer<TrackListResponse> completer =
            Completer<TrackListResponse>();
        completers.add(completer);
        return completer.future;
      },
    );
    final ProviderContainer container = _container(api);
    final LibraryController controller = container.read(
      libraryControllerProvider.notifier,
    );
    LibraryState read() => container.read(libraryControllerProvider);
    await _pumpUntil(tester, () => api.listRequests.length == 1);

    controller.search('雨');
    await tester.pump(const Duration(milliseconds: 249));
    expect(api.listRequests, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    await _pumpUntil(tester, () => api.listRequests.length == 2);
    expect(api.listRequests.last.query, '雨');

    completers[0].complete(
      TrackListResponse(
        items: <TrackDto>[libraryTrack(id: 'old', title: '旧结果')],
        total: 1,
      ),
    );
    await tester.pump();
    expect(read().tracks, isEmpty);
    expect(read().isLoadingFirst, isTrue);
    expect(read().countLabel, '\u2026');

    completers[1].complete(
      TrackListResponse(
        items: <TrackDto>[libraryTrack(id: 'new', title: '雨夜')],
        total: 1,
      ),
    );
    await tester.pump();
    expect(read().tracks.single.id, 'new');
    expect(read().total, 1);
    expect(read().isLoadingFirst, isFalse);
    expect(read().countLabel, '1');
    expect(read().hasMore, isFalse);
  });

  testWidgets(
    'filter change sends audio_status, resets offset and replaces rows',
    (WidgetTester tester) async {
      final FakeLibraryApi api = FakeLibraryApi(
        listHandler: (LibraryListRequest request) async {
          if (request.audioStatus == TrackAudioStatus.evicted) {
            return TrackListResponse(
              items: <TrackDto>[
                libraryTrack(
                  id: 'evicted-1',
                  trackNo: 7,
                  title: '旧磁带',
                  audioStatus: TrackAudioStatus.evicted,
                ),
              ],
              total: 1,
            );
          }
          if (request.offset == 0) {
            return TrackListResponse(items: _page('a', 30), total: 60);
          }
          return TrackListResponse(
            items: _page('b', 30, trackNoStart: 31),
            total: 60,
          );
        },
      );
      final ProviderContainer container = _container(api);
      final LibraryController controller = container.read(
        libraryControllerProvider.notifier,
      );
      LibraryState read() => container.read(libraryControllerProvider);
      await _pumpUntil(
        tester,
        () => api.listRequests.length == 1 && !read().isLoadingFirst,
      );

      unawaited(controller.loadMore());
      await _pumpUntil(tester, () => read().tracks.length == 60);
      expect(api.listRequests.last.offset, 30);
      expect(read().hasMore, isFalse);

      controller.setFilter(LibraryFilter.evicted);
      await _pumpUntil(
        tester,
        () => api.listRequests.length == 3 && !read().isLoadingFirst,
      );
      final LibraryListRequest filtered = api.listRequests.last;
      expect(filtered.audioStatus, TrackAudioStatus.evicted);
      expect(filtered.offset, 0);
      expect(filtered.limit, 30);
      expect(filtered.query, isNull);
      expect(read().filter, LibraryFilter.evicted);
      expect(read().tracks.map((TrackDto t) => t.id), <String>['evicted-1']);
      expect(read().total, 1);
      expect(read().hasMore, isFalse);
      expect(read().countLabel, '1');

      controller.setFilter(LibraryFilter.all);
      await _pumpUntil(
        tester,
        () => api.listRequests.length == 4 && !read().isLoadingFirst,
      );
      expect(api.listRequests.last.audioStatus, isNull);
      expect(api.listRequests.last.offset, 0);
      expect(read().tracks, hasLength(30));
    },
  );

  testWidgets('loadMore uses the current length as offset and stops at total', (
    WidgetTester tester,
  ) async {
    Completer<TrackListResponse>? secondPage;
    final FakeLibraryApi api = FakeLibraryApi(
      listHandler: (LibraryListRequest request) {
        if (request.offset == 0) {
          return Future<TrackListResponse>.value(
            TrackListResponse(items: _page('p1', 30), total: 45),
          );
        }
        secondPage = Completer<TrackListResponse>();
        return secondPage!.future;
      },
    );
    final ProviderContainer container = _container(api);
    final LibraryController controller = container.read(
      libraryControllerProvider.notifier,
    );
    LibraryState read() => container.read(libraryControllerProvider);
    await _pumpUntil(
      tester,
      () => api.listRequests.length == 1 && !read().isLoadingFirst,
    );
    expect(read().total, 45);
    expect(read().hasMore, isTrue);

    unawaited(controller.loadMore());
    await _pumpUntil(tester, () => api.listRequests.length == 2);
    expect(read().isLoadingMore, isTrue);
    expect(read().tracks, hasLength(30));
    expect(read().total, 45);
    expect(read().countLabel, '45');
    expect(api.listRequests.last.offset, 30);
    expect(api.listRequests.last.limit, 30);

    secondPage!.complete(
      TrackListResponse(items: _page('p2', 15, trackNoStart: 31), total: 45),
    );
    await tester.pump();
    await tester.pump();
    expect(read().tracks, hasLength(45));
    expect(read().total, 45);
    expect(read().hasMore, isFalse);
    expect(read().isLoadingMore, isFalse);
    expect(read().tracks.last.id, 'p2-14');

    unawaited(controller.loadMore());
    await tester.pump();
    expect(api.listRequests, hasLength(2));
  });

  testWidgets('stale load-more response is ignored after a new search', (
    WidgetTester tester,
  ) async {
    Completer<TrackListResponse>? loadMoreCompleter;
    Completer<TrackListResponse>? searchCompleter;
    final FakeLibraryApi api = FakeLibraryApi(
      listHandler: (LibraryListRequest request) {
        if (request.query == '雨') {
          searchCompleter = Completer<TrackListResponse>();
          return searchCompleter!.future;
        }
        if (request.offset == 0) {
          return Future<TrackListResponse>.value(
            TrackListResponse(items: _page('old', 30), total: 60),
          );
        }
        loadMoreCompleter = Completer<TrackListResponse>();
        return loadMoreCompleter!.future;
      },
    );
    final ProviderContainer container = _container(api);
    final LibraryController controller = container.read(
      libraryControllerProvider.notifier,
    );
    LibraryState read() => container.read(libraryControllerProvider);
    await _pumpUntil(
      tester,
      () => api.listRequests.length == 1 && !read().isLoadingFirst,
    );

    unawaited(controller.loadMore());
    await _pumpUntil(tester, () => api.listRequests.length == 2);
    expect(read().isLoadingMore, isTrue);

    controller.search('雨');
    await tester.pump(const Duration(milliseconds: 250));
    await _pumpUntil(tester, () => api.listRequests.length == 3);
    expect(api.listRequests.last.query, '雨');
    expect(api.listRequests.last.offset, 0);

    loadMoreCompleter!.complete(
      TrackListResponse(items: _page('more', 30, trackNoStart: 31), total: 60),
    );
    await tester.pump();
    expect(read().tracks, hasLength(30));
    expect(read().tracks.first.id, 'old-0');
    expect(read().isLoadingMore, isFalse);
    expect(read().isLoadingFirst, isTrue);
    expect(read().countLabel, '\u2026');

    searchCompleter!.complete(
      TrackListResponse(
        items: <TrackDto>[libraryTrack(id: 'rain', title: '雨夜末班车')],
        total: 1,
      ),
    );
    await tester.pump();
    expect(read().tracks.single.id, 'rain');
    expect(read().total, 1);
    expect(read().isLoadingFirst, isFalse);
    expect(read().hasMore, isFalse);
  });

  testWidgets(
    'empty result reports total 0 and is distinguishable from loading',
    (WidgetTester tester) async {
      final FakeLibraryApi api = FakeLibraryApi(
        listHandler: (LibraryListRequest request) async =>
            TrackListResponse(items: const <TrackDto>[], total: 0),
      );
      final ProviderContainer container = _container(api);
      container.read(libraryControllerProvider);
      LibraryState read() => container.read(libraryControllerProvider);
      expect(read().isEmptyResult, isFalse);
      expect(read().countLabel, '\u2026');

      await _pumpUntil(tester, () => !read().isLoadingFirst);
      expect(read().tracks, isEmpty);
      expect(read().total, 0);
      expect(read().countLabel, '0');
      expect(read().isEmptyResult, isTrue);
      expect(read().hasMore, isFalse);
      expect(read().error, isNull);
    },
  );

  testWidgets('initial error surfaces user copy, keeps … and retries', (
    WidgetTester tester,
  ) async {
    bool fail = true;
    final FakeLibraryApi api = FakeLibraryApi(
      listHandler: (LibraryListRequest request) async {
        if (fail) {
          throw RadioApiException(status: 500, detail: 'boom');
        }
        return TrackListResponse(items: _page('r', 2), total: 2);
      },
    );
    final ProviderContainer container = _container(api);
    final LibraryController controller = container.read(
      libraryControllerProvider.notifier,
    );
    LibraryState read() => container.read(libraryControllerProvider);
    await _pumpUntil(
      tester,
      () => !read().isLoadingFirst && read().error != null,
    );
    expect(read().tracks, isEmpty);
    expect(read().error, kRadioUnknownErrorMessage);
    expect(read().errorIsLoadMore, isFalse);
    expect(read().countLabel, '\u2026');
    expect(read().isEmptyResult, isFalse);

    fail = false;
    unawaited(controller.retry());
    await _pumpUntil(
      tester,
      () => read().error == null && read().tracks.length == 2,
    );
    expect(api.listRequests, hasLength(2));
    expect(api.listRequests.last.offset, 0);
    expect(read().total, 2);
    expect(read().countLabel, '2');
  });

  testWidgets(
    'load-more error preserves rows and retry fetches the same offset',
    (WidgetTester tester) async {
      bool failMore = true;
      final FakeLibraryApi api = FakeLibraryApi(
        listHandler: (LibraryListRequest request) async {
          if (request.offset == 0) {
            return TrackListResponse(items: _page('p1', 30), total: 60);
          }
          if (failMore) {
            throw RadioApiException(code: 'TRACK_NOT_FOUND');
          }
          return TrackListResponse(
            items: _page('p2', 30, trackNoStart: 31),
            total: 60,
          );
        },
      );
      final ProviderContainer container = _container(api);
      final LibraryController controller = container.read(
        libraryControllerProvider.notifier,
      );
      LibraryState read() => container.read(libraryControllerProvider);
      await _pumpUntil(
        tester,
        () => api.listRequests.length == 1 && !read().isLoadingFirst,
      );

      unawaited(controller.loadMore());
      await _pumpUntil(tester, () => read().error != null);
      expect(read().tracks, hasLength(30));
      expect(read().total, 60);
      expect(read().hasMore, isTrue);
      expect(read().isLoadingMore, isFalse);
      expect(read().errorIsLoadMore, isTrue);
      expect(read().error, '这首歌已经不在曲库里了。');

      unawaited(controller.loadMore());
      await tester.pump();
      expect(api.listRequests, hasLength(2));

      failMore = false;
      unawaited(controller.retry());
      await _pumpUntil(tester, () => read().tracks.length == 60);
      expect(api.listRequests, hasLength(3));
      expect(api.listRequests.last.offset, 30);
      expect(read().error, isNull);
      expect(read().errorIsLoadMore, isFalse);
      expect(read().hasMore, isFalse);
      expect(read().total, 60);
    },
  );

  testWidgets('search error keeps old rows until a successful retry', (
    WidgetTester tester,
  ) async {
    bool failQuery = true;
    final FakeLibraryApi api = FakeLibraryApi(
      listHandler: (LibraryListRequest request) async {
        if (request.query == '雨') {
          if (failQuery) {
            throw RadioApiException(code: 'TRACK_NOT_FOUND');
          }
          return TrackListResponse(
            items: <TrackDto>[libraryTrack(id: 'rain', title: '雨夜末班车')],
            total: 1,
          );
        }
        return TrackListResponse(items: _page('old', 2), total: 2);
      },
    );
    final ProviderContainer container = _container(api);
    final LibraryController controller = container.read(
      libraryControllerProvider.notifier,
    );
    LibraryState read() => container.read(libraryControllerProvider);
    await _pumpUntil(
      tester,
      () => api.listRequests.length == 1 && !read().isLoadingFirst,
    );
    expect(read().tracks, hasLength(2));

    controller.search('雨');
    await tester.pump(const Duration(milliseconds: 250));
    await _pumpUntil(
      tester,
      () => api.listRequests.length == 2 && read().error != null,
    );
    expect(read().tracks, hasLength(2));
    expect(read().tracks.first.id, 'old-0');
    expect(read().total, 2);
    expect(read().error, '这首歌已经不在曲库里了。');
    expect(read().errorIsLoadMore, isFalse);

    failQuery = false;
    unawaited(controller.retry());
    await _pumpUntil(
      tester,
      () => read().error == null && read().tracks.length == 1,
    );
    expect(api.listRequests, hasLength(3));
    expect(api.listRequests.last.query, '雨');
    expect(api.listRequests.last.offset, 0);
    expect(read().tracks.single.id, 'rain');
    expect(read().total, 1);
    expect(read().countLabel, '1');
  });

  testWidgets('playTrack calls playCached, names the song and auto-dismisses', (
    WidgetTester tester,
  ) async {
    final TrackDto track = libraryTrack(id: 't1', title: '雨夜末班车');
    final FakeLibraryApi api = FakeLibraryApi(
      listHandler: (LibraryListRequest request) async =>
          TrackListResponse(items: <TrackDto>[track], total: 1),
    )..catalog['t1'] = track;
    final ProviderContainer container = _container(api);
    final LibraryController controller = container.read(
      libraryControllerProvider.notifier,
    );
    LibraryState read() => container.read(libraryControllerProvider);
    await _pumpUntil(
      tester,
      () => api.listRequests.length == 1 && !read().isLoadingFirst,
    );

    unawaited(controller.playTrack(track));
    await _pumpUntil(tester, () => read().notice != null);
    expect(api.playTrackIds, <String>['t1']);
    expect(read().notice, '已加入播放队列。');
    expect(read().noticeIsError, isFalse);
    expect(read().isBusy('t1'), isFalse);

    await tester.pump(const Duration(milliseconds: 2500));
    expect(read().notice, isNull);

    api.playError = RadioApiException(code: 'TRACK_NOT_FOUND');
    unawaited(controller.playTrack(track));
    await _pumpUntil(tester, () => read().notice != null);
    expect(api.playTrackIds, <String>['t1', 't1']);
    expect(read().notice, '这首歌已经不在曲库里了。');
    expect(read().noticeIsError, isTrue);
    await tester.pump(const Duration(milliseconds: 4499));
    expect(read().notice, isNotNull);
    await tester.pump(const Duration(milliseconds: 1));
    expect(read().notice, isNull);
  });

  testWidgets('togglePin applies the server DTO and rolls back on failure', (
    WidgetTester tester,
  ) async {
    final TrackDto track = libraryTrack(id: 't1', isPinned: false);
    final FakeLibraryApi api = FakeLibraryApi(
      listHandler: (LibraryListRequest request) async =>
          TrackListResponse(items: <TrackDto>[track], total: 1),
    )..catalog['t1'] = track;
    final ProviderContainer container = _container(api);
    final LibraryController controller = container.read(
      libraryControllerProvider.notifier,
    );
    LibraryState read() => container.read(libraryControllerProvider);
    await _pumpUntil(
      tester,
      () => api.listRequests.length == 1 && !read().isLoadingFirst,
    );

    unawaited(controller.togglePin(track));
    await _pumpUntil(
      tester,
      () => api.pinCalls == 1 && read().notice == '已收藏，不会被自动清理。',
    );
    expect(api.pinRequests.single, ('t1', true));
    expect(read().tracks.single.isPinned, isTrue);
    expect(read().noticeIsError, isFalse);
    expect(read().isBusy('t1'), isFalse);

    unawaited(controller.togglePin(read().tracks.single));
    await _pumpUntil(
      tester,
      () => api.pinCalls == 2 && read().notice == '已取消收藏。',
    );
    expect(api.pinRequests.last, ('t1', false));
    expect(read().tracks.single.isPinned, isFalse);

    api.pinError = RadioApiException(code: 'TRACK_NOT_FOUND');
    unawaited(controller.togglePin(read().tracks.single));
    await _pumpUntil(tester, () => api.pinCalls == 3 && read().noticeIsError);
    expect(read().tracks.single.isPinned, isFalse);
    expect(read().notice, '这首歌已经不在曲库里了。');
    expect(
      api.listRequests,
      hasLength(1),
      reason: 'pin does not reload the list',
    );
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('evicted regenerate surfaces queue ticket, cache hit and error', (
    WidgetTester tester,
  ) async {
    final TrackDto available = libraryTrack(id: 'a1', title: '雨夜末班车');
    final TrackDto evicted = libraryTrack(
      id: 'ev-1',
      trackNo: 7,
      title: '旧磁带',
      audioStatus: TrackAudioStatus.evicted,
    );
    final FakeLibraryApi api = FakeLibraryApi(
      listHandler: (LibraryListRequest request) async =>
          TrackListResponse(items: <TrackDto>[available, evicted], total: 2),
    )..catalog.addAll(<String, TrackDto>{'a1': available, 'ev-1': evicted});
    final ProviderContainer container = _container(api);
    final LibraryController controller = container.read(
      libraryControllerProvider.notifier,
    );
    LibraryState read() => container.read(libraryControllerProvider);
    await _pumpUntil(
      tester,
      () => api.listRequests.length == 1 && !read().isLoadingFirst,
    );
    final TrackDto row = read().tracks[1];

    unawaited(controller.playTrack(row));
    unawaited(controller.togglePin(row));
    await tester.pump();
    expect(api.playCalls, 0);
    expect(api.pinCalls, 0);

    api.regenerateResponse = regenerateTicket(
      queuePosition: 2,
      etaSeconds: 130,
    );
    unawaited(controller.regenerateTrack(row));
    await _pumpUntil(
      tester,
      () => api.regenerateCalls == 1 && read().notice != null,
    );
    expect(api.regenerateTrackIds, <String>['ev-1']);
    expect(read().notice, '已排第 2 位 · 约 2:10');
    expect(read().noticeIsError, isFalse);
    expect(read().tracks, hasLength(2));
    expect(read().tracks[1].audioStatus, TrackAudioStatus.evicted);
    expect(read().isBusy('ev-1'), isFalse);

    api.regenerateResponse = regenerateTicket(
      outcome: CreateSongRequestOutcome.cacheHit,
    );
    unawaited(controller.regenerateTrack(read().tracks[1]));
    await _pumpUntil(
      tester,
      () => api.regenerateCalls == 2 && read().notice == '曲库里已有这一首，已为你排入',
    );
    expect(read().noticeIsError, isFalse);

    api.regenerateError = RadioApiException(
      code: 'SESSION_ACTIVE_REQUEST_LIMIT',
    );
    unawaited(controller.regenerateTrack(read().tracks[1]));
    await _pumpUntil(
      tester,
      () => api.regenerateCalls == 3 && read().noticeIsError,
    );
    expect(read().notice, '你已有一首正在生成。');
    expect(read().tracks, hasLength(2));
    expect(read().isBusy('ev-1'), isFalse);
    await tester.pump(const Duration(seconds: 5));
  });
}
