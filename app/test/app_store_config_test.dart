import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guards the repository-side App Store submission facts. App Store Connect
/// and a real signed build still have to be verified by a release owner.
void main() {
  group('App Store submission configuration', () {
    test('iOS export-compliance key declares only exempt encryption', () {
      final String info = File('ios/Runner/Info.plist').readAsStringSync();
      expect(
        info,
        matches(RegExp(r'<key>ITSAppUsesNonExemptEncryption</key>\s*<false/>')),
      );
    });

    test('iOS supports iPhone only and ships no iPad orientation block', () {
      final String project = File(
        'ios/Runner.xcodeproj/project.pbxproj',
      ).readAsStringSync();
      final Iterable<RegExpMatch> families = RegExp(
        r'TARGETED_DEVICE_FAMILY = ([^;]+);',
      ).allMatches(project);
      expect(families, isNotEmpty);
      for (final RegExpMatch match in families) {
        expect(match.group(1), '1');
      }
      final String info = File('ios/Runner/Info.plist').readAsStringSync();
      expect(info, isNot(contains('UISupportedInterfaceOrientations~ipad')));
    });

    test('privacy manifest declares user content, guest ID and technical data', () {
      final String privacy = File(
        'ios/Runner/PrivacyInfo.xcprivacy',
      ).readAsStringSync();
      expect(privacy, contains('<key>NSPrivacyTracking</key>'));
      expect(privacy, matches(RegExp(r'<key>NSPrivacyTracking</key>\s*<false/>')));
      expect(privacy, contains('NSPrivacyCollectedDataTypeOtherUserContent'));
      expect(privacy, contains('NSPrivacyCollectedDataTypeUserID'));
      expect(privacy, contains('NSPrivacyCollectedDataTypeOtherDataTypes'));
      expect(privacy, contains('NSPrivacyAccessedAPICategoryUserDefaults'));
      expect(privacy, contains('CA92.1'));
    });

    test('launch dependencies do not link retired microphone or PCM plugins', () {
      final String pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, isNot(matches(RegExp(r'^\s+record:', multiLine: true))));
      expect(pubspec, isNot(contains('flutter_pcm_sound:')));
      expect(pubspec, isNot(contains('web_socket_channel:')));
    });

    test('Request screen shows the public-broadcast warning', () {
      final String requestView = File(
        'lib/src/features/launch/launch_request_view.dart',
      ).readAsStringSync();
      expect(
        requestView,
        contains(
          "Your request may shape the public broadcast. Please don't include personal details.",
        ),
      );
    });
  });
}
