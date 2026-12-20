import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_radio/src/core/audio/radio_audio_handler.dart';
import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _waitFor(bool Function() condition) async {
  for (int i = 0; i < 100; i++) {
    if (condition()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('condition not reached');
}

TimelineState _playingTrack(String id, String title) {
  return TimelineState.initial().copyWith(
    phase: TimelinePhase.playing,
    trackId: id,
    title: title,
    durationSec: 200,
    positionSec: 12,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'artwork is cached as a file URI (never android.resource) and updates MediaItem',
    () async {
      final Directory temp = await Directory.systemTemp.createTemp('r5-art-');
      addTearDown(() => temp.delete(recursive: true));
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final Uint8List bytes = Uint8List.fromList(
        List<int>.generate(256, (int i) => i),
      );
      final List<String> requestedAssets = <String>[];
      final RadioAudioHandler handler = RadioAudioHandler(
        container: container,
        temporaryDirectoryProvider: () async => temp,
        assetLoader: (String key) async {
          requestedAssets.add(key);
          return ByteData.sublistView(bytes);
        },
      );

      handler.updateFromTimeline(_playingTrack('track-art-a', 'Track A'));
      await _waitFor(() => handler.mediaItem.value?.id == 'track-art-a');
      // The synchronous first item must not carry an unsupported scheme.
      expect(
        handler.mediaItem.value?.artUri?.scheme,
        isNot('android.resource'),
      );

      await _waitFor(() => handler.mediaItem.value?.artUri != null);
      final String artName = selectMediaArtName('track-art-a');
      expect(requestedAssets, <String>['assets/images/$artName.jpg']);
      final Uri uri = handler.mediaItem.value!.artUri!;
      expect(uri.scheme, 'file');
      expect(uri.toFilePath(), '${temp.path}/midnight_fm_$artName.jpg');
      final File file = File.fromUri(uri);
      expect(file.existsSync(), isTrue);
      expect(file.readAsBytesSync(), bytes);
      expect(handler.mediaItem.value?.title, 'Track A');

      // A track change must select its own cached cover, not reuse Track A's.
      handler.updateFromTimeline(_playingTrack('track-art-b', 'Track B'));
      await _waitFor(() => handler.mediaItem.value?.id == 'track-art-b');
      expect(handler.mediaItem.value?.title, 'Track B');
      await _waitFor(
        () =>
            handler.mediaItem.value?.artUri?.scheme == 'file' &&
            handler.mediaItem.value?.artUri?.toFilePath() != uri.toFilePath(),
      );
      expect(handler.mediaItem.value!.artUri!.scheme, 'file');
    },
  );

  test(
    'concurrent artwork preparation cannot attach the older cover to a new track',
    () async {
      final Directory temp = await Directory.systemTemp.createTemp(
        'r5-art-race-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final Map<String, Completer<ByteData>> loads =
          <String, Completer<ByteData>>{};
      final RadioAudioHandler handler = RadioAudioHandler(
        container: container,
        temporaryDirectoryProvider: () async => temp,
        assetLoader: (String key) {
          return (loads[key] ??= Completer<ByteData>()).future;
        },
      );

      handler.updateFromTimeline(_playingTrack('track-art-c', 'Track C'));
      await _waitFor(() => handler.mediaItem.value?.title == 'Track C');
      // Replace the track while C's artwork load is still in flight.
      handler.updateFromTimeline(_playingTrack('track-art-d', 'Track D'));
      await _waitFor(() => handler.mediaItem.value?.title == 'Track D');
      for (final Completer<ByteData> pending in loads.values) {
        pending.complete(
          ByteData.sublistView(Uint8List.fromList(<int>[1, 2, 3])),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(handler.mediaItem.value?.title, 'Track D');
      final Uri? uri = handler.mediaItem.value?.artUri;
      if (uri != null) {
        expect(
          uri.toFilePath(),
          endsWith('midnight_fm_${selectMediaArtName('track-art-d')}.jpg'),
        );
      }
      expect(handler.mediaItem.value?.title, isNot('Track C'));
    },
  );

  test(
    'a new track sharing an in-flight art name receives its artwork on completion',
    () async {
      final Directory temp = await Directory.systemTemp.createTemp(
        'r5-art-shared-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final String firstId = 'track-art-shared-a';
      final String artName = selectMediaArtName(firstId);
      String secondId = '';
      for (int i = 0; i < 100; i++) {
        final String candidate = 'track-art-shared-b-$i';
        if (selectMediaArtName(candidate) == artName) {
          secondId = candidate;
          break;
        }
      }
      expect(secondId, isNotEmpty);
      final Completer<ByteData> load = Completer<ByteData>();
      int loadCalls = 0;
      final RadioAudioHandler handler = RadioAudioHandler(
        container: container,
        temporaryDirectoryProvider: () async => temp,
        assetLoader: (String key) {
          loadCalls++;
          return load.future;
        },
      );

      handler.updateFromTimeline(_playingTrack(firstId, 'Track A'));
      await _waitFor(() => handler.mediaItem.value?.title == 'Track A');
      await _waitFor(() => loadCalls == 1);

      handler.updateFromTimeline(_playingTrack(secondId, 'Track B'));
      await _waitFor(() => handler.mediaItem.value?.title == 'Track B');
      expect(loadCalls, 1, reason: 'same art name must share one load');
      load.complete(ByteData.sublistView(Uint8List.fromList(<int>[9, 8, 7])));

      await _waitFor(() => handler.mediaItem.value?.artUri != null);
      expect(handler.mediaItem.value?.title, 'Track B');
      expect(
        handler.mediaItem.value!.artUri!.toFilePath(),
        '${temp.path}/midnight_fm_$artName.jpg',
      );
    },
  );
}
