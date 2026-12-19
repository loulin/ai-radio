import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format/format.dart';
import '../../core/models/models.dart';
import '../../design_system/design_system.dart';
import 'library_controller.dart';

export 'library_controller.dart';

/// Fixed copy shown when the current query/filter has no tracks.
const String libraryEmptyMessage = '没有找到这一段声音。';

/// Builds the row metadata for a library track:
/// `#104 · 城市民谣 · 02:00` on the first line and
/// `播过 3 次 · 随时可播` on the second. The deliberate break keeps a long
/// genre from leaving a single character orphaned at the right edge.
///
/// `track_no` is formatted with [formatTrackNo], never replaced by a list
/// position. The genre (`caption`) is omitted when blank; nothing is invented.
String libraryTrackMeta(TrackDto track) {
  final List<String> parts = <String>[
    formatTrackNo(track.trackNo),
    if (track.caption.trim().isNotEmpty) track.caption.trim(),
    formatDuration(track.durationSec),
  ];
  final String status = switch (track.audioStatus) {
    TrackAudioStatus.available => '随时可播',
    TrackAudioStatus.evicted => '已归档',
    TrackAudioStatus.pending => '生成中',
  };
  return '${parts.join(' · ')}\n播过 ${track.playCount} 次 · $status';
}

/// Screen 05 · 曲库 (night surface).
///
/// Rendered inside the shell's Scaffold; this page never adds a Scaffold or
/// bottom navigation. It owns its surface scope, atmosphere backdrop and
/// safe area.
class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: ref.read(libraryControllerProvider).query,
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RadioSurfaceScope(
      surface: RadioSurface.night,
      child: AtmosphereBackdrop.library(
        imageAsset: 'assets/images/atmosphere_library.jpg',
        child: SafeArea(
          bottom: false,
          child: _LibraryBody(searchController: _searchController),
        ),
      ),
    );
  }
}

class _LibraryBody extends ConsumerWidget {
  const _LibraryBody({required this.searchController});

  final TextEditingController searchController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final LibraryState state = ref.watch(libraryControllerProvider);
    final LibraryController controller = ref.read(
      libraryControllerProvider.notifier,
    );
    final RadioPalette palette = context.radioPalette;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: RadioSpacing.maxContentWidth,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                RadioSpacing.pageHorizontal,
                RadioSpacing.pageTop,
                RadioSpacing.pageHorizontal,
                0,
              ),
              child: SectionHeader(
                eyebrow: '电台曲库',
                title: '曲库',
                titleStyle: RadioTypography.displayL.copyWith(
                  color: palette.text,
                ),
                trailing: _TotalCount(label: state.countLabel),
              ),
            ),
            const SizedBox(height: 20),
            _SearchField(
              textController: searchController,
              onChanged: controller.search,
            ),
            _FilterRow(
              selected: state.filter,
              onSelected: controller.setFilter,
            ),
            if (state.error != null)
              _StatusStrip(
                key: const ValueKey('library-error'),
                message: state.error!,
                isError: true,
                onRetry: () => unawaited(controller.retry()),
              ),
            if (state.notice != null)
              _StatusStrip(
                key: const ValueKey('library-notice'),
                message: state.notice!,
                isError: state.noticeIsError,
              ),
            Expanded(
              child: _LibraryListView(
                state: state,
                onLoadMore: () => unawaited(controller.loadMore()),
                onPlay: (TrackDto track) {
                  unawaited(controller.playTrack(track));
                },
                onPin: (TrackDto track) {
                  unawaited(controller.togglePin(track));
                },
                onRegenerate: (TrackDto track) {
                  unawaited(controller.regenerateTrack(track));
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TotalCount extends StatelessWidget {
  const _TotalCount({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final bool loading = label == '\u2026';
    final TextStyle style = RadioTypography.withWeight(
      RadioTypography.mono,
      500,
    ).copyWith(color: palette.signal, fontSize: 13, height: 1.2);
    return Semantics(
      label: loading ? '曲目总数加载中' : '共 $label 首',
      excludeSemantics: true,
      child: Text(
        label,
        key: const ValueKey('library-total'),
        maxLines: 1,
        style: style,
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.textController, required this.onChanged});

  final TextEditingController textController;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: RadioSpacing.pageHorizontal,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            height: 46,
            child: Row(
              children: <Widget>[
                RadioLineIcon(
                  RadioGlyph.search,
                  size: 20,
                  color: palette.muted,
                ),
                const SizedBox(width: RadioSpacing.sm),
                Expanded(
                  child: TextField(
                    key: const ValueKey('library-search-field'),
                    controller: textController,
                    onChanged: onChanged,
                    maxLines: 1,
                    autocorrect: false,
                    textInputAction: TextInputAction.search,
                    cursorColor: palette.signal,
                    style: RadioTypography.body.copyWith(color: palette.text),
                    decoration: InputDecoration(
                      hintText: '搜索歌名或风格',
                      hintStyle: RadioTypography.body.copyWith(
                        color: palette.muted,
                      ),
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                      border: InputBorder.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(height: RadioStroke.hairline, color: palette.line),
        ],
      ),
    );
  }
}

class _FilterRow extends StatelessWidget {
  const _FilterRow({required this.selected, required this.onSelected});

  final LibraryFilter selected;
  final ValueChanged<LibraryFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(
            RadioSpacing.pageHorizontal - 8,
            0,
            RadioSpacing.pageHorizontal,
            0,
          ),
          child: Row(
            children: <Widget>[
              for (final LibraryFilter filter in LibraryFilter.values)
                _FilterTab(
                  filter: filter,
                  selected: filter == selected,
                  onTap: () => onSelected(filter),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: RadioSpacing.pageHorizontal,
          ),
          child: Container(height: RadioStroke.hairline, color: palette.line),
        ),
      ],
    );
  }
}

class _FilterTab extends StatelessWidget {
  const _FilterTab({
    required this.filter,
    required this.selected,
    required this.onTap,
  });

  final LibraryFilter filter;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final TextStyle base = RadioTypography.bodySmall;
    final TextStyle style = selected
        ? RadioTypography.withWeight(base, 500).copyWith(color: palette.text)
        : base.copyWith(color: palette.muted);
    return Semantics(
      button: true,
      selected: selected,
      label: filter.label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: RadioSpacing.minTap,
            minHeight: RadioSpacing.minTap,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Text(filter.label, maxLines: 1, style: style),
                const SizedBox(height: 4),
                Container(
                  width: 16,
                  height: 2,
                  color: selected ? palette.signal : Colors.transparent,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusStrip extends StatelessWidget {
  const _StatusStrip({
    super.key,
    required this.message,
    required this.isError,
    this.onRetry,
  });

  final String message;
  final bool isError;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        RadioSpacing.pageHorizontal,
        4,
        RadioSpacing.pageHorizontal,
        4,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: palette.line,
              width: RadioStroke.hairline,
            ),
          ),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    message,
                    style: RadioTypography.caption.copyWith(
                      color: isError ? palette.danger : palette.text,
                    ),
                  ),
                ),
              ),
            ),
            if (onRetry != null)
              Semantics(
                button: true,
                label: '重试',
                excludeSemantics: true,
                child: InkWell(
                  onTap: onRetry,
                  child: SizedBox(
                    width: RadioSpacing.minTap,
                    height: RadioSpacing.minTap,
                    child: Center(
                      child: Text(
                        '重试',
                        style: RadioTypography.withWeight(
                          RadioTypography.caption,
                          500,
                        ).copyWith(color: palette.signalInk),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LibraryListView extends StatelessWidget {
  const _LibraryListView({
    required this.state,
    required this.onLoadMore,
    required this.onPlay,
    required this.onPin,
    required this.onRegenerate,
  });

  final LibraryState state;
  final VoidCallback onLoadMore;
  final ValueChanged<TrackDto> onPlay;
  final ValueChanged<TrackDto> onPin;
  final ValueChanged<TrackDto> onRegenerate;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final bool hasTracks = state.tracks.isNotEmpty;
    final List<Widget> slivers = <Widget>[];

    if (hasTracks) {
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(
            horizontal: RadioSpacing.pageHorizontal,
          ),
          sliver: SliverList.builder(
            itemCount: state.tracks.length,
            itemBuilder: (BuildContext context, int index) {
              final TrackDto track = state.tracks[index];
              final bool available =
                  track.audioStatus == TrackAudioStatus.available;
              final bool evicted =
                  track.audioStatus == TrackAudioStatus.evicted;
              final bool busy = state.busyTrackIds.contains(track.id);
              return TrackRow(
                key: ValueKey<String>('library-track-${track.id}'),
                title: track.title,
                meta: libraryTrackMeta(track),
                archived: !available,
                isPinned: track.isPinned,
                onPin: available && !busy ? () => onPin(track) : null,
                onPlay: available && !busy ? () => onPlay(track) : null,
                onRegenerate: evicted && !busy
                    ? () => onRegenerate(track)
                    : null,
              );
            },
          ),
        ),
      );
      if (state.isLoadingMore) {
        slivers.add(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: RadioSpacing.md),
              child: Center(
                child: Text(
                  '正在加载下一页\u2026',
                  style: RadioTypography.caption.copyWith(color: palette.muted),
                ),
              ),
            ),
          ),
        );
      }
      slivers.add(
        const SliverToBoxAdapter(child: SizedBox(height: RadioSpacing.lg)),
      );
    } else if (state.isEmptyResult) {
      slivers.add(
        SliverFillRemaining(
          hasScrollBody: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                RadioSpacing.pageHorizontal,
                72,
                RadioSpacing.pageHorizontal,
                RadioSpacing.lg,
              ),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  libraryEmptyMessage,
                  key: const ValueKey('library-empty'),
                  textAlign: TextAlign.center,
                  style: RadioTypography.body.copyWith(color: palette.muted),
                ),
              ),
            ),
          ),
        ),
      );
    } else if (state.error != null) {
      slivers.add(
        const SliverFillRemaining(
          hasScrollBody: false,
          child: SizedBox.shrink(),
        ),
      );
    } else {
      // First page is still loading: keep the header count at `…` and leave
      // the list area quiet instead of flashing an empty or zero state.
      slivers.add(
        const SliverFillRemaining(
          hasScrollBody: false,
          child: SizedBox.shrink(),
        ),
      );
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (ScrollNotification notification) {
        if (notification.metrics.axis == Axis.vertical &&
            notification.metrics.extentAfter <= 300) {
          onLoadMore();
        }
        return false;
      },
      child: CustomScrollView(
        key: const ValueKey('library-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: slivers,
      ),
    );
  }
}
