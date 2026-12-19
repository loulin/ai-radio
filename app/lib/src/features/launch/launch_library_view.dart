import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/launch/guest_session.dart';
import '../../core/launch/launch_api.dart';
import '../../core/launch/launch_flags.dart';
import '../../core/launch/local_library.dart';
import '../../core/launch/timeline_math.dart';
import '../../core/session/uuid_v4.dart';
import '../../design_system/design_system.dart';
import 'launch_keys.dart';

enum _LibraryTab { songbook, liked, recent }

enum _RowAction { report }

class _RowRequestState {
  const _RowRequestState({
    this.busy = false,
    this.message,
    this.error,
    this.idempotencyKey,
  });

  final bool busy;
  final String? message;
  final String? error;
  final String? idempotencyKey;
}

/// Screen 03 · Library — searchable station songbook plus the device-local
/// Liked and Recently played shelves. Every row can request its track by id.
class LaunchLibraryView extends ConsumerStatefulWidget {
  const LaunchLibraryView({super.key, this.onReport});

  /// Called for the Report action in a track row's overflow menu.
  final void Function(LibraryTrack track)? onReport;

  @override
  ConsumerState<LaunchLibraryView> createState() => _LaunchLibraryViewState();
}

class _LaunchLibraryViewState extends ConsumerState<LaunchLibraryView> {
  static const int _pageSize = 30;

  final TextEditingController _search = TextEditingController();
  final ScrollController _scroll = ScrollController();
  Timer? _debounce;

  _LibraryTab _tab = _LibraryTab.songbook;
  List<LibraryTrack> _items = <LibraryTrack>[];
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _loadMoreFailed = false;
  String? _error;
  int _generation = 0;
  bool _didInitialLoad = false;
  final Map<String, _RowRequestState> _requests = <String, _RowRequestState>{};

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_didInitialLoad) {
        _didInitialLoad = true;
        _load(refresh: true);
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onSearchChanged(String _) {
    if (mounted) setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 320), () {
      if (mounted) _load(refresh: true);
    });
  }

  void _clearSearch() {
    _debounce?.cancel();
    _search.clear();
    if (mounted) setState(() {});
    _load(refresh: true);
  }

  void _onScroll() {
    if (_tab != _LibraryTab.songbook) return;
    if (!_scroll.hasClients || _loading || _loadingMore || _loadMoreFailed) {
      return;
    }
    final double remaining =
        _scroll.position.maxScrollExtent - _scroll.position.pixels;
    if (remaining < 260 && _items.length < _total) {
      _loadMore();
    }
  }

  Future<void> _load({required bool refresh}) async {
    final int generation = ++_generation;
    final String query = _search.text.trim();
    if (refresh && mounted) {
      setState(() {
        _loading = _items.isEmpty;
        _error = null;
        _loadMoreFailed = false;
        _loadingMore = false;
      });
    }
    try {
      final LaunchApi api = await ref.read(launchApiProvider.future);
      final LibraryPage page = await api.fetchLibrary(
        query: query,
        limit: _pageSize,
        offset: 0,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = page.items;
        _total = page.total;
        _loading = false;
        _loadingMore = false;
        _loadMoreFailed = false;
        _error = null;
      });
    } on LaunchApiException catch (error) {
      if (!mounted || generation != _generation) return;
      if (error.isFeatureDisabled ||
          error.statusCode == 403 ||
          error.statusCode == 503 ||
          error.isMaintenance) {
        unawaited(
          ref.read(launchFlagsControllerProvider.notifier).refreshNow(),
        );
      }
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = _errorCopy(error);
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = "The library couldn't be loaded. Please try again.";
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _items.length >= _total || _loading) return;
    final int generation = _generation;
    final String query = _search.text.trim();
    setState(() {
      _loadingMore = true;
      _loadMoreFailed = false;
    });
    try {
      final LaunchApi api = await ref.read(launchApiProvider.future);
      final LibraryPage page = await api.fetchLibrary(
        query: query,
        limit: _pageSize,
        offset: _items.length,
      );
      if (!mounted || generation != _generation) return;
      final Set<String> existing = _items.map((LibraryTrack t) => t.id).toSet();
      setState(() {
        _items = <LibraryTrack>[
          ..._items,
          ...page.items.where((LibraryTrack t) => !existing.contains(t.id)),
        ];
        _total = page.total;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loadingMore = false;
        _loadMoreFailed = true;
      });
    }
  }

  String _errorCopy(LaunchApiException error) {
    if (error.isNetwork) {
      return "Couldn't reach the station. Check your connection and try again.";
    }
    if (error.isFeatureDisabled || error.statusCode == 403) {
      return 'The songbook is closed for now. Please check back soon.';
    }
    if (error.isMaintenance || error.statusCode == 503) {
      return 'The station is taking a short break. Please try again soon.';
    }
    return "The library couldn't be loaded. Please try again.";
  }

  String _countLabel() {
    if (_loading && _items.isEmpty) return 'Loading the songbook…';
    final String query = _search.text.trim();
    final String noun = _total == 1 ? 'song' : 'songs';
    if (query.isEmpty) return '$_total $noun in rotation';
    return '$_total $noun found';
  }

  Future<void> _toggleFavourite(LibraryTrack track) async {
    await ref
        .read(localLibraryControllerProvider.notifier)
        .toggleFavourite(SavedTrack.fromLibrary(track));
  }

  Future<void> _requestTrack(LibraryTrack track) async {
    final _RowRequestState current =
        _requests[track.id] ?? const _RowRequestState();
    if (current.busy) return;
    final String key = current.idempotencyKey ?? generateUuidV4();
    setState(() {
      _requests[track.id] = _RowRequestState(busy: true, idempotencyKey: key);
    });
    try {
      final GuestSession guest = await ref.read(guestSessionProvider.future);
      final LaunchApi api = await ref.read(launchApiProvider.future);
      String token = await guest.ensureToken();
      SongRequestResult result;
      try {
        result = await api.submitTrackRequest(
          trackId: track.id,
          idempotencyKey: key,
          bearerToken: token,
        );
      } on LaunchApiException catch (error) {
        if (error.isUnauthorized) {
          token = await guest.refreshAfterUnauthorized();
          result = await api.submitTrackRequest(
            trackId: track.id,
            idempotencyKey: key,
            bearerToken: token,
          );
        } else {
          rethrow;
        }
      }
      if (!mounted) return;
      if (!result.isSuccessOutcome) {
        setState(() {
          _requests[track.id] = const _RowRequestState(
            error: "That track couldn't be added right now. Please try again.",
          );
        });
        return;
      }
      setState(() {
        _requests[track.id] = _RowRequestState(message: _successCopy(result));
      });
    } on LaunchApiException catch (error) {
      if (!mounted) return;
      if (error.isFeatureDisabled ||
          error.isMaintenance ||
          error.statusCode == 403 ||
          error.statusCode == 503) {
        unawaited(
          ref.read(launchFlagsControllerProvider.notifier).refreshNow(),
        );
      }
      final bool retryable =
          error.isNetwork || error.statusCode >= 500 || error.isUnauthorized;
      setState(() {
        _requests[track.id] = _RowRequestState(
          error: _requestErrorCopy(error),
          idempotencyKey: retryable ? key : null,
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _requests[track.id] = _RowRequestState(
          error:
              "Couldn't reach the station. Check your connection and try again.",
          idempotencyKey: key,
        );
      });
    }
  }

  String _requestErrorCopy(LaunchApiException error) {
    if (error.code == 'TRACK_NOT_FOUND' || error.statusCode == 404) {
      return "This track isn't available right now.";
    }
    if (error.isNetwork) {
      return "Couldn't reach the station. Check your connection and try again.";
    }
    if (error.isRateLimited ||
        error.code == 'IP_RATE_LIMITED' ||
        error.code == 'TOKEN_TEXT_QUOTA_EXHAUSTED' ||
        error.code == 'SESSION_RATE_LIMITED') {
      return 'This connection has reached its limit for today. Please try again tomorrow.';
    }
    if (error.isFeatureDisabled || error.statusCode == 403) {
      return "Requests aren't available right now. Please try again later.";
    }
    if (error.isMaintenance || error.statusCode == 503) {
      return 'The station is taking a short break. Please try again soon.';
    }
    return 'The station had trouble with that request. Please try again.';
  }

  String _successCopy(SongRequestResult result) {
    final int? position = result.effectiveQueuePosition;
    final int? eta = result.effectiveEtaSeconds;
    final List<String> parts = <String>[
      'Requested',
      if (position != null)
        position == 1 ? 'Next in line' : '#$position in line',
      if (eta != null) 'about ${_humanEta(eta)}',
    ];
    return parts.length == 1
        ? 'Requested — added to the show.'
        : '${parts.join(' · ')}.';
  }

  String _humanEta(int seconds) {
    if (seconds < 60) {
      return '$seconds second${seconds == 1 ? '' : 's'}';
    }
    if (seconds < 3600) {
      final int minutes = (seconds / 60).round().clamp(1, 59);
      return '$minutes min';
    }
    final int hours = seconds ~/ 3600;
    final int minutes = ((seconds % 3600) / 60).round();
    return minutes == 0 ? '$hours hr' : '$hours hr $minutes min';
  }

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final LaunchFlags flags = ref.watch(launchFlagsProvider);
    final LocalLibraryState local = ref.watch(localLibraryControllerProvider);
    final bool canReport = flags.reportAvailable && widget.onReport != null;
    final bool canRequest = flags.textSongRequestAvailable;

    return Column(
      key: LaunchKeys.libraryView,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'The songbook.',
                style: RadioTypography.displayL.copyWith(
                  color: palette.text,
                  fontSize: 34,
                  height: 1.14,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Every song here is made with AI.',
                style: RadioTypography.bodySmall.copyWith(
                  color: palette.text.withValues(alpha: 0.74),
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 14),
              _LibraryTabs(
                tab: _tab,
                palette: palette,
                likedCount: local.favourites.length,
                recentCount: local.recent.length,
                onChanged: (_LibraryTab tab) => setState(() => _tab = tab),
              ),
              if (_tab == _LibraryTab.songbook) ...<Widget>[
                const SizedBox(height: 14),
                _buildSearchField(palette),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        _countLabel(),
                        key: LaunchKeys.libraryCount,
                        style: RadioTypography.mono.copyWith(
                          fontSize: 11.5,
                          color: palette.muted,
                        ),
                      ),
                    ),
                    if (_loading && _items.isNotEmpty)
                      SizedBox.square(
                        dimension: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.4,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            palette.signal,
                          ),
                        ),
                      ),
                  ],
                ),
              ] else ...<Widget>[
                const SizedBox(height: 10),
                Text(
                  _tab == _LibraryTab.liked
                      ? '${local.favourites.length} liked · saved on this device only'
                      : '${local.recent.length} recent · saved on this device only',
                  key: LaunchKeys.libraryLocalNote,
                  style: RadioTypography.mono.copyWith(
                    fontSize: 11.5,
                    color: palette.muted,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: _tab == _LibraryTab.songbook
              ? RefreshIndicator(
                  onRefresh: () => _load(refresh: true),
                  color: palette.signal,
                  backgroundColor: palette.raised,
                  displacement: 24,
                  child: _buildList(palette, canReport, canRequest, local),
                )
              : _buildLocalList(palette, canReport, canRequest, local),
        ),
      ],
    );
  }

  Widget _buildSearchField(RadioPalette palette) {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: palette.raised.withValues(alpha: 0.58),
        border: Border.all(color: palette.line),
      ),
      child: Row(
        children: <Widget>[
          const SizedBox(width: 12),
          RadioLineIcon(RadioGlyph.search, size: 18, color: palette.muted),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              key: LaunchKeys.librarySearchInput,
              controller: _search,
              onChanged: _onSearchChanged,
              onSubmitted: (String _) {
                _debounce?.cancel();
                _load(refresh: true);
              },
              textInputAction: TextInputAction.search,
              style: RadioTypography.body.copyWith(
                color: palette.text,
                fontSize: 14.5,
              ),
              cursorColor: palette.signal,
              decoration: InputDecoration(
                hintText: 'Search titles, moods, or tags',
                hintStyle: RadioTypography.body.copyWith(
                  color: palette.muted.withValues(alpha: 0.75),
                  fontSize: 14.5,
                ),
              ),
            ),
          ),
          if (_search.text.isNotEmpty)
            Semantics(
              button: true,
              label: 'Clear search',
              child: InkWell(
                key: LaunchKeys.librarySearchClear,
                onTap: _clearSearch,
                customBorder: const CircleBorder(),
                child: SizedBox.square(
                  dimension: 44,
                  child: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: palette.muted,
                  ),
                ),
              ),
            )
          else
            const SizedBox(width: 12),
        ],
      ),
    );
  }

  Widget _buildList(
    RadioPalette palette,
    bool canReport,
    bool canRequest,
    LocalLibraryState local,
  ) {
    if (_loading && _items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: <Widget>[
          SizedBox(
            height: 240,
            child: Center(
              child: Column(
                key: LaunchKeys.libraryLoading,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.6,
                      valueColor: AlwaysStoppedAnimation<Color>(palette.signal),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Loading the songbook…',
                    style: RadioTypography.bodySmall.copyWith(
                      color: palette.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    if (_error != null && _items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(24, 36, 24, 24),
        children: <Widget>[
          Column(
            key: LaunchKeys.libraryError,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                "We couldn't open the library.",
                style: RadioTypography.titleM.copyWith(
                  color: palette.text,
                  fontSize: 26,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _error!,
                style: RadioTypography.bodySmall.copyWith(
                  color: palette.text.withValues(alpha: 0.78),
                ),
              ),
              const SizedBox(height: 20),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: PrimaryPillButton(
                  key: LaunchKeys.libraryRetryButton,
                  label: 'Try again',
                  height: 48,
                  onPressed: () => _load(refresh: true),
                ),
              ),
            ],
          ),
        ],
      );
    }

    if (_items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(24, 44, 24, 24),
        children: <Widget>[
          Column(
            key: LaunchKeys.libraryEmpty,
            children: <Widget>[
              SignalWave(
                progress: 0.08,
                width: 180,
                height: 48,
                color: palette.text.withValues(alpha: 0.4),
                progressColor: palette.signal,
                showProgressDot: false,
              ),
              const SizedBox(height: 18),
              Text(
                'Nothing on this shelf yet.',
                style: RadioTypography.titleM.copyWith(color: palette.text),
              ),
              const SizedBox(height: 8),
              Text(
                _search.text.trim().isEmpty
                    ? 'Nothing in the songbook yet. Check back soon.'
                    : 'No songs match “${_search.text.trim()}”. Try a mood, a title, or clear the search.',
                textAlign: TextAlign.center,
                style: RadioTypography.bodySmall.copyWith(
                  color: palette.muted,
                  height: 1.6,
                ),
              ),
              if (_search.text.trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 14),
                TextButton(
                  onPressed: _clearSearch,
                  style: TextButton.styleFrom(
                    foregroundColor: palette.signalInk,
                  ),
                  child: Text(
                    'Clear search',
                    style: RadioTypography.caption.copyWith(
                      color: palette.signalInk,
                      decoration: TextDecoration.underline,
                      decorationColor: palette.signalInk,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      );
    }

    final bool showFooter =
        _items.length < _total || _loadingMore || _loadMoreFailed;
    return ListView.builder(
      key: LaunchKeys.libraryList,
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 36),
      itemCount: _items.length + (showFooter ? 1 : 0),
      itemBuilder: (BuildContext context, int index) {
        if (index >= _items.length) {
          return _buildFooter(palette);
        }
        final LibraryTrack track = _items[index];
        return _buildRow(
          track,
          palette,
          canReport,
          canRequest,
          local.isFavourite(track.id),
        );
      },
    );
  }

  Widget _buildLocalList(
    RadioPalette palette,
    bool canReport,
    bool canRequest,
    LocalLibraryState local,
  ) {
    final List<SavedTrack> saved = _tab == _LibraryTab.liked
        ? local.favourites
        : local.recent;
    if (saved.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(24, 44, 24, 24),
        children: <Widget>[
          Column(
            key: LaunchKeys.libraryLocalEmpty,
            children: <Widget>[
              Text(
                _tab == _LibraryTab.liked
                    ? 'No liked songs yet.'
                    : 'Nothing played yet.',
                style: RadioTypography.titleM.copyWith(color: palette.text),
              ),
              const SizedBox(height: 8),
              Text(
                _tab == _LibraryTab.liked
                    ? 'Tap the heart on a track to save it on this device.'
                    : 'Tracks show up here after they start playing. Saved on this device only.',
                textAlign: TextAlign.center,
                style: RadioTypography.bodySmall.copyWith(
                  color: palette.muted,
                  height: 1.6,
                ),
              ),
            ],
          ),
        ],
      );
    }
    return ListView.builder(
      key: LaunchKeys.libraryList,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 36),
      itemCount: saved.length,
      itemBuilder: (BuildContext context, int index) {
        final LibraryTrack track = saved[index].toLibraryTrack();
        return _buildRow(
          track,
          palette,
          canReport,
          canRequest,
          local.isFavourite(track.id),
        );
      },
    );
  }

  Widget _buildRow(
    LibraryTrack track,
    RadioPalette palette,
    bool canReport,
    bool canRequest,
    bool isFavourite,
  ) {
    final _RowRequestState request =
        _requests[track.id] ?? const _RowRequestState();
    return _LibraryRow(
      track: track,
      palette: palette,
      canReport: canReport,
      onReport: canReport ? () => widget.onReport!(track) : null,
      canRequest: canRequest,
      requestBusy: request.busy,
      requestMessage: request.message,
      requestError: request.error,
      onRequest: canRequest ? () => _requestTrack(track) : null,
      isFavourite: isFavourite,
      onToggleFavourite: () => _toggleFavourite(track),
    );
  }

  Widget _buildFooter(RadioPalette palette) {
    if (_loadingMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(
              strokeWidth: 1.4,
              valueColor: AlwaysStoppedAnimation<Color>(palette.muted),
            ),
          ),
        ),
      );
    }
    if (_loadMoreFailed) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: TextButton(
            key: LaunchKeys.libraryLoadMore,
            onPressed: _loadMore,
            style: TextButton.styleFrom(foregroundColor: palette.signalInk),
            child: Text(
              "Couldn't load more · Try again",
              style: RadioTypography.caption.copyWith(color: palette.signalInk),
            ),
          ),
        ),
      );
    }
    if (_items.length < _total) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: TextButton(
            key: LaunchKeys.libraryLoadMore,
            onPressed: _loadMore,
            style: TextButton.styleFrom(foregroundColor: palette.signalInk),
            child: Text(
              'Load more tracks',
              style: RadioTypography.caption.copyWith(color: palette.signalInk),
            ),
          ),
        ),
      );
    }
    return const SizedBox(height: 8);
  }
}

class _LibraryTabs extends StatelessWidget {
  const _LibraryTabs({
    required this.tab,
    required this.palette,
    required this.likedCount,
    required this.recentCount,
    required this.onChanged,
  });

  final _LibraryTab tab;
  final RadioPalette palette;
  final int likedCount;
  final int recentCount;
  final ValueChanged<_LibraryTab> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        _LibraryTabButton(
          key: LaunchKeys.libraryTabSongbook,
          label: 'Songbook',
          selected: tab == _LibraryTab.songbook,
          palette: palette,
          onTap: () => onChanged(_LibraryTab.songbook),
        ),
        _LibraryTabButton(
          key: LaunchKeys.libraryTabLiked,
          label: 'Liked $likedCount',
          selected: tab == _LibraryTab.liked,
          palette: palette,
          onTap: () => onChanged(_LibraryTab.liked),
        ),
        _LibraryTabButton(
          key: LaunchKeys.libraryTabRecent,
          label: 'Recent $recentCount',
          selected: tab == _LibraryTab.recent,
          palette: palette,
          onTap: () => onChanged(_LibraryTab.recent),
        ),
      ],
    );
  }
}

class _LibraryTabButton extends StatelessWidget {
  const _LibraryTabButton({
    super.key,
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final RadioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.only(right: 18, top: 8),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: selected ? palette.signal : Colors.transparent,
                    width: 1.5,
                  ),
                ),
              ),
              alignment: Alignment.centerLeft,
              child: Text(
                label,
                style: RadioTypography.caption.copyWith(
                  color: selected ? palette.text : palette.muted,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LibraryRow extends StatelessWidget {
  const _LibraryRow({
    required this.track,
    required this.palette,
    required this.canReport,
    required this.onReport,
    required this.canRequest,
    required this.requestBusy,
    required this.requestMessage,
    required this.requestError,
    required this.onRequest,
    required this.isFavourite,
    required this.onToggleFavourite,
  });

  final LibraryTrack track;
  final RadioPalette palette;
  final bool canReport;
  final VoidCallback? onReport;
  final bool canRequest;
  final bool requestBusy;
  final String? requestMessage;
  final String? requestError;
  final VoidCallback? onRequest;
  final bool isFavourite;
  final VoidCallback onToggleFavourite;

  @override
  Widget build(BuildContext context) {
    final String? voice = _humanizeVoice(track.vocalStyle);
    final String meta = <String>[
      formatTimelineTime(track.durationSec),
      ?voice,
    ].join('  ·  ');
    return Container(
      key: LaunchKeys.libraryTrack(track.id),
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: palette.line.withValues(alpha: 0.7)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 4, right: 12),
            child: Text(
              '#${track.trackNo}',
              style: RadioTypography.mono.copyWith(
                fontSize: 11,
                color: palette.muted,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  track.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: RadioTypography.titleS.copyWith(
                    color: palette.text,
                    fontSize: 20,
                  ),
                ),
                if (track.caption.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 5),
                  Text(
                    track.caption,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: RadioTypography.bodySmall.copyWith(
                      color: palette.text.withValues(alpha: 0.73),
                      height: 1.5,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  meta,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: RadioTypography.caption.copyWith(
                    color: palette.muted,
                    fontSize: 11.5,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    Semantics(
                      button: true,
                      enabled: canRequest && onRequest != null && !requestBusy,
                      label: 'Request ${track.title}',
                      child: ExcludeSemantics(
                        child: TextButton(
                          key: LaunchKeys.libraryRequest(track.id),
                          onPressed:
                              canRequest && onRequest != null && !requestBusy
                              ? onRequest
                              : null,
                          style: TextButton.styleFrom(
                            foregroundColor: palette.signalInk,
                            disabledForegroundColor: palette.muted,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            minimumSize: const Size(44, 44),
                            tapTargetSize: MaterialTapTargetSize.padded,
                          ),
                          child: Text(
                            requestBusy ? 'Requesting…' : 'Request',
                            style: RadioTypography.caption.copyWith(
                              color: requestBusy
                                  ? palette.muted
                                  : palette.signalInk,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    Semantics(
                      button: true,
                      toggled: isFavourite,
                      label: isFavourite
                          ? 'Remove ${track.title} from Liked'
                          : 'Save ${track.title} to Liked',
                      child: ExcludeSemantics(
                        child: InkWell(
                          key: LaunchKeys.libraryFavourite(track.id),
                          onTap: onToggleFavourite,
                          customBorder: const CircleBorder(),
                          child: SizedBox.square(
                            dimension: 44,
                            child: Center(
                              child: RadioLineIcon(
                                RadioGlyph.heart,
                                size: 19,
                                color: isFavourite
                                    ? palette.signal
                                    : palette.muted,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (canReport && onReport != null)
                      PopupMenuButton<_RowAction>(
                        key: LaunchKeys.libraryRowMore(track.id),
                        tooltip: 'More options for ${track.title}',
                        padding: EdgeInsets.zero,
                        color: palette.raised,
                        onSelected: (_RowAction action) {
                          if (action == _RowAction.report) onReport?.call();
                        },
                        itemBuilder: (BuildContext context) =>
                            <PopupMenuEntry<_RowAction>>[
                              PopupMenuItem<_RowAction>(
                                key: LaunchKeys.libraryReport(track.id),
                                value: _RowAction.report,
                                child: Text(
                                  'Report',
                                  style: RadioTypography.body.copyWith(
                                    color: palette.text,
                                  ),
                                ),
                              ),
                            ],
                        child: SizedBox.square(
                          dimension: 44,
                          child: Center(
                            child: RadioLineIcon(
                              RadioGlyph.more,
                              size: 19,
                              color: palette.muted,
                            ),
                          ),
                        ),
                      )
                    else
                      const SizedBox.square(dimension: 44),
                  ],
                ),
                if (requestMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      requestMessage!,
                      key: LaunchKeys.libraryRequestMessage(track.id),
                      style: RadioTypography.caption.copyWith(
                        color: palette.text.withValues(alpha: 0.82),
                        fontSize: 12,
                        height: 1.5,
                      ),
                    ),
                  ),
                if (requestError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      requestError!,
                      key: LaunchKeys.libraryRequestError(track.id),
                      style: RadioTypography.caption.copyWith(
                        color: palette.danger,
                        fontSize: 12,
                        height: 1.5,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Turns a structured vocal_style into a short human descriptor. Raw codes,
/// non-Latin values and anything generation-related are simply omitted.
String? _humanizeVoice(String? raw) {
  final String value = (raw ?? '').trim();
  if (value.isEmpty) return null;
  String normalized = value
      .replaceAll(RegExp(r'[_\-]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .toLowerCase();
  if (normalized.length < 3) return null;
  if (!RegExp(r'^[a-z0-9 ,.]+$').hasMatch(normalized)) return null;
  if (normalized.contains('ace') || normalized.contains('music')) return null;
  normalized = normalized[0].toUpperCase() + normalized.substring(1);
  if (!RegExp(r'voice|vocal|choir|instrumental|spoken').hasMatch(normalized)) {
    normalized = '$normalized voice';
  }
  return normalized;
}
