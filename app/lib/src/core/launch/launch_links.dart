import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// Builds the Web landing URL for a track: `origin + '/?track=' + uuid`.
Uri launchTrackShareUri(Uri webOrigin, String trackId) {
  final Uri origin = webOrigin.replace(path: '', query: null, fragment: null);
  return origin.replace(
    path: '/',
    queryParameters: <String, String>{'track': trackId},
  );
}

/// OS share sheet adapter so widget tests can inject a recorder.
abstract interface class TrackShareService {
  Future<void> shareTrack({
    required String title,
    required String caption,
    required Uri url,
    String? message,
    Rect? sharePositionOrigin,
  });
}

class SharePlusTrackShareService implements TrackShareService {
  const SharePlusTrackShareService();

  @override
  Future<void> shareTrack({
    required String title,
    required String caption,
    required Uri url,
    String? message,
    Rect? sharePositionOrigin,
  }) async {
    final String trimmedCaption = caption.trim();
    final String trimmedMessage = message?.trim() ?? '';
    final String shareLine = trimmedMessage.isEmpty
        ? '$title — Midnight FM'
        : trimmedMessage;
    final String text = trimmedCaption.isEmpty
        ? '$shareLine\n$url'
        : '$shareLine\n$trimmedCaption\n$url';
    await SharePlus.instance.share(
      ShareParams(
        text: text,
        subject: title,
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
  }
}

final trackShareServiceProvider = Provider<TrackShareService>(
  (Ref ref) => const SharePlusTrackShareService(),
);

/// External browser / mail client adapter (url_launcher).
abstract interface class ExternalLinkLauncher {
  Future<bool> launch(Uri uri);
}

class UrlLauncherExternalLinkLauncher implements ExternalLinkLauncher {
  const UrlLauncherExternalLinkLauncher();

  @override
  Future<bool> launch(Uri uri) {
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

final externalLinkLauncherProvider = Provider<ExternalLinkLauncher>(
  (Ref ref) => const UrlLauncherExternalLinkLauncher(),
);

Uri launchSupportEmailUri(String email) =>
    Uri(scheme: 'mailto', path: email.trim());
