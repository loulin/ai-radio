import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_config.dart';
import '../../core/api/radio_api_exception.dart';
import '../../core/audio/audio_controller.dart';
import '../../core/format/format.dart';
import '../../core/models/models.dart';
import '../../core/room/room.dart';
import '../../design_system/design_system.dart';
import 'private_soundstage_sheet.dart';

const String _defaultDjTranscript = '给还没熄灯的窗，一首歌的时间。';
const Duration _successNoticeDuration = Duration(milliseconds: 2500);
const Duration _errorNoticeDuration = Duration(milliseconds: 4500);

/// Screen 01 · On Air — the live station page body.
///
/// This page is hosted inside the shell's [Scaffold] (which owns the bottom
/// text navigation). It deliberately adds no [Scaffold] / bottom navigation
/// of its own, paints the night surface over [AtmosphereBackdrop.onAir], and
/// scrolls whenever the viewport is short or text is scaled.
///
/// The main play/pause control only drives this device's local listening via
/// [audioControllerProvider]; it never pauses or resumes the station. The
/// station's authoritative `playback_state` is rendered separately.
class OnAirPage extends ConsumerStatefulWidget {
  const OnAirPage({super.key, this.onOpenLive});

  /// Opens the full-screen Live (mic) experience owned by the shell.
  final VoidCallback? onOpenLive;

  @override
  ConsumerState<OnAirPage> createState() => _OnAirPageState();
}

class _OnAirPageState extends ConsumerState<OnAirPage> {
  String? _noticeText;
  bool _noticeIsError = false;
  Timer? _noticeTimer;
  bool _pinInFlight = false;
  bool _skipInFlight = false;
  bool _roomSwitchInFlight = false;

  @override
  void dispose() {
    _noticeTimer?.cancel();
    super.dispose();
  }

  void _showNotice(String text, {required bool isError}) {
    if (!mounted) return;
    // Consecutive identical notices are shown once (and keep their timer).
    if (_noticeText == text) return;
    _noticeTimer?.cancel();
    setState(() {
      _noticeText = text;
      _noticeIsError = isError;
    });
    _noticeTimer = Timer(
      isError ? _errorNoticeDuration : _successNoticeDuration,
      () {
        _noticeTimer = null;
        if (!mounted) return;
        setState(() {
          _noticeText = null;
          _noticeIsError = false;
        });
      },
    );
  }

  void _clearNotice() {
    _noticeTimer?.cancel();
    _noticeTimer = null;
    if (!mounted || _noticeText == null) return;
    setState(() {
      _noticeText = null;
      _noticeIsError = false;
    });
  }

  Future<void> _handlePin() async {
    if (_pinInFlight) return;
    final TrackDto? track = ref.read(roomControllerProvider).currentTrack;
    if (track == null) return;
    final bool target = !track.isPinned;
    setState(() => _pinInFlight = true);
    try {
      final TrackDto updated = await ref
          .read(roomControllerProvider.notifier)
          .pin(track.id, target);
      if (!mounted) return;
      _showNotice(updated.isPinned ? '已收藏，不会被自动清理。' : '已取消收藏。', isError: false);
    } on RadioApiException catch (error) {
      if (!mounted) return;
      _showNotice(error.userMessage, isError: true);
    } catch (_) {
      if (!mounted) return;
      _showNotice(kRadioUnknownErrorMessage, isError: true);
    } finally {
      if (mounted) setState(() => _pinInFlight = false);
    }
  }

  Future<void> _handleSkip() async {
    if (_skipInFlight) return;
    setState(() => _skipInFlight = true);
    try {
      await ref.read(roomControllerProvider.notifier).skip();
      if (!mounted) return;
      if (_noticeIsError) _clearNotice();
    } on RadioApiException catch (error) {
      if (!mounted) return;
      _showNotice(error.userMessage, isError: true);
    } catch (_) {
      if (!mounted) return;
      _showNotice(kRadioUnknownErrorMessage, isError: true);
    } finally {
      if (mounted) setState(() => _skipInFlight = false);
    }
  }

  Future<void> _handleSwitchRoom({required bool toPrivate}) async {
    if (_roomSwitchInFlight) return;
    setState(() => _roomSwitchInFlight = true);
    try {
      if (toPrivate) {
        final res = await ref
            .read(roomControllerProvider.notifier)
            .enterPrivateRoom();
        if (!mounted) return;
        _showNotice(
          res.created ? '已为你开启专属私人房间。' : '已回到你的私人房间。',
          isError: false,
        );
      } else {
        ref.read(roomControllerProvider.notifier).enterPublicRoom();
        if (!mounted) return;
        _showNotice('已切回公共电台。', isError: false);
      }
    } on RadioApiException catch (error) {
      if (!mounted) return;
      _showNotice(error.userMessage, isError: true);
    } catch (_) {
      if (!mounted) return;
      _showNotice(kRadioUnknownErrorMessage, isError: true);
    } finally {
      if (mounted) setState(() => _roomSwitchInFlight = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final RoomState room = ref.watch(roomControllerProvider);
    final AudioState audio = ref.watch(audioControllerProvider);
    final String activeSlug = ref.watch(activeRoomSlugProvider);
    final String defaultSlug = ref.watch(appConfigProvider).roomSlug;
    final bool isPrivateRoom =
        activeSlug != defaultSlug || (room.snapshot?.isPrivate ?? false);
    const RadioPalette palette = RadioPalette.night;
    final bool reduceMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    final RoomSnapshotDto? snapshot = room.snapshot;
    final TrackDto? track = snapshot?.currentTrack;
    final TrackDto? nextTrack = snapshot?.nextTrack;
    final bool loading = room.isLoading;
    final _StageCopy stage = _stageCopyFor(room, track);
    final String transcript = room.djTranscript.trim().isEmpty
        ? _defaultDjTranscript
        : room.djTranscript.trim();
    final String? formingLine = _formingLine(snapshot);

    String? connectionNote;
    bool connectionIsError = false;
    if (room.error != null && room.error!.isNotEmpty) {
      connectionNote = '电波暂时离线 · ${room.error}';
      connectionIsError = true;
    } else if (room.connection == ConnectionPhase.reconnecting) {
      connectionNote = '正在接回电波…';
    } else if (room.connection == ConnectionPhase.connecting &&
        room.hasSnapshot) {
      connectionNote = '连接中…';
    }

    final bool audioStarting = audio.phase == AudioPhase.starting;
    final bool audioReconnecting = audio.phase == AudioPhase.reconnecting;
    final bool audioTransient = audioStarting || audioReconnecting;
    final bool audioListening = audio.phase == AudioPhase.listening;
    final String audioCaption = switch (audio.phase) {
      AudioPhase.notStarted => '开始收听',
      AudioPhase.starting => '正在开始收听…',
      AudioPhase.listening => '暂停收听',
      AudioPhase.paused => '继续收听',
      AudioPhase.reconnecting => '正在接回电波…',
      AudioPhase.error => '开始收听',
    };
    final String audioSemanticLabel = switch (audio.phase) {
      AudioPhase.listening => '暂停本机收听',
      AudioPhase.paused => '继续收听',
      AudioPhase.starting => '正在开始收听',
      AudioPhase.reconnecting => '正在接回电波',
      AudioPhase.notStarted || AudioPhase.error => '开始收听',
    };
    // A snapshot is required before the station is interactive; starting and
    // reconnecting are transient states where the control is locked.
    final VoidCallback? onMainPressed = snapshot != null && !audioTransient
        ? () => unawaited(ref.read(audioControllerProvider.notifier).toggle())
        : null;

    final bool pinEnabled = track != null && !_pinInFlight;
    final bool skipEnabled = snapshot != null && !_skipInFlight;

    return RadioSurfaceScope(
      surface: RadioSurface.night,
      child: AtmosphereBackdrop.onAir(
        imageAsset: 'assets/images/atmosphere_on_air.jpg',
        child: SafeArea(
          bottom: false,
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints viewport) {
              return SingleChildScrollView(
                key: const PageStorageKey<String>('on-air-scroll'),
                physics: const ClampingScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: viewport.hasBoundedHeight
                        ? viewport.maxHeight
                        : 0,
                  ),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: RadioSpacing.maxContentWidth,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          RadioSpacing.pageHorizontal,
                          28,
                          RadioSpacing.pageHorizontal,
                          RadioSpacing.lg,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            _TopBar(
                              listenerCount: snapshot?.listenerCount,
                              animateDot:
                                  room.connection == ConnectionPhase.connected,
                              isPrivateRoom: isPrivateRoom,
                            ),
                            const SizedBox(height: 14),
                            _RoomModeBar(
                              isPrivateRoom: isPrivateRoom,
                              switching: _roomSwitchInFlight,
                              onSelectPublic: () =>
                                  unawaited(_handleSwitchRoom(toPrivate: false)),
                              onSelectPrivate: () =>
                                  unawaited(_handleSwitchRoom(toPrivate: true)),
                              onOpenSoundstage: () =>
                                  unawaited(showPrivateSoundstageSheet(context)),
                            ),
                            if (connectionNote != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  connectionNote,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: RadioTypography.caption.copyWith(
                                    color: connectionIsError
                                        ? palette.danger
                                        : palette.muted,
                                  ),
                                ),
                              ),
                            const SizedBox(height: 28),
                            RadioEyebrow(stage.eyebrow),
                            const SizedBox(height: 8),
                            Semantics(
                              header: true,
                              child: Text(
                                stage.headline,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: RadioTypography.displayXl.copyWith(
                                  color: palette.text,
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              stage.meta,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: RadioTypography.bodySmall.copyWith(
                                color: palette.muted,
                              ),
                            ),
                            const SizedBox(height: 20),
                            _SignalBlock(
                              track: track,
                              snapshot: snapshot,
                              loading: loading,
                              reduceMotion: reduceMotion,
                            ),
                            const SizedBox(height: 16),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: <Widget>[
                                Expanded(
                                  child: Center(
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: LineIconButton(
                                        icon: RadioGlyph.heart,
                                        label: '收藏',
                                        semanticLabel: '收藏曲目',
                                        showLabel: true,
                                        isToggle: true,
                                        active: track?.isPinned ?? false,
                                        onPressed: pinEnabled
                                            ? () => unawaited(_handlePin())
                                            : null,
                                      ),
                                    ),
                                  ),
                                ),
                                Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    PlayPauseButton(
                                      isPlaying: audioListening,
                                      isLoading: audioTransient,
                                      onPressed: onMainPressed,
                                      semanticLabel: audioSemanticLabel,
                                    ),
                                    const SizedBox(height: 6),
                                    ExcludeSemantics(
                                      child: Text(
                                        audioCaption,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: RadioTypography.caption.copyWith(
                                          color: palette.muted,
                                          fontSize: 11,
                                          height: 1.3,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                Expanded(
                                  child: Center(
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: LineIconButton(
                                        icon: RadioGlyph.next,
                                        label: '下一首',
                                        showLabel: true,
                                        onPressed: skipEnabled
                                            ? () => unawaited(_handleSkip())
                                            : null,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            SizedBox(
                              height: 32,
                              child: Center(
                                child: _noticeText == null
                                    ? null
                                    : _NoticeLine(
                                        text: _noticeText!,
                                        isError: _noticeIsError,
                                      ),
                              ),
                            ),
                            Container(
                              height: RadioStroke.hairline,
                              color: palette.line,
                            ),
                            Padding(
                              padding: const EdgeInsets.only(top: 20),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  const _DjAvatar(),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Wrap(
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          spacing: 8,
                                          runSpacing: 2,
                                          children: <Widget>[
                                            Text(
                                              'AI 主播 · 暖暖',
                                              maxLines: 1,
                                              style: RadioTypography.titleM
                                                  .copyWith(
                                                    color: palette.text,
                                                    fontSize: 22,
                                                  ),
                                            ),
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: <Widget>[
                                                SignalDot(
                                                  size: 6,
                                                  animate:
                                                      room.connection ==
                                                      ConnectionPhase.connected,
                                                ),
                                                const SizedBox(width: 6),
                                                Text(
                                                  _djStateLabel(room.djState),
                                                  maxLines: 1,
                                                  style: RadioTypography.caption
                                                      .copyWith(
                                                        color: palette.muted,
                                                      ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          transcript,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: RadioTypography.titleS
                                              .copyWith(
                                                color: palette.text,
                                                fontSize: 16,
                                                height: 1.5,
                                                fontWeight: FontWeight.w400,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  _LivePillButton(onPressed: widget.onOpenLive),
                                ],
                              ),
                            ),
                            const SizedBox(height: 24),
                            const RadioEyebrow('UP NEXT'),
                            const SizedBox(height: 8),
                            if (loading)
                              Text(
                                '电波接通后显示',
                                style: RadioTypography.bodySmall.copyWith(
                                  color: palette.muted,
                                ),
                              )
                            else if (nextTrack != null)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      nextTrack.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: RadioTypography.titleS.copyWith(
                                        color: palette.text,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    formatDuration(nextTrack.durationSec),
                                    style: RadioTypography.mono.copyWith(
                                      color: palette.muted,
                                    ),
                                  ),
                                ],
                              )
                            else
                              Text(
                                '下一首还没定',
                                style: RadioTypography.bodySmall.copyWith(
                                  color: palette.muted,
                                ),
                              ),
                            if (formingLine != null) ...<Widget>[
                              const SizedBox(height: 4),
                              Text(
                                formingLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: RadioTypography.caption.copyWith(
                                  color: palette.muted,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _StageCopy {
  const _StageCopy({
    required this.eyebrow,
    required this.headline,
    required this.meta,
  });

  final String eyebrow;
  final String headline;
  final String meta;
}

_StageCopy _stageCopyFor(RoomState room, TrackDto? track) {
  if (room.isLoading) {
    return const _StageCopy(
      eyebrow: '此刻在播',
      headline: '电波正在调频',
      meta: '正在接入电波',
    );
  }
  final PlaybackState playback = room.playbackState;
  if (track != null) {
    final String eyebrow = switch (playback) {
      PlaybackState.paused => '电台小憩中',
      PlaybackState.djHolding => '暖暖正在守麦',
      _ => '此刻在播',
    };
    return _StageCopy(
      eyebrow: eyebrow,
      headline: track.title,
      meta: _trackMeta(track),
    );
  }
  if (playback == PlaybackState.djHolding) {
    return const _StageCopy(
      eyebrow: '此刻在播',
      headline: '暖暖正在守麦',
      meta: '电波正在调频',
    );
  }
  if (playback == PlaybackState.paused) {
    return const _StageCopy(eyebrow: '此刻在播', headline: '电台小憩中', meta: '电波稍后继续');
  }
  return const _StageCopy(eyebrow: '此刻在播', headline: '此刻无歌', meta: '电波正在调频');
}

String _trackMeta(TrackDto track) {
  final List<String> parts = <String>[
    formatTrackNo(track.trackNo),
    if (track.caption.trim().isNotEmpty) track.caption.trim(),
    if ((track.vocalStyle ?? '').trim().isNotEmpty) track.vocalStyle!.trim(),
    formatDuration(track.durationSec),
  ];
  return parts.join(' · ');
}

String _djStateLabel(DjState state) => switch (state) {
  DjState.idle => '在线候场',
  DjState.listening => '正在听你说',
  DjState.thinking => '正在想下一句',
  DjState.speaking => '正在播报',
};

String? _formingLine(RoomSnapshotDto? snapshot) {
  final List<SongRequestDto>? queue = snapshot?.generationQueue;
  if (queue == null) return null;
  int count = 0;
  int? etaSeconds;
  for (final SongRequestDto request in queue) {
    if (!request.isActive) continue;
    count++;
    etaSeconds ??= request.etaSeconds;
  }
  if (count == 0) return null;
  if (etaSeconds == null) return '正在成形 $count 首';
  return '正在成形 $count 首 · ${formatEtaLabel(etaSeconds)}';
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.listenerCount,
    required this.animateDot,
    required this.isPrivateRoom,
  });

  final int? listenerCount;
  final bool animateDot;
  final bool isPrivateRoom;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Text(
            isPrivateRoom ? 'MIDNIGHT FM · PRIVATE' : 'MIDNIGHT FM',
            maxLines: 1,
            style: RadioTypography.label.copyWith(color: palette.muted),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 2,
            children: <Widget>[
              SignalDot(size: 7, animate: animateDot),
              RadioEyebrow('ON AIR', color: palette.text, letterSpacing: 1.9),
              Text(
                isPrivateRoom
                    ? '1v1 独享'
                    : (listenerCount == null
                          ? '正在接入'
                          : formatListenerCount(listenerCount!)),
                maxLines: 1,
                style: RadioTypography.caption.copyWith(
                  color: palette.muted,
                  fontSize: 11,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _RoomModeBar extends StatelessWidget {
  const _RoomModeBar({
    required this.isPrivateRoom,
    required this.switching,
    required this.onSelectPublic,
    required this.onSelectPrivate,
    required this.onOpenSoundstage,
  });

  final bool isPrivateRoom;
  final bool switching;
  final VoidCallback onSelectPublic;
  final VoidCallback onSelectPrivate;
  final VoidCallback onOpenSoundstage;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(RadioRadii.circle),
            border: Border.all(color: palette.line, width: RadioStroke.hairline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _RoomTabPill(
                label: '公共电台',
                active: !isPrivateRoom,
                onTap: switching ? null : onSelectPublic,
              ),
              _RoomTabPill(
                label: '私人房间',
                active: isPrivateRoom,
                onTap: switching ? null : onSelectPrivate,
              ),
            ],
          ),
        ),
        if (isPrivateRoom)
          InkWell(
            onTap: onOpenSoundstage,
            borderRadius: BorderRadius.circular(RadioRadii.circle),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(RadioRadii.circle),
                color: palette.signalInk.withValues(alpha: 0.14),
                border: Border.all(
                  color: palette.signalInk,
                  width: RadioStroke.hairline,
                ),
              ),
              child: Text(
                '私人声场',
                style: RadioTypography.caption.copyWith(color: palette.text),
              ),
            ),
          ),
      ],
    );
  }
}

class _RoomTabPill extends StatelessWidget {
  const _RoomTabPill({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(RadioRadii.circle),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(RadioRadii.circle),
          color: active
              ? palette.text.withValues(alpha: 0.12)
              : Colors.transparent,
        ),
        child: Text(
          label,
          style: RadioTypography.caption.copyWith(
            color: active ? palette.text : palette.muted,
          ),
        ),
      ),
    );
  }
}

class _SignalBlock extends StatelessWidget {
  const _SignalBlock({
    required this.track,
    required this.snapshot,
    required this.loading,
    required this.reduceMotion,
  });

  final TrackDto? track;
  final RoomSnapshotDto? snapshot;
  final bool loading;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final TextStyle timeStyle = RadioTypography.mono.copyWith(
      color: palette.muted,
    );
    final TrackDto? current = track;
    final RoomSnapshotDto? currentSnapshot = snapshot;
    if (current != null && currentSnapshot != null) {
      final int durationSec = current.durationSec;
      final int elapsedSec = durationSec <= 0
          ? 0
          : currentSnapshot.elapsedSeconds.clamp(0, durationSec);
      final double progress = durationSec <= 0 ? 0 : elapsedSec / durationSec;
      final String elapsedLabel = formatDuration(elapsedSec);
      final String totalLabel = formatDuration(durationSec);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            height: 54,
            width: double.infinity,
            child: SignalWave(progress: progress, animate: !reduceMotion),
          ),
          const SizedBox(height: 4),
          Semantics(
            label: '已播放 $elapsedLabel，总长 $totalLabel',
            excludeSemantics: true,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(elapsedLabel, style: timeStyle),
                Text(totalLabel, style: timeStyle),
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          height: 54,
          width: double.infinity,
          child: loading
              ? const SignalWave(
                  progress: 0,
                  animate: false,
                  showProgressDot: false,
                )
              : Center(
                  child: Container(
                    width: 96,
                    height: RadioStroke.hairline,
                    color: palette.line,
                  ),
                ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text('--:--', style: timeStyle),
            Text('--:--', style: timeStyle),
          ],
        ),
      ],
    );
  }
}

class _DjAvatar extends StatelessWidget {
  const _DjAvatar();

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    return ExcludeSemantics(
      child: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: palette.line, width: RadioStroke.hairline),
        ),
        child: Text(
          '暖',
          style: RadioTypography.titleM.copyWith(
            color: palette.text,
            fontSize: 18,
          ),
        ),
      ),
    );
  }
}

class _LivePillButton extends StatelessWidget {
  const _LivePillButton({this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final bool enabled = onPressed != null;
    final Color foreground = enabled
        ? palette.text
        : palette.muted.withValues(alpha: 0.6);
    return Semantics(
      button: true,
      enabled: enabled,
      label: '连麦',
      child: Tooltip(
        message: '连麦',
        excludeFromSemantics: true,
        child: ExcludeSemantics(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onPressed,
              borderRadius: BorderRadius.circular(RadioRadii.circle),
              child: Container(
                height: RadioSpacing.minTap,
                constraints: const BoxConstraints(
                  minWidth: RadioSpacing.minTap,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(RadioRadii.circle),
                  border: Border.all(
                    color: palette.line,
                    width: RadioStroke.hairline,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    RadioLineIcon(RadioGlyph.mic, size: 16, color: foreground),
                    const SizedBox(width: 6),
                    Text(
                      '连麦',
                      maxLines: 1,
                      style: RadioTypography.caption.copyWith(
                        color: foreground,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NoticeLine extends StatelessWidget {
  const _NoticeLine({required this.text, required this.isError});

  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final Color color = isError ? palette.danger : palette.signalInk;
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Container(width: 12, height: RadioStroke.hairline, color: color),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: RadioTypography.caption.copyWith(color: color, fontSize: 12),
          ),
        ),
      ],
    );
  }
}
