import 'dart:convert';

import 'package:dio/dio.dart';

/// Generic, non-technical message shown for any unmapped failure.
const String kRadioUnknownErrorMessage = '电波暂时走远了，稍后再试。';

/// Fixed Chinese copy for known control-plane business error codes.
const Map<String, String> kRadioErrorMessagesByCode = <String, String>{
  'SESSION_ACTIVE_REQUEST_LIMIT': '你已有一首正在生成。',
  'MIC_OCCUPIED': '另一个听众正在连麦',
  'SKIP_COOLDOWN': '操作太频繁，请稍后再试。',
  'STORAGE_HARD_CAP_REACHED': '曲库暂满，先听一会儿已有的歌。',
  'CACHED_TRACK_NOT_FOUND': '曲库里没有找到这一首，换一首试试。',
  'REQUEST_NOT_CANCELLABLE': '这首已经开始成形了。',
  'REQUEST_NOT_FOUND': '这首歌的请求已经不在了。',
  'NOT_REQUEST_OWNER': '只能操作自己的点歌。',
  'TRACK_NOT_FOUND': '这首歌已经不在曲库里了。',
  'MISSING_PROMPT': '写一句想听的吧。',
  'MISSING_TRACK_SELECTOR': '先选一首歌吧。',
  'ROOM_NOT_FOUND': '没有找到这个电台房间。',
  'MISSING_SESSION_ID': '会话还没有准备好，请稍后再试。',
  'UNIQUE_CONFLICT': '你已有一首正在生成。',
};

/// Maps a server business [code] to the user-facing message.
String radioErrorMessageForCode(String? code) {
  if (code == null) return kRadioUnknownErrorMessage;
  return kRadioErrorMessagesByCode[code] ?? kRadioUnknownErrorMessage;
}

/// Normalised API failure. UI must show [userMessage], never raw [detail].
class RadioApiException implements Exception {
  RadioApiException({
    this.status,
    this.code,
    this.detail,
    this.title,
    this.type,
    String? userMessage,
  }) : userMessage = userMessage ?? radioErrorMessageForCode(code);

  factory RadioApiException.fromDioException(DioException error) {
    final response = error.response;
    if (response != null) {
      return RadioApiException.fromHttpResponse(
        response.statusCode,
        response.data,
      );
    }
    return RadioApiException(detail: error.message);
  }

  factory RadioApiException.fromHttpResponse(int? status, Object? body) {
    final problem = _tryDecodeProblem(body);
    final code = problem?['code'];
    final detail = problem?['detail'];
    final title = problem?['title'];
    final type = problem?['type'];
    final bodyStatus = problem?['status'];
    return RadioApiException(
      status: status ?? (bodyStatus is num ? bodyStatus.toInt() : null),
      code: code is String && code.isNotEmpty ? code : null,
      detail: detail is String ? detail : null,
      title: title is String ? title : null,
      type: type is String ? type : null,
    );
  }

  /// HTTP status, or null for network / timeout / invalid-response failures.
  final int? status;
  final String? code;
  final String? detail;
  final String? title;
  final String? type;
  final String userMessage;

  bool get isKnownCode =>
      code != null && kRadioErrorMessagesByCode.containsKey(code);

  bool get isNetworkFailure => status == null;

  static Map<String, dynamic>? _tryDecodeProblem(Object? body) {
    Object? value = body;
    if (value is String) {
      try {
        value = jsonDecode(value);
      } on FormatException {
        return null;
      }
    }
    if (value is! Map) return null;
    final result = <String, dynamic>{};
    for (final entry in value.entries) {
      if (entry.key is String) result[entry.key as String] = entry.value;
    }
    return result;
  }

  @override
  String toString() =>
      'RadioApiException(status: $status, code: $code, message: $userMessage)';
}
