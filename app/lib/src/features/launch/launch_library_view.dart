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
import '../../i18n/app_localizations.dart';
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
    final AppLocalizations l10n = AppLocalizations.of(context);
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
        _error = _errorCopy(l10n, error);
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = l10n.t("The library couldn't be loaded. Please try again.");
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

  String _errorCopy(AppLocalizations l10n, LaunchApiException error) {
    if (error.isNetwork) {
      return l10n.t(
        "Couldn't reach the station. Check your connection and try again.",
      );
    }
    if (error.isFeatureDisabled || error.statusCode == 403) {
      return l10n.t('The songbook is closed for now. Please check back soon.');
    }
    if (error.isMaintenance || error.statusCode == 503) {
      return l10n.t(
        'The station is taking a short break. Please try again soon.',
      );
    }
    return l10n.t("The library couldn't be loaded. Please try again.");
  }

  String _countLabel(AppLocalizations l10n) {
    if (_loading && _items.isEmpty) return l10n.t('Loading the songbook…');
    final String query = _search.text.trim();
    if (query.isEmpty) {
      return _total == 1
          ? l10n.t('{count} song in rotation', <String, Object?>{
              'count': _total,
            })
          : l10n.t('{count} songs in rotation', <String, Object?>{
              'count': _total,
            });
    }
    return _total == 1
        ? l10n.t('{count} song found', <String, Object?>{'count': _total})
        : l10n.t('{count} songs found', <String, Object?>{'count': _total});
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
    final AppLocalizations l10n = AppLocalizations.of(context);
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
          _requests[track.id] = _RowRequestState(
            error: l10n.t(
              "That track couldn't be added right now. Please try again.",
            ),
          );
        });
        return;
      }
      setState(() {
        _requests[track.id] = _RowRequestState(
          message: _successCopy(l10n, result),
        );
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
          error: _requestErrorCopy(l10n, error),
          idempotencyKey: retryable ? key : null,
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _requests[track.id] = _RowRequestState(
          error: l10n.t(
            "Couldn't reach the station. Check your connection and try again.",
          ),
          idempotencyKey: key,
        );
      });
    }
  }

  String _requestErrorCopy(AppLocalizations l10n, LaunchApiException error) {
    if (error.code == 'TRACK_NOT_FOUND' || error.statusCode == 404) {
      return l10n.t("This track isn't available right now.");
    }
    if (error.isNetwork) {
      return l10n.t(
        "Couldn't reach the station. Check your connection and try again.",
      );
    }
    if (error.isRateLimited ||
        error.code == 'IP_RATE_LIMITED' ||
        error.code == 'TOKEN_TEXT_QUOTA_EXHAUSTED' ||
        error.code == 'SESSION_RATE_LIMITED') {
      return l10n.t(
        'This connection has reached its limit for today. Please try again tomorrow.',
      );
    }
    if (error.isFeatureDisabled || error.statusCode == 403) {
      return l10n.t(
        "Requests aren't available right now. Please try again later.",
      );
    }
    if (error.isMaintenance || error.statusCode == 503) {
      return l10n.t(
        'The station is taking a short break. Please try again soon.',
      );
    }
    return l10n.t(
      'The station had trouble with that request. Please try again.',
    );
  }

  String _successCopy(AppLocalizations l10n, SongRequestResult result) {
    final int? position = result.effectiveQueuePosition;
    final int? eta = result.effectiveEtaSeconds;
    final List<String> parts = <String>[
      l10n.t('Requested'),
      if (position != null)
        position == 1
            ? l10n.t('Next in line')
            : l10n.t('#{position} in line', <String, Object?>{
                'position': position,
              }),
      if (eta != null)
        l10n.t('about {eta}', <String, Object?>{'eta': _humanEta(l10n, eta)}),
    ];
    return parts.length == 1
        ? l10n.t('Requested — added to the show.')
        : '${parts.join(' · ')}.';
  }

  String _humanEta(AppLocalizations l10n, int seconds) {
    if (seconds < 60) {
      return seconds == 1
          ? l10n.t('{seconds} second', <String, Object?>{'seconds': seconds})
          : l10n.t('{seconds} seconds', <String, Object?>{'seconds': seconds});
    }
    if (seconds < 3600) {
      final int minutes = (seconds / 60).round().clamp(1, 59);
      return l10n.t('{minutes} min', <String, Object?>{'minutes': minutes});
    }
    final int hours = seconds ~/ 3600;
    final int minutes = ((seconds % 3600) / 60).round();
    return minutes == 0
        ? l10n.t('{hours} hr', <String, Object?>{'hours': hours})
        : l10n.t('{hours} hr {minutes} min', <String, Object?>{
            'hours': hours,
            'minutes': minutes,
          });
  }

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final AppLocalizations l10n = AppLocalizations.of(context);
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
                l10n.t('The songbook.'),
                style: RadioTypography.displayL.copyWith(
                  color: palette.text,
                  fontSize: 34,
                  height: 1.14,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.t('Every song here is made with AI.'),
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
                _buildSearchField(palette, l10n),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        _countLabel(l10n),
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
                      ? l10n.t(
                          '{count} liked · saved on this device only',
                          <String, Object?>{'count': local.favourites.length},
                        )
                      : l10n.t(
                          '{count} recent · saved on this device only',
                          <String, Object?>{'count': local.recent.length},
                        ),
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
                  child: _buildList(
                    palette,
                    canReport,
                    canRequest,
                    local,
                    l10n,
                  ),
                )
              : _buildLocalList(palette, canReport, canRequest, local, l10n),
        ),
      ],
    );
  }

  Widget _buildSearchField(RadioPalette palette, AppLocalizations l10n) {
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
                hintText: l10n.t('Search titles, moods, or tags'),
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
              label: l10n.t('Clear search'),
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
    AppLocalizations l10n,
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
                    l10n.t('Loading the songbook…'),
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
                l10n.t("We couldn't open the library."),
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
                  label: l10n.t('Try again'),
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
                l10n.t('Nothing on this shelf yet.'),
                style: RadioTypography.titleM.copyWith(color: palette.text),
              ),
              const SizedBox(height: 8),
              Text(
                _search.text.trim().isEmpty
                    ? l10n.t('Nothing in the songbook yet. Check back soon.')
                    : l10n.t(
                        'No songs match “{query}”. Try a mood, a title, or clear the search.',
                        <String, Object?>{'query': _search.text.trim()},
                      ),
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
                    l10n.t('Clear search'),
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
          return _buildFooter(palette, l10n);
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
    AppLocalizations l10n,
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
                    ? l10n.t('No liked songs yet.')
                    : l10n.t('Nothing played yet.'),
                style: RadioTypography.titleM.copyWith(color: palette.text),
              ),
              const SizedBox(height: 8),
              Text(
                _tab == _LibraryTab.liked
                    ? l10n.t(
                        'Tap the heart on a track to save it on this device.',
                      )
                    : l10n.t(
                        'Tracks show up here after they start playing. Saved on this device only.',
                      ),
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

  Widget _buildFooter(RadioPalette palette, AppLocalizations l10n) {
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
              l10n.t("Couldn't load more · Try again"),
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
              l10n.t('Load more tracks'),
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
    final AppLocalizations l10n = AppLocalizations.of(context);
    return Row(
      children: <Widget>[
        _LibraryTabButton(
          key: LaunchKeys.libraryTabSongbook,
          label: l10n.t('Songbook'),
          selected: tab == _LibraryTab.songbook,
          palette: palette,
          onTap: () => onChanged(_LibraryTab.songbook),
        ),
        _LibraryTabButton(
          key: LaunchKeys.libraryTabLiked,
          label: l10n.t('Liked {count}', <String, Object?>{
            'count': likedCount,
          }),
          selected: tab == _LibraryTab.liked,
          palette: palette,
          onTap: () => onChanged(_LibraryTab.liked),
        ),
        _LibraryTabButton(
          key: LaunchKeys.libraryTabRecent,
          label: l10n.t('Recent {count}', <String, Object?>{
            'count': recentCount,
          }),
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
      onTap: onTap,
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
    final AppLocalizations l10n = AppLocalizations.of(context);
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
          if (track.trackNo > 0)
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
                      onTap: canRequest && onRequest != null && !requestBusy
                          ? onRequest
                          : null,
                      label: l10n.t('Request {title}', <String, Object?>{
                        'title': track.title,
                      }),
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
                            requestBusy
                                ? l10n.t('Requesting…')
                                : l10n.t('Request'),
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
                      onTap: onToggleFavourite,
                      label: isFavourite
                          ? l10n.t(
                              'Remove {title} from Liked',
                              <String, Object?>{'title': track.title},
                            )
                          : l10n.t('Save {title} to Liked', <String, Object?>{
                              'title': track.title,
                            }),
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
                        tooltip: l10n.t(
                          'More options for {title}',
                          <String, Object?>{'title': track.title},
                        ),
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
                                  l10n.t('Report'),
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
