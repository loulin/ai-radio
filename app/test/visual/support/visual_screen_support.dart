import 'package:ai_radio/src/core/api/api.dart';
import 'package:ai_radio/src/core/audio/audio_controller.dart';
import 'package:ai_radio/src/core/mic/mic.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/room/room.dart';
import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

/// Logical phone viewport used by every visual baseline.
const Size visualViewport = Size(393, 852);

/// Key on the RepaintBoundary that is matched against the golden file.
const Key visualGoldenBoundaryKey = ValueKey<String>('visual-golden-boundary');

/// Typical notched-phone insets so SafeArea pages render like the device.
const EdgeInsets visualSafeAreaPadding = EdgeInsets.only(top: 44, bottom: 34);

/// A fixed room state without a socket, REST call, or display clock.
class VisualRoomController extends RoomController {
  VisualRoomController(this.initial);

  final RoomState initial;

  @override
  RoomState build() => initial;
}

/// A fixed local-listening state; no audio port or focus plugin is needed.
class VisualAudioController extends AudioController {
  VisualAudioController(this.initial);

  final AudioState initial;

  @override
  AudioState build() => initial;
}

/// A fixed on-mic state for the Live page; no capture or uplink is opened.
class VisualMicController extends MicController {
  VisualMicController(this.initial);

  final MicState initial;

  @override
  MicState build() => initial;
}

/// In-memory library API for the first-page golden fixture.
class VisualLibraryApi extends RadioApi {
  VisualLibraryApi({this.items = const <TrackDto>[], this.total = 0})
    : super(
        controlBaseUri: Uri.parse('http://127.0.0.1:3300'),
        sessionId: 'visual-session',
        roomSlug: 'main',
        dio: Dio(),
      );

  final List<TrackDto> items;
  final int total;
  int listRequests = 0;

  @override
  Future<TrackListResponse> listTracks({
    String? query,
    TrackAudioStatus? audioStatus,
    bool? pinned,
    int limit = 30,
    int offset = 0,
  }) async {
    listRequests++;
    if (offset > 0) {
      return TrackListResponse(items: const <TrackDto>[], total: total);
    }
    return TrackListResponse(items: items, total: total);
  }
}

/// Builds a TrackDto fixture without any network or private test types.
TrackDto visualTrack({
  required String id,
  required int trackNo,
  required String title,
  required String caption,
  required int durationSec,
  int playCount = 0,
  TrackAudioStatus audioStatus = TrackAudioStatus.available,
  bool isPinned = false,
}) {
  return TrackDto.fromJson(<String, dynamic>{
    'id': id,
    'track_no': trackNo,
    'station_id': 'station-1',
    'title': title,
    'caption': caption,
    'lyrics': null,
    'vocal_style': '轻柔女声',
    'language': 'zh',
    'tags': <String>['雨夜'],
    'duration_sec': durationSec,
    'bpm': 82,
    'musical_key': 'C major',
    'audio_status': audioStatus.wire,
    'storage_key': 'tracks/$id.mp3',
    'is_pinned': isPinned,
    'play_count': playCount,
    'last_played_at': '2026-12-15T10:00:00.000Z',
    'created_at': '2026-12-15T09:00:00.000Z',
  });
}

/// Pumps a stable 393×852 phone frame and waits for images, fonts and async data.
///
/// Animations are disabled through MediaQuery and the test surface uses DPR 1,
/// so golden bytes do not depend on clock time or animation phase. The whole
/// MaterialApp sits inside [visualGoldenBoundaryKey] so the shot always covers
/// exactly the requested 393×852 viewport.
Future<void> pumpVisualScreen(
  WidgetTester tester, {
  required Widget home,
  required List<Override> overrides,
}) async {
  tester.view.physicalSize = visualViewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    RepaintBoundary(
      key: visualGoldenBoundaryKey,
      child: ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildRadioTheme(RadioSurface.night),
          builder: (BuildContext context, Widget? child) {
            final MediaQueryData media = MediaQuery.of(context);
            return MediaQuery(
              data: media.copyWith(
                disableAnimations: true,
                textScaler: TextScaler.noScaling,
                padding: visualSafeAreaPadding,
                viewPadding: visualSafeAreaPadding,
              ),
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: home,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pumpAndSettle();
}
