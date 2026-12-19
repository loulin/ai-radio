import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/room/room.dart';
import '../design_system/design_system.dart';
import '../features/shell/radio_shell.dart';

/// Root of the Midnight FM app shell.
///
/// The shell owns navigation and app-level lifecycle work. The visual surface
/// is chosen per page through [RadioSurfaceScope], not from the system theme.
class RadioApp extends ConsumerStatefulWidget {
  const RadioApp({super.key});

  @override
  ConsumerState<RadioApp> createState() => _RadioAppState();
}

class _RadioAppState extends ConsumerState<RadioApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Re-sync authoritative state after the app returns to the foreground.
      // Audio focus and local pause are owned by AudioController.
      ref.read(roomControllerProvider.notifier).refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Midnight FM',
      debugShowCheckedModeBanner: false,
      theme: radioThemeFor(RadioSurface.night),
      themeAnimationDuration: Duration.zero,
      home: const RadioShell(),
    );
  }
}
