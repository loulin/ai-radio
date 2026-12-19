import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'src/app/launch_radio_app.dart';
import 'src/core/audio/radio_audio_handler.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
    DeviceOrientation.portraitUp,
  ]);
  final ProviderContainer container = ProviderContainer();
  await _initAudioService(container);
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const LaunchRadioApp(),
    ),
  );
}

/// Registers the custom audio_service handler so Now Playing / lock-screen
/// controls keep working while the app is backgrounded. Widget tests mount
/// [LaunchRadioApp] directly and never reach this code.
Future<void> _initAudioService(ProviderContainer container) async {
  try {
    final RadioAudioHandler handler = await AudioService.init(
      builder: () => RadioAudioHandler(container: container),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.midnightfm.ai_radio.playback',
        androidNotificationChannelName: 'Midnight FM playback',
        androidNotificationChannelDescription: 'Live radio playback',
        androidNotificationIcon: 'drawable/ic_stat_midnight_fm',
        notificationColor: Color(0xFF1A2723),
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );
    attachRadioAudioHandler(container, handler);
  } catch (error) {
    debugPrint('Midnight FM: audio service unavailable: $error');
  }
}
