import 'dart:convert';

import 'package:ai_radio/src/core/launch/launch_api.dart';
import 'package:ai_radio/src/core/launch/launch_bootstrap.dart';

Map<String, dynamic> deepCopyJson(Map<String, dynamic> value) {
  return jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
}

Map<String, dynamic> bootstrapJson({
  String apiOrigin = 'http://127.0.0.1:3300',
  String cdnOrigin = 'http://127.0.0.1:3300',
  String webOrigin = 'http://127.0.0.1:3320',
  String minSupportedVersion = '1.0.0',
  String latestVersion = '1.0.0',
  bool maintenance = false,
  String maintenanceMessage = '',
  String? fallbackPlaylistUrl,
  String supportEmail = 'radio-support@lodejs.org',
}) {
  return <String, dynamic>{
    'schema_version': 1,
    'api_origin': apiOrigin,
    'cdn_origin': cdnOrigin,
    'web_origin': webOrigin,
    'legal': <String, dynamic>{
      'privacy_url': '$webOrigin/privacy',
      'terms_url': '$webOrigin/terms',
      'support_email': supportEmail,
    },
    'min_supported_version': minSupportedVersion,
    'latest_version': latestVersion,
    'maintenance': <String, dynamic>{
      'enabled': maintenance,
      'message': maintenanceMessage,
    },
    'fallback_playlist_url':
        fallbackPlaylistUrl ?? '$apiOrigin/manifests/fallback.json',
    'updated_at': '2026-12-18T12:00:00.000Z',
  };
}

Map<String, dynamic> configJson({
  int flagsVersion = 3,
  int ttlSec = 300,
  bool radioPlayback = true,
  bool textSongRequest = true,
  String textSongRequestMode = 'library_match',
  int maxPerTokenPerDay = 5,
  bool liveSongGeneration = false,
  bool workerOnline = false,
  bool reportButton = true,
  bool libraryBrowse = true,
  bool forceLibraryOnly = false,
  bool stopAllAiGeneration = false,
  String modelProvider = 'ace_music_v1_flash',
  bool? maintenance,
  String maintenanceMessage = '',
  String? minSupportedVersion,
  String? latestVersion,
  String? iosStoreUrl,
  String? androidStoreUrl,
}) {
  return <String, dynamic>{
    'schema_version': 1,
    'flags_version': flagsVersion,
    'ttl_sec': ttlSec,
    'model_provider': modelProvider,
    'flags': <String, dynamic>{
      'radio_playback': <String, dynamic>{'enabled': radioPlayback},
      'text_song_request': <String, dynamic>{
        'enabled': textSongRequest,
        'mode': textSongRequestMode,
        'max_per_token_per_day': maxPerTokenPerDay,
      },
      'live_song_generation': <String, dynamic>{
        'enabled': liveSongGeneration,
        'worker_online': workerOnline,
        'max_global_per_day': 20,
        'max_queue_depth': 3,
        'max_per_token_per_day': 1,
        'eta_sec': 45,
        'fallback_mode': 'library_match',
      },
      'voice_call_in': <String, dynamic>{
        'enabled': false,
        'provider': 'moss_live_1_1',
        'max_duration_sec': 60,
        'max_global_per_day': 10,
        'max_concurrent': 1,
        'require_consent': true,
      },
      'ai_dj_live_voice': <String, dynamic>{
        'enabled': false,
        'provider': 'moss_live_1_1',
        'fallback': 'prerecorded_clips',
      },
      'private_room': <String, dynamic>{'enabled': false},
      'browser_webgpu_generation': <String, dynamic>{
        'enabled': false,
        'requires_explicit_consent': true,
      },
      'official_ace_api': <String, dynamic>{'enabled': false},
      'cloud_live_relay': <String, dynamic>{'enabled': false},
      'paid_subscription': <String, dynamic>{'enabled': false},
      'report_button': <String, dynamic>{'enabled': reportButton},
      'library_browse': <String, dynamic>{'enabled': libraryBrowse},
    },
    'kill_switch': <String, dynamic>{
      'stop_all_ai_generation': stopAllAiGeneration,
      'stop_voice_call_in': false,
      'force_library_only': forceLibraryOnly,
    },
    'server_time_ms': 1766113902000,
    if (maintenance != null)
      'maintenance': <String, dynamic>{
        'enabled': maintenance,
        'message': maintenanceMessage,
      },
    if (minSupportedVersion != null && latestVersion != null)
      'release': <String, dynamic>{
        'min_supported_version': minSupportedVersion,
        'latest_version': latestVersion,
        'ios_store_url': ?iosStoreUrl,
        'android_store_url': ?androidStoreUrl,
      },
  };
}

Map<String, dynamic> nowJson({
  int serverTimeMs = 1766113902000,
  int scheduleVersion = 42,
  String trackId = '11111111-1111-4111-8111-111111111111',
  int trackNo = 231,
  String title = 'Neon Rain on the Overpass',
  String caption = 'A slow synth ballad for the last train home.',
  double durationSec = 200.0,
  int? startedAtMs,
  int? offsetSec,
  double? endsAtMs,
  String audioPath = '/tracks/11111111-1111-4111-8111-111111111111.m4a',
  String nextTrackId = '22222222-2222-4222-8222-222222222222',
  String nextTitle = 'Paper Lanterns',
  bool isAiGenerated = true,
}) {
  final int effectiveOffsetSec = offsetSec ?? 50;
  final int start = startedAtMs ?? serverTimeMs - effectiveOffsetSec * 1000;
  return <String, dynamic>{
    'schema_version': 1,
    'server_time_ms': serverTimeMs,
    'schedule_version': scheduleVersion,
    'track': <String, dynamic>{
      'id': trackId,
      'track_no': trackNo,
      'title': title,
      'caption': caption,
      'duration_sec': durationSec,
      'is_ai_generated': isAiGenerated,
      'audio_path': audioPath,
    },
    'started_at_ms': start,
    'offset_sec': effectiveOffsetSec.toDouble(),
    'ends_at_ms': endsAtMs ?? (start + (durationSec * 1000).round()),
    'next_track': <String, dynamic>{'id': nextTrackId, 'title': nextTitle},
    'next_track_id': nextTrackId,
  };
}

Map<String, dynamic> libraryItemJson({
  String id = '11111111-1111-4111-8111-111111111111',
  int trackNo = 231,
  String title = 'Neon Rain on the Overpass',
  String caption = 'A slow synth ballad for the last train home.',
  double durationSec = 200.0,
  List<String> tags = const <String>['synth', 'rain', 'night'],
  String language = 'english',
  String vocalStyle = 'female vocal',
}) {
  return <String, dynamic>{
    'id': id,
    'track_no': trackNo,
    'title': title,
    'caption': caption,
    'duration_sec': durationSec,
    'tags': tags,
    'language': language,
    'vocal_style': vocalStyle,
    'play_count': 4,
    'is_pinned': false,
    'audio_path': '/tracks/$id.m4a',
    'is_ai_generated': true,
  };
}

Map<String, dynamic> libraryJson({
  List<Map<String, dynamic>>? items,
  int? total,
}) {
  final List<Map<String, dynamic>> list =
      items ?? <Map<String, dynamic>>[libraryItemJson()];
  return <String, dynamic>{'items': list, 'total': total ?? list.length};
}

Map<String, dynamic> requestResultJson({
  String outcome = 'library_match',
  bool degraded = false,
  String? disabledReason,
  String message = 'Scheduled right after the current track.',
  Map<String, dynamic>? track,
  int? queuePosition,
  int? etaSeconds,
  int? scheduledStartAtMs,
  Map<String, dynamic>? request,
  String requestId = '33333333-3333-4333-8333-333333333333',
  List<Map<String, dynamic>> similarTracks = const <Map<String, dynamic>>[],
}) {
  return <String, dynamic>{
    'schema_version': 1,
    'outcome': outcome,
    'request_id': requestId,
    'degraded': degraded,
    'disabled_reason': disabledReason,
    'message': message,
    'track': track,
    'queue_position': queuePosition,
    'eta_seconds': etaSeconds,
    'scheduled_start_at_ms': scheduledStartAtMs,
    'request': request,
    'similar_tracks': similarTracks,
  };
}

Map<String, dynamic> fallbackManifestJson({
  int epochMs = 0,
  int gapMs = 0,
  List<Map<String, dynamic>>? tracks,
}) {
  return <String, dynamic>{
    'schema_version': 1,
    'schedule_version': 7,
    'generated_at': '2026-12-18T12:00:00.000Z',
    'epoch_ms': epochMs,
    'gap_ms': gapMs,
    'tracks':
        tracks ??
        <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'fallback-a',
            'title': 'Dawn in the Stacks',
            'caption': 'Soft acoustic guitar for early light.',
            'duration_sec': 10.0,
            'is_ai_generated': true,
            'audio_path': '/tracks/fallback-a.m4a',
          },
          <String, dynamic>{
            'id': 'fallback-b',
            'title': 'Low Tide Radio',
            'caption': 'Warm tape hiss and slow piano.',
            'duration_sec': 20.0,
            'is_ai_generated': true,
            'audio_path': '/tracks/fallback-b.m4a',
          },
        ],
  };
}

LaunchHttpResponse jsonResponse(int status, Object body) {
  final Map<String, dynamic>? json = body is Map<String, dynamic>
      ? body
      : body is Map
      ? body.map<String, dynamic>(
          (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
        )
      : null;
  return LaunchHttpResponse(
    statusCode: status,
    json: json,
    body: jsonEncode(body),
  );
}

class FakeBootstrapFetcher implements BootstrapFetcher {
  FakeBootstrapFetcher(this.handler);

  final Future<Map<String, dynamic>> Function(Uri url) handler;
  final List<Uri> requests = <Uri>[];

  @override
  Future<Map<String, dynamic>> fetch(Uri bootstrapUrl) {
    requests.add(bootstrapUrl);
    return handler(bootstrapUrl);
  }
}

class FakeLaunchTransport implements LaunchTransport {
  FakeLaunchTransport(this.handler);

  final Future<LaunchHttpResponse> Function(LaunchHttpRequest request) handler;
  final List<LaunchHttpRequest> requests = <LaunchHttpRequest>[];

  @override
  Future<LaunchHttpResponse> send(LaunchHttpRequest request) {
    requests.add(request);
    return handler(request);
  }

  List<String> get paths =>
      requests.map((LaunchHttpRequest r) => r.uri.path).toList();
}
