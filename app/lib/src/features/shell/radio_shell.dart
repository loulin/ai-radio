import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/room/room.dart';
import '../../design_system/design_system.dart';
import '../library/library_page.dart';
import '../live/live_page.dart';
import '../on_air/on_air_page.dart';
import '../queue/queue_page.dart';
import '../request/request_page.dart';

/// Four-tab shell: 直播 / 点歌 / 歌单 / 曲库.
///
/// Pages own their own surface scope (night or paper) and never render a
/// bottom nav themselves. The shell keeps all tabs alive so playback and
/// in-progress text are not interrupted by navigation.
class RadioShell extends ConsumerWidget {
  const RadioShell({super.key});

  static const int _tabCount = 4;

  void _openLive(BuildContext context) {
    Navigator.of(context).push<void>(
      radioFadeRoute<void>(
        fullscreenDialog: true,
        builder: (BuildContext context) => const LivePage(),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final RoomState room = ref.watch(roomControllerProvider);
    final int tab = room.selectedTab >= 0 && room.selectedTab < _tabCount
        ? room.selectedTab
        : 0;
    final bool isPaperTab =
        tab == TextBottomNav.requestIndex || tab == TextBottomNav.queueIndex;
    final RadioSurface navSurface = isPaperTab
        ? RadioSurface.paper
        : RadioSurface.night;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: isPaperTab ? _paperSystemUi : _nightSystemUi,
      child: Scaffold(
        backgroundColor: navSurface.palette.base,
        body: IndexedStack(
          index: tab,
          children: <Widget>[
            OnAirPage(onOpenLive: () => _openLive(context)),
            const RequestPage(),
            const QueuePage(),
            const LibraryPage(),
          ],
        ),
        bottomNavigationBar: RadioSurfaceScope(
          surface: navSurface,
          child: TextBottomNav(
            currentIndex: tab,
            onTap: (int index) {
              ref.read(roomControllerProvider.notifier).selectTab(index);
            },
          ),
        ),
      ),
    );
  }
}

const SystemUiOverlayStyle _nightSystemUi = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarDividerColor: Colors.transparent,
);

const SystemUiOverlayStyle _paperSystemUi = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.dark,
  statusBarBrightness: Brightness.light,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.dark,
  systemNavigationBarDividerColor: Colors.transparent,
);
