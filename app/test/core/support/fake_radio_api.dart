import 'dart:async';

import 'package:ai_radio/src/core/api/radio_api.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:dio/dio.dart';

/// Subclass of the real RadioApi whose network methods are scripted by tests.
class FakeRadioApi extends RadioApi {
  FakeRadioApi({required this.snapshot, List<String>? log})
    : log = log ?? <String>[],
      super(
        controlBaseUri: Uri.parse('http://127.0.0.1:3300'),
        sessionId: 'test-session-id',
        roomSlug: 'main',
        dio: Dio(),
      );

  RoomSnapshotDto snapshot;
  final List<String> log;

  int getStateCalls = 0;
  Object? getStateError;

  int submitCalls = 0;
  String? lastSubmitPrompt;
  String? lastSubmitIdempotencyKey;
  CreateSongRequestResponse? submitResponse;
  Completer<CreateSongRequestResponse>? submitCompleter;

  int skipCalls = 0;
  RoomSnapshotDto? skipResponse;

  int pinCalls = 0;
  TrackDto? pinResponse;

  int waitPolicyCalls = 0;
  SetWaitPolicyResponse? waitPolicyResponse;

  int cancelCalls = 0;

  @override
  Future<RoomSnapshotDto> getState() async {
    log.add('getState');
    getStateCalls++;
    final error = getStateError;
    if (error != null) throw error;
    return snapshot;
  }

  @override
  Future<CreateSongRequestResponse> submitSongRequest({
    required String prompt,
    String? lyrics,
    String? vocalStyle,
    String? language,
    int? targetDurationSec,
    WaitPolicy? waitPolicy,
    String? idempotencyKey,
  }) {
    log.add('submitSongRequest');
    submitCalls++;
    lastSubmitPrompt = prompt;
    lastSubmitIdempotencyKey = idempotencyKey;
    final completer = submitCompleter;
    if (completer != null) return completer.future;
    final response = submitResponse;
    if (response == null) throw StateError('submitResponse is not configured');
    return Future<CreateSongRequestResponse>.value(response);
  }

  @override
  Future<RoomSnapshotDto> skip() async {
    log.add('skip');
    skipCalls++;
    return skipResponse ?? snapshot;
  }

  @override
  Future<TrackDto> setTrackPinned(String trackId, bool isPinned) async {
    log.add('setTrackPinned');
    pinCalls++;
    final response = pinResponse;
    if (response == null) throw StateError('pinResponse is not configured');
    return response;
  }

  @override
  Future<SetWaitPolicyResponse> setWaitPolicy(
    String requestId,
    WaitPolicy waitPolicy, {
    String? fallbackTrackId,
  }) async {
    log.add('setWaitPolicy');
    waitPolicyCalls++;
    final response = waitPolicyResponse;
    if (response == null) {
      throw StateError('waitPolicyResponse is not configured');
    }
    return response;
  }

  @override
  Future<OkResponse> cancelRequest(String requestId) async {
    log.add('cancelRequest');
    cancelCalls++;
    return const OkResponse(ok: true);
  }
}
