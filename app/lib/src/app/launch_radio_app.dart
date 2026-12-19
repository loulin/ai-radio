import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design_system/design_system.dart';
import '../features/launch/launch_shell.dart';

/// Root of the lean launch client (mounted by `main.dart`).
///
/// The legacy [RadioApp] and its screens/tests remain intact but are no longer
/// mounted. The launch client uses the Midnight FM night theme, warm-paper
/// Request surface and the existing design-system components.
class LaunchRadioApp extends ConsumerWidget {
  const LaunchRadioApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      title: 'Midnight FM',
      debugShowCheckedModeBanner: false,
      theme: radioThemeFor(RadioSurface.night),
      themeAnimationDuration: Duration.zero,
      home: const LaunchShell(),
    );
  }
}
