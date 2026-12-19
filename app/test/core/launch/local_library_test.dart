import 'dart:convert';

import 'package:ai_radio/src/core/launch/guest_session.dart';
import 'package:ai_radio/src/core/launch/launch_api.dart';
import 'package:ai_radio/src/core/launch/launch_bootstrap.dart';
import 'package:ai_radio/src/core/launch/local_library.dart';
import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_timeline_port.dart';
import 'support/launch_fixtures.dart';

SavedTrack _saved(String id, {String? title}) => SavedTrack(
  id: id,
  title: title ?? 'Track $id',
  caption: 'A quiet song.',
  durationSec: 120,
  audioPath: '/tracks/$id.m4a',
  isAiGenerated: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('favourite toggles persist across containers', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final ProviderContainer first = ProviderContainer();
    addTearDown(first.dispose);
    final LocalLibraryController controller = first.read(
      localLibraryControllerProvider.notifier,
    );
    await controller.ready();
    expect(first.read(localLibraryControllerProvider).favourites, isEmpty);

    await controller.toggleFavourite(_saved('track-a'));
    expect(
      first.read(localLibraryControllerProvider).isFavourite('track-a'),
      isTrue,
    );
    await controller.toggleFavourite(_saved('track-b'));
    expect(
      first
          .read(localLibraryControllerProvider)
          .favourites
          .map((SavedTrack t) => t.id),
      <String>['track-b', 'track-a'],
    );

    final ProviderContainer second = ProviderContainer();
    addTearDown(second.dispose);
    final LocalLibraryController reloaded = second.read(
      localLibraryControllerProvider.notifier,
    );
    await reloaded.ready();
    expect(
      second
          .read(localLibraryControllerProvider)
          .favourites
          .map((SavedTrack t) => t.id),
      <String>['track-b', 'track-a'],
    );

    await reloaded.toggleFavourite(_saved('track-a'));
    expect(
      second.read(localLibraryControllerProvider).isFavourite('track-a'),
      isFalse,
    );
  });

  test('recent is newest-first, deduped and capped at 20', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    final LocalLibraryController controller = container.read(
      localLibraryControllerProvider.notifier,
    );
    await controller.ready();
    for (int i = 0; i < 25; i++) {
      await controller.addRecent(_saved('track-$i'));
    }
    final List<SavedTrack> recent = container
        .read(localLibraryControllerProvider)
        .recent;
    expect(recent, hasLength(localLibraryRecentLimit));
    expect(recent.first.id, 'track-24');
    expect(recent.last.id, 'track-5');
    expect(recent.map((SavedTrack t) => t.id).toSet(), hasLength(20));

    await controller.addRecent(_saved('track-10'));
    final List<SavedTrack> deduped = container
        .read(localLibraryControllerProvider)
        .recent;
    expect(deduped, hasLength(20));
    expect(deduped.first.id, 'track-10');
    expect(deduped.where((SavedTrack t) => t.id == 'track-10'), hasLength(1));
  });

  test('corrupt persisted data is skipped without crashing', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      localLibraryFavouritesKey: 'not json',
      localLibraryRecentKey: jsonEncode(<dynamic>[
        <String, dynamic>{
          'id': 'valid',
          'title': 'Valid',
          'caption': '',
          'duration_sec': 90,
          'audio_path': '/tracks/v.m4a',
          'is_ai_generated': true,
        },
        <String, dynamic>{'id': '', 'title': 'Bad'},
        <String, dynamic>{
          'id': 'dup',
          'title': 'One',
          'caption': '',
          'duration_sec': 90,
          'audio_path': '/tracks/d.m4a',
          'is_ai_generated': true,
        },
        <String, dynamic>{
          'id': 'dup',
          'title': 'Two',
          'caption': '',
          'duration_sec': 90,
          'audio_path': '/tracks/d.m4a',
          'is_ai_generated': true,
        },
      ]),
    });
    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    final LocalLibraryController controller = container.read(
      localLibraryControllerProvider.notifier,
    );
    await controller.ready();
    final LocalLibraryState state = container.read(
      localLibraryControllerProvider,
    );
    expect(state.loaded, isTrue);
    expect(state.favourites, isEmpty);
    expect(state.recent.map((SavedTrack t) => t.id), <String>['valid', 'dup']);
  });

  test('a track becomes recent only after a short continuous play', () {
    fakeAsync((FakeAsync async) {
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
      container.read(localLibraryControllerProvider);
      async.flushMicrotasks();
      final TimelineController timeline = container.read(
        timelineControllerProvider.notifier,
      );
      timeline.start();
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 100));
      expect(
        container.read(timelineControllerProvider).phase,
        TimelinePhase.playing,
      );

      async.elapse(const Duration(seconds: 3));
      expect(
        container.read(localLibraryControllerProvider).recent,
        isEmpty,
        reason: 'a short play below the threshold is not recorded',
      );

      async.elapse(const Duration(seconds: 3));
      final List<SavedTrack> recent = container
          .read(localLibraryControllerProvider)
          .recent;
      expect(recent, hasLength(1));
      expect(recent.single.title, 'Neon Rain on the Overpass');
      expect(recent.single.id, '11111111-1111-4111-8111-111111111111');

      async.elapse(const Duration(seconds: 3));
      expect(
        container.read(localLibraryControllerProvider).recent,
        hasLength(1),
        reason: 'the same track is not recorded twice',
      );
    });
  });
}
