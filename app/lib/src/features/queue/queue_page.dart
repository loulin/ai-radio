import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/radio_api_exception.dart';
import '../../core/format/format.dart';
import '../../core/models/models.dart';
import '../../core/room/room.dart';
import '../../core/session/session_providers.dart';
import '../../design_system/design_system.dart';

/// Fixed copy for the two empty queue states.
const String queueEmptyPlayMessage = '下一首还没定，点一首歌吧。';
const String queueEmptyFormingMessage = '现在没有正在成形的歌。';

/// Screen 04 · 歌单 (warm-paper surface).
///
/// The app shell owns the Scaffold and the four-tab text navigation. This
/// page renders only its own content: [RadioSurfaceScope] paper,
/// [AtmosphereBackdrop.queue] and a [SafeArea]. It reads the authoritative
/// queues from `roomControllerProvider` and never reorders them.
class QueuePage extends StatelessWidget {
  const QueuePage({super.key});

  @override
  Widget build(BuildContext context) {
    return const RadioSurfaceScope(
      surface: RadioSurface.paper,
      child: AtmosphereBackdrop.queue(
        imageAsset: 'assets/images/atmosphere_paper.jpg',
        imageAlignment: Alignment.centerLeft,
        child: SafeArea(child: _QueueBody()),
      ),
    );
  }
}

class _QueueBody extends ConsumerStatefulWidget {
  const _QueueBody();

  @override
  ConsumerState<_QueueBody> createState() => _QueueBodyState();
}

class _QueueBodyState extends ConsumerState<_QueueBody> {
  static const Duration _noticeDuration = Duration(milliseconds: 2500);
  static const Duration _errorDuration = Duration(milliseconds: 4500);

  /// Request ids with an in-flight wait-policy or cancel call. Mutations for
  /// one request are locked together so a tap can never be sent twice.
  final Set<String> _busyRequestIds = <String>{};
  final Map<String, String> _noticeByRequest = <String, String>{};
  final Map<String, String> _errorByRequest = <String, String>{};
  final Map<String, Timer> _messageTimers = <String, Timer>{};

  @override
  void dispose() {
    for (final Timer timer in _messageTimers.values) {
      timer.cancel();
    }
    _messageTimers.clear();
    super.dispose();
  }

  void _cancelMessageTimer(String requestId) {
    _messageTimers.remove(requestId)?.cancel();
  }

  void _showNotice(String requestId, String message) {
    _cancelMessageTimer(requestId);
    setState(() {
      _errorByRequest.remove(requestId);
      _noticeByRequest[requestId] = message;
    });
    _messageTimers[requestId] = Timer(_noticeDuration, () {
      _messageTimers.remove(requestId);
      if (!mounted || _noticeByRequest[requestId] != message) return;
      setState(() {
        _noticeByRequest.remove(requestId);
      });
    });
  }

  void _showError(String requestId, String message) {
    _cancelMessageTimer(requestId);
    setState(() {
      _noticeByRequest.remove(requestId);
      _errorByRequest[requestId] = message;
    });
    _messageTimers[requestId] = Timer(_errorDuration, () {
      _messageTimers.remove(requestId);
      if (!mounted || _errorByRequest[requestId] != message) return;
      setState(() {
        _errorByRequest.remove(requestId);
      });
    });
  }

  String _messageFor(Object error) {
    if (error is RadioApiException) return error.userMessage;
    return kRadioUnknownErrorMessage;
  }

  Future<void> _changeWaitPolicy(
    SongRequestDto request,
    WaitPolicy policy,
  ) async {
    if (_busyRequestIds.contains(request.id)) return;
    if (request.waitPolicy == policy) return;

    _cancelMessageTimer(request.id);
    setState(() {
      _busyRequestIds.add(request.id);
      _errorByRequest.remove(request.id);
      _noticeByRequest.remove(request.id);
    });

    try {
      final SetWaitPolicyResponse response = await ref
          .read(roomControllerProvider.notifier)
          .setWaitPolicy(request.id, policy);
      if (!mounted) return;
      final String? notice = switch (policy) {
        WaitPolicy.wait => '新歌成形前，暖暖会陪着你。',
        WaitPolicy.oldFirst =>
          response.fallbackTrack == null
              ? null
              : '《${response.fallbackTrack!.title}》先陪你等。',
      };
      if (notice != null) _showNotice(request.id, notice);
    } catch (error) {
      if (!mounted) return;
      _showError(request.id, _messageFor(error));
    } finally {
      if (mounted) {
        setState(() {
          _busyRequestIds.remove(request.id);
        });
      }
    }
  }

  Future<void> _cancelRequest(SongRequestDto request) async {
    if (_busyRequestIds.contains(request.id)) return;

    _cancelMessageTimer(request.id);
    setState(() {
      _busyRequestIds.add(request.id);
      _errorByRequest.remove(request.id);
      _noticeByRequest.remove(request.id);
    });

    try {
      await ref.read(roomControllerProvider.notifier).cancel(request.id);
      if (!mounted) return;
      _errorByRequest.remove(request.id);
      _noticeByRequest.remove(request.id);
    } catch (error) {
      if (!mounted) return;
      _showError(request.id, _messageFor(error));
    } finally {
      if (mounted) {
        setState(() {
          _busyRequestIds.remove(request.id);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final RoomState room = ref.watch(roomControllerProvider);
    final RoomSnapshotDto? snapshot = room.snapshot;
    final String? sessionId = ref.watch(clientSessionIdProvider).value;
    final List<PlayQueueItemDto> playQueue =
        snapshot?.playQueue ?? const <PlayQueueItemDto>[];
    final List<SongRequestDto> formingQueue = snapshot == null
        ? const <SongRequestDto>[]
        : snapshot.generationQueue
              .where((SongRequestDto request) => request.status.isActive)
              .toList(growable: false);
    final RadioPalette palette = context.radioPalette;
    final String subtitle = snapshot == null
        ? (room.error ?? '正在接回电波…')
        : '将响起 ${playQueue.length} 首 · 正在成形 ${formingQueue.length} 首';

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        RadioSpacing.pageHorizontal,
        RadioSpacing.pageTop,
        RadioSpacing.pageHorizontal,
        RadioSpacing.xl,
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: RadioSpacing.maxContentWidth,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _QueueHeader(subtitle: subtitle),
              if (snapshot != null) ...<Widget>[
                const SizedBox(height: RadioSpacing.xl),
                const SectionHeader(title: '将响起'),
                if (playQueue.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      queueEmptyPlayMessage,
                      style: RadioTypography.bodySmall.copyWith(
                        color: palette.muted,
                      ),
                    ),
                  )
                else
                  Column(
                    children: <Widget>[
                      for (int index = 0; index < playQueue.length; index++)
                        _buildPlayQueueRow(playQueue[index], index: index),
                    ],
                  ),
                const SizedBox(height: RadioSpacing.xl),
                const SectionHeader(title: '正在成形'),
                if (formingQueue.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      queueEmptyFormingMessage,
                      style: RadioTypography.bodySmall.copyWith(
                        color: palette.muted,
                      ),
                    ),
                  )
                else
                  Column(
                    children: <Widget>[
                      for (
                        int index = 0;
                        index < formingQueue.length;
                        index++
                      ) ...<Widget>[
                        _buildFormingRequest(
                          formingQueue[index],
                          sessionId: sessionId,
                        ),
                        if (index < formingQueue.length - 1)
                          Container(
                            height: RadioStroke.hairline,
                            color: palette.line,
                          ),
                      ],
                    ],
                  ),
                const SizedBox(height: RadioSpacing.xl),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPlayQueueRow(PlayQueueItemDto item, {required int index}) {
    final String number = (index + 1).toString().padLeft(2, '0');
    final String meta = _playQueueMeta(item);
    return TrackRow(
      key: ValueKey<String>('queue-track-${item.id}'),
      leadingText: number,
      title: item.track.title,
      meta: meta,
      titleMaxLines: 2,
      metaMaxLines: 2,
    );
  }

  Widget _buildFormingRequest(
    SongRequestDto request, {
    required String? sessionId,
  }) {
    final bool canManage =
        sessionId != null &&
        request.status == SongRequestStatus.queued &&
        request.isOwnedBy(sessionId);
    return _FormingRequest(
      key: ValueKey<String>('queue-request-${request.id}'),
      request: request,
      canManage: canManage,
      isBusy: _busyRequestIds.contains(request.id),
      notice: _noticeByRequest[request.id],
      error: _errorByRequest[request.id],
      onWaitPolicy: canManage
          ? (WaitPolicy policy) => unawaited(_changeWaitPolicy(request, policy))
          : null,
      onCancel: canManage ? () => unawaited(_cancelRequest(request)) : null,
    );
  }
}

String _playQueueMeta(PlayQueueItemDto item) {
  final TrackDto track = item.track;
  final String caption = track.caption.trim();
  final String typeLabel = switch (item.itemType) {
    PlayQueueItemType.requested => '听众点歌',
    PlayQueueItemType.cachedFallback => '先听旧曲',
    PlayQueueItemType.replay => '经典回放',
    PlayQueueItemType.autofill => '电台精选',
  };
  final String label = caption.isEmpty ? typeLabel : '$caption / $typeLabel';
  return '${formatTrackNo(track.trackNo)} · $label · ${formatDuration(track.durationSec)}';
}

class _QueueHeader extends StatelessWidget {
  const _QueueHeader({required this.subtitle});

  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        RadioEyebrow('今晚的节目单', color: palette.muted),
        const SizedBox(height: 8),
        Semantics(
          header: true,
          child: Text(
            '歌单',
            style: RadioTypography.displayL.copyWith(color: palette.text),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          style: RadioTypography.caption.copyWith(color: palette.muted),
        ),
      ],
    );
  }
}

class _FormingRequest extends StatelessWidget {
  const _FormingRequest({
    super.key,
    required this.request,
    required this.canManage,
    required this.isBusy,
    required this.notice,
    required this.error,
    required this.onWaitPolicy,
    required this.onCancel,
  });

  final SongRequestDto request;
  final bool canManage;
  final bool isBusy;
  final String? notice;
  final String? error;
  final ValueChanged<WaitPolicy>? onWaitPolicy;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final bool isGenerating = request.status == SongRequestStatus.generating;
    final String queueMeta = _formingMeta(request);
    final String statusLabel = isGenerating ? '生成中' : '排队中';
    final String? message = error ?? notice;
    final bool isError = error != null;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            request.prompt,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: RadioTypography.titleS.copyWith(color: palette.text),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: Text(
                  queueMeta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RadioTypography.mono.copyWith(color: palette.muted),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                statusLabel,
                style: RadioTypography.caption.copyWith(
                  color: isGenerating ? palette.signalInk : palette.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _SignalProgressLine(
            key: ValueKey<String>('queue-progress-${request.id}'),
            fraction: isGenerating ? 0.64 : 0.24,
          ),
          if (canManage) ...<Widget>[
            const SizedBox(height: 2),
            _FormingActions(
              request: request,
              isBusy: isBusy,
              onWaitPolicy: onWaitPolicy,
              onCancel: onCancel,
            ),
          ],
          if (message != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  message,
                  style: RadioTypography.caption.copyWith(
                    color: isError ? palette.danger : palette.signalInk,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

String _formingMeta(SongRequestDto request) {
  final List<String> parts = <String>[
    if (request.queuePosition != null) '第 ${request.queuePosition} 位',
    if (request.etaSeconds != null) '约 ${formatEta(request.etaSeconds)}',
  ];
  return parts.join(' · ');
}

class _SignalProgressLine extends StatelessWidget {
  const _SignalProgressLine({super.key, required this.fraction});

  final double fraction;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double width = constraints.maxWidth;
          return SizedBox(
            height: RadioStroke.hairline,
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: ColoredBox(
                    color: palette.signal.withValues(alpha: 0.2),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: width * fraction.clamp(0.0, 1.0),
                  child: ColoredBox(color: palette.signal),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _FormingActions extends StatelessWidget {
  const _FormingActions({
    required this.request,
    required this.isBusy,
    required this.onWaitPolicy,
    required this.onCancel,
  });

  final SongRequestDto request;
  final bool isBusy;
  final ValueChanged<WaitPolicy>? onWaitPolicy;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final bool enabled = !isBusy;
    final ValueChanged<WaitPolicy>? changePolicy = onWaitPolicy;
    return Row(
      children: <Widget>[
        Expanded(
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              _QueueTextAction(
                key: ValueKey<String>('queue-policy-wait-${request.id}'),
                label: '等新歌',
                selected: request.waitPolicy == WaitPolicy.wait,
                onPressed: enabled && changePolicy != null
                    ? () => changePolicy(WaitPolicy.wait)
                    : null,
              ),
              _QueueTextAction(
                key: ValueKey<String>('queue-policy-old-first-${request.id}'),
                label: '先听旧曲',
                selected: request.waitPolicy == WaitPolicy.oldFirst,
                onPressed: enabled && changePolicy != null
                    ? () => changePolicy(WaitPolicy.oldFirst)
                    : null,
              ),
            ],
          ),
        ),
        _QueueTextAction(
          key: ValueKey<String>('queue-cancel-${request.id}'),
          label: '取消',
          color: palette.danger,
          onPressed: enabled ? onCancel : null,
        ),
      ],
    );
  }
}

class _QueueTextAction extends StatelessWidget {
  const _QueueTextAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.selected,
    this.color,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool? selected;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final bool enabled = onPressed != null;
    final bool isSelected = selected ?? false;
    final Color foreground = enabled
        ? (color ?? (isSelected ? palette.text : palette.muted))
        : palette.muted.withValues(alpha: 0.45);
    final TextStyle style = isSelected
        ? RadioTypography.withWeight(
            RadioTypography.bodySmall,
            500,
          ).copyWith(color: foreground)
        : RadioTypography.bodySmall.copyWith(color: foreground);

    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onPressed,
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          focusColor: palette.signal.withValues(alpha: 0.14),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: RadioSpacing.minTap,
              minHeight: RadioSpacing.minTap,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(label, maxLines: 1, softWrap: false, style: style),
                  const SizedBox(height: 4),
                  Container(
                    width: 16,
                    height: 2,
                    color: isSelected ? palette.signal : Colors.transparent,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
