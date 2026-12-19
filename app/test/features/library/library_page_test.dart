import 'dart:async';

import 'package:ai_radio/src/core/api/api.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/room/room.dart';
import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:ai_radio/src/features/library/library_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/library_test_support.dart';

class _Harness {
  _Harness({required this.api, required this.container});

  final FakeLibraryApi api;
  final ProviderContainer container;

  LibraryState get state => container.read(libraryControllerProvider);
}

Future<_Harness> _pumpLibrary(WidgetTester tester, FakeLibraryApi api) async {
  tester.view.physicalSize = const Size(393, 852);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final ProviderContainer container = ProviderContainer(
    overrides: [
      radioApiProvider.overrideWith((Ref ref) async => api),
      roomControllerProvider.overrideWith(() => FakeLibraryRoomController(api)),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Builder(
          builder: (BuildContext context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: const Scaffold(body: LibraryPage()),
          ),
        ),
      ),
    ),
  );
  return _Harness(api: api, container: container);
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

List<TrackDto> _page(String prefix, int count, {int startNo = 1}) {
  return List<TrackDto>.generate(
    count,
    (int i) => libraryTrack(
      id: '$prefix-$i',
      trackNo: startNo + i,
      title: '$prefix 曲目 $i',
    ),
  );
}

void main() {
  testWidgets(
    'renders library chrome, count placeholder, rows and archived actions',
    (WidgetTester tester) async {
      final Completer<TrackListResponse> pending =
          Completer<TrackListResponse>();
      final FakeLibraryApi api = FakeLibraryApi(
        listHandler: (LibraryListRequest request) => pending.future,
      );
      final _Harness harness = await _pumpLibrary(tester, api);
      await _pumpUntil(tester, () => api.listRequests.length == 1);

      expect(find.text('电台曲库'), findsOneWidget);
      expect(find.text('曲库'), findsOneWidget);
      expect(find.byKey(const ValueKey('library-total')), findsOneWidget);
      expect(find.text('\u2026'), findsOneWidget);
      expect(find.text('0'), findsNothing);
      expect(find.text('全部'), findsOneWidget);
      expect(find.text('随时可播'), findsOneWidget);
      expect(find.text('已归档'), findsOneWidget);
      expect(find.text('搜索歌名或风格'), findsOneWidget);
      expect(find.byType(AtmosphereBackdrop), findsOneWidget);
      expect(find.byType(RadioSurfaceScope), findsOneWidget);
      expect(find.byType(SafeArea), findsWidgets);
      expect(harness.state.tracks, isEmpty);

      final TrackDto available = libraryTrack(
        id: 'a1',
        trackNo: 104,
        title: '雨夜末班车',
        caption: '城市民谣',
        durationSec: 120,
        playCount: 3,
      );
      final TrackDto evicted = libraryTrack(
        id: 'ev-1',
        trackNo: 7,
        title: '旧磁带',
        caption: '',
        durationSec: 75,
        playCount: 0,
        audioStatus: TrackAudioStatus.evicted,
      );
      pending.complete(
        TrackListResponse(items: <TrackDto>[available, evicted], total: 100),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('100'), findsOneWidget);
      expect(find.text('\u2026'), findsNothing);
      expect(find.text('雨夜末班车'), findsOneWidget);
      expect(find.text('#104 · 城市民谣 · 02:00\n播过 3 次 · 随时可播'), findsOneWidget);
      expect(find.text('旧磁带'), findsOneWidget);
      expect(find.text('#007 · 01:15\n播过 0 次 · 已归档'), findsOneWidget);
      expect(find.byTooltip('加入播放队列'), findsOneWidget);
      expect(find.byTooltip('收藏曲目'), findsOneWidget);
      expect(find.text('重新制作'), findsOneWidget);
      expect(find.byTooltip('取消收藏'), findsNothing);
    },
  );

  testWidgets(
    'search debounces into q and filter shows empty result with controls kept',
    (WidgetTester tester) async {
      final FakeLibraryApi api = FakeLibraryApi(
        listHandler: (LibraryListRequest request) async {
          if (request.query == '雨' && request.audioStatus == null) {
            return TrackListResponse(
              items: <TrackDto>[libraryTrack(id: 'rain', title: '雨夜末班车')],
              total: 1,
            );
          }
          if (request.query == '雨' &&
              request.audioStatus == TrackAudioStatus.evicted) {
            return TrackListResponse(items: const <TrackDto>[], total: 0);
          }
          if (request.query == '雨' &&
              request.audioStatus == TrackAudioStatus.available) {
            return TrackListResponse(
              items: <TrackDto>[
                libraryTrack(id: 'rain-playable', title: '雨夜末班车'),
              ],
              total: 1,
            );
          }
          return TrackListResponse(items: _page('p', 30), total: 100);
        },
      );
      final _Harness harness = await _pumpLibrary(tester, api);
      await _pumpUntil(
        tester,
        () => api.listRequests.length == 1 && !harness.state.isLoadingFirst,
      );
      expect(find.text('100'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('library-search-field')),
        '雨',
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(api.listRequests, hasLength(1));
      expect(harness.state.query, '雨');
      expect(harness.state.isLoadingFirst, isTrue);
      expect(find.text('\u2026'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 50));
      await _pumpUntil(tester, () => api.listRequests.length == 2);
      await _pumpUntil(tester, () => !harness.state.isLoadingFirst);
      final LibraryListRequest searchRequest = api.listRequests.last;
      expect(searchRequest.query, '雨');
      expect(searchRequest.audioStatus, isNull);
      expect(searchRequest.offset, 0);
      expect(searchRequest.limit, 30);
      expect(find.text('雨夜末班车'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);

      await tester.tap(find.text('已归档'));
      await tester.pump();
      await _pumpUntil(tester, () => api.listRequests.length == 3);
      await _pumpUntil(tester, () => !harness.state.isLoadingFirst);
      final LibraryListRequest filterRequest = api.listRequests.last;
      expect(filterRequest.query, '雨');
      expect(filterRequest.audioStatus, TrackAudioStatus.evicted);
      expect(filterRequest.offset, 0);
      expect(filterRequest.limit, 30);
      expect(harness.state.filter, LibraryFilter.evicted);
      expect(find.text('没有找到这一段声音。'), findsOneWidget);
      expect(find.text('0'), findsOneWidget);
      expect(find.text('全部'), findsOneWidget);
      expect(find.text('随时可播'), findsOneWidget);
      expect(find.text('已归档'), findsOneWidget);
      final TextField searchField = tester.widget<TextField>(
        find.byKey(const ValueKey('library-search-field')),
      );
      expect(searchField.controller?.text, '雨');

      await tester.tap(find.text('随时可播'));
      await tester.pump();
      await _pumpUntil(tester, () => api.listRequests.length == 4);
      await _pumpUntil(tester, () => !harness.state.isLoadingFirst);
      expect(api.listRequests.last.query, '雨');
      expect(api.listRequests.last.audioStatus, TrackAudioStatus.available);
      expect(api.listRequests.last.offset, 0);
      expect(find.text('雨夜末班车'), findsOneWidget);
      expect(find.text('没有找到这一段声音。'), findsNothing);
    },
  );

  testWidgets(
    'first-page error keeps old rows, shows inline retry and recovers',
    (WidgetTester tester) async {
      bool failQuery = true;
      final FakeLibraryApi api = FakeLibraryApi(
        listHandler: (LibraryListRequest request) async {
          if (request.query == 'fail') {
            if (failQuery) throw RadioApiException(code: 'TRACK_NOT_FOUND');
            return TrackListResponse(
              items: <TrackDto>[
                libraryTrack(id: 'fixed', trackNo: 105, title: '新雨夜'),
              ],
              total: 1,
            );
          }
          return TrackListResponse(
            items: <TrackDto>[
              libraryTrack(id: 'old-1', title: '旧曲一'),
              libraryTrack(id: 'old-2', trackNo: 105, title: '旧曲二'),
            ],
            total: 2,
          );
        },
      );
      final _Harness harness = await _pumpLibrary(tester, api);
      await _pumpUntil(
        tester,
        () => api.listRequests.length == 1 && !harness.state.isLoadingFirst,
      );
      expect(find.text('旧曲一'), findsOneWidget);
      expect(find.text('旧曲二'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('library-search-field')),
        'fail',
      );
      await tester.pump(const Duration(milliseconds: 250));
      await _pumpUntil(
        tester,
        () => api.listRequests.length == 2 && harness.state.error != null,
      );
      expect(find.byKey(const ValueKey('library-error')), findsOneWidget);
      expect(find.text('这首歌已经不在曲库里了。'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('旧曲一'), findsOneWidget);
      expect(find.text('旧曲二'), findsOneWidget);
      expect(harness.state.tracks, hasLength(2));
      expect(find.text('2'), findsOneWidget);

      failQuery = false;
      await tester.tap(find.text('重试'));
      await tester.pump();
      await _pumpUntil(tester, () => api.listRequests.length == 3);
      await _pumpUntil(
        tester,
        () => harness.state.error == null && !harness.state.isLoadingFirst,
      );
      expect(find.byKey(const ValueKey('library-error')), findsNothing);
      expect(find.text('旧曲一'), findsNothing);
      expect(find.text('新雨夜'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(api.listRequests.last.query, 'fail');
      expect(api.listRequests.last.offset, 0);
    },
  );

  testWidgets(
    'initial error shows inline retry without the empty-result copy',
    (WidgetTester tester) async {
      bool fail = true;
      final FakeLibraryApi api = FakeLibraryApi(
        listHandler: (LibraryListRequest request) async {
          if (fail) throw RadioApiException(status: 500, detail: 'boom');
          return TrackListResponse(
            items: <TrackDto>[libraryTrack(id: 'r1', title: '回来了')],
            total: 1,
          );
        },
      );
      final _Harness harness = await _pumpLibrary(tester, api);
      await _pumpUntil(
        tester,
        () => api.listRequests.length == 1 && harness.state.error != null,
      );
      expect(find.byKey(const ValueKey('library-error')), findsOneWidget);
      expect(find.text(kRadioUnknownErrorMessage), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('没有找到这一段声音。'), findsNothing);
      expect(find.text('\u2026'), findsOneWidget);
      expect(find.text('0'), findsNothing);

      fail = false;
      await tester.tap(find.text('重试'));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => harness.state.error == null && !harness.state.isLoadingFirst,
      );
      expect(find.text('回来了'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.byKey(const ValueKey('library-error')), findsNothing);
    },
  );

  testWidgets(
    'row actions play, pin and regenerate update state with notices',
    (WidgetTester tester) async {
      final TrackDto available = libraryTrack(
        id: 'a1',
        title: '雨夜末班车',
        trackNo: 104,
      );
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
      api.regenerateResponse = regenerateTicket(
        queuePosition: 2,
        etaSeconds: 130,
      );
      final _Harness harness = await _pumpLibrary(tester, api);
      await _pumpUntil(
        tester,
        () => api.listRequests.length == 1 && !harness.state.isLoadingFirst,
      );

      await tester.tap(find.byTooltip('加入播放队列'));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => harness.state.notice != null && !harness.state.isBusy('a1'),
      );
      expect(api.playTrackIds, <String>['a1']);
      expect(find.text('已加入播放队列。'), findsOneWidget);
      expect(find.byKey(const ValueKey('library-notice')), findsOneWidget);

      await tester.tap(find.byTooltip('收藏曲目'));
      await tester.pump();
      await _pumpUntil(
        tester,
        () =>
            api.pinRequests.isNotEmpty &&
            harness.state.notice == '已收藏，不会被自动清理。',
      );
      expect(api.pinRequests.single, ('a1', true));
      expect(harness.state.tracks.first.isPinned, isTrue);
      expect(find.text('已收藏，不会被自动清理。'), findsOneWidget);
      expect(find.text('已加入播放队列。'), findsNothing);
      expect(find.byTooltip('取消收藏'), findsOneWidget);
      expect(find.byKey(const ValueKey('library-error')), findsNothing);

      await tester.tap(find.text('重新制作'));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => api.regenerateCalls == 1 && harness.state.notice != null,
      );
      expect(api.regenerateTrackIds, <String>['ev-1']);
      expect(find.text('已排第 2 位 · 约 2:10'), findsOneWidget);
      expect(find.text('旧磁带'), findsOneWidget);
      expect(tester.takeException(), isNull);

      api.pinError = RadioApiException(code: 'TRACK_NOT_FOUND');
      await tester.tap(find.byTooltip('取消收藏'));
      await tester.pump();
      await _pumpUntil(tester, () => harness.state.noticeIsError);
      expect(harness.state.tracks.first.isPinned, isTrue);
      expect(find.text('这首歌已经不在曲库里了。'), findsOneWidget);
      expect(find.byKey(const ValueKey('library-error')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 5));
      expect(find.byKey(const ValueKey('library-notice')), findsNothing);
    },
  );

  testWidgets(
    'scrolling within 300px of the bottom requests the next page once',
    (WidgetTester tester) async {
      final FakeLibraryApi api = FakeLibraryApi(
        listHandler: (LibraryListRequest request) async {
          if (request.offset == 0) {
            return TrackListResponse(items: _page('p1', 30), total: 60);
          }
          return TrackListResponse(
            items: _page('p2', 30, startNo: 31),
            total: 60,
          );
        },
      );
      final _Harness harness = await _pumpLibrary(tester, api);
      await _pumpUntil(
        tester,
        () => api.listRequests.length == 1 && !harness.state.isLoadingFirst,
      );
      expect(find.text('60'), findsOneWidget);
      expect(harness.state.tracks, hasLength(30));

      await tester.drag(
        find.byKey(const ValueKey('library-scroll')),
        const Offset(0, -3000),
      );
      await tester.pump();
      await _pumpUntil(tester, () => api.listRequests.length == 2);
      expect(api.listRequests.last.offset, 30);
      expect(api.listRequests.last.limit, 30);
      await _pumpUntil(tester, () => harness.state.tracks.length == 60);
      expect(harness.state.hasMore, isFalse);
      expect(harness.state.total, 60);
      expect(harness.state.isLoadingMore, isFalse);
      await tester.pump(const Duration(milliseconds: 100));
      expect(api.listRequests, hasLength(2));

      await tester.drag(
        find.byKey(const ValueKey('library-scroll')),
        const Offset(0, -3000),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(api.listRequests, hasLength(2));
    },
  );
}
