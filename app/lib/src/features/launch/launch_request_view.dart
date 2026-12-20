import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/launch/guest_session.dart';
import '../../core/launch/launch_api.dart';
import '../../core/launch/launch_bootstrap.dart';
import '../../core/launch/launch_flags.dart';
import '../../core/launch/launch_links.dart';
import '../../core/session/uuid_v4.dart';
import '../../design_system/design_system.dart';
import '../../i18n/app_localizations.dart';
import 'launch_keys.dart';
import 'launch_legal_page.dart';

class _PromptIdea {
  const _PromptIdea(this.label, this.prompt);
  final String label;
  final String prompt;
}

const List<_PromptIdea> _promptIdeas = <_PromptIdea>[
  _PromptIdea('Sunlit acoustic folk', 'Morning sunlight acoustic indie folk'),
  _PromptIdea('Rainy lo-fi', 'Rainy midnight lo-fi for studying'),
  _PromptIdea('Coming home', 'A warm song about coming home'),
];

/// Screen 02 · Request — text song request form with explicit outcomes.
///
/// The guest token is created lazily on the first submission. Results show
/// whether the idea matched the library, joined the live queue, or had no
/// match, including degraded reasons and ETA / queue position.
class LaunchRequestView extends ConsumerStatefulWidget {
  const LaunchRequestView({super.key, this.onOpenLegal});

  final ValueChanged<LaunchLegalDocument>? onOpenLegal;

  @override
  ConsumerState<LaunchRequestView> createState() => _LaunchRequestViewState();
}

class _LaunchRequestViewState extends ConsumerState<LaunchRequestView> {
  final TextEditingController _prompt = TextEditingController();
  SongRequestResult? _result;
  String? _error;
  bool _errorRetryable = false;
  bool _submitting = false;
  String? _idempotencyKey;
  String? _idempotencyPrompt;
  final Map<String, String> _candidateKeys = <String, String>{};
  int _generation = 0;
  String? _activePollRequestId;
  Timer? _pollTimer;
  bool _polling = false;
  int _pollAttempts = 0;
  final Set<String> _candidateBusy = <String>{};
  String? _candidateError;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    _prompt.addListener(_onPromptChanged);
  }

  @override
  void dispose() {
    _generation++;
    _stopPolling();
    _prompt.removeListener(_onPromptChanged);
    _prompt.dispose();
    super.dispose();
  }

  void _onPromptChanged() {
    final String text = _prompt.text.trim();
    final bool promptChanged =
        _idempotencyPrompt != null && text != _idempotencyPrompt;
    if (promptChanged && _submitting == false) {
      _idempotencyKey = null;
      _idempotencyPrompt = null;
    }
    if (mounted && (promptChanged || _error != null)) {
      setState(() {
        _error = null;
        _errorRetryable = false;
      });
    } else if (mounted) {
      setState(() {});
    }
  }

  bool get _canSubmit =>
      !_submitting &&
      _candidateBusy.isEmpty &&
      _prompt.text.trim().isNotEmpty &&
      _prompt.text.trim().length <= 300;

  Future<void> _submit() async {
    final String text = _prompt.text.trim();
    if (text.isEmpty ||
        text.length > 300 ||
        _submitting ||
        _candidateBusy.isNotEmpty) {
      return;
    }
    final AppLocalizations l10n = AppLocalizations.of(context);
    FocusScope.of(context).unfocus();
    final int generation = _beginFlow();
    final String key = (_idempotencyKey != null && _idempotencyPrompt == text)
        ? _idempotencyKey!
        : generateUuidV4();
    _idempotencyKey = key;
    _idempotencyPrompt = text;
    setState(() {
      _submitting = true;
      _error = null;
      _errorRetryable = false;
      _result = null;
      _candidateError = null;
      _candidateBusy.clear();
    });
    _candidateKeys.clear();
    try {
      final GuestSession guest = await ref.read(guestSessionProvider.future);
      if (!_isFlowActive(generation)) return;
      final LaunchApi api = await ref.read(launchApiProvider.future);
      if (!_isFlowActive(generation)) return;
      String token = await guest.ensureToken();
      if (!_isFlowActive(generation)) return;
      SongRequestResult result;
      try {
        result = await api.submitRequest(
          prompt: text,
          idempotencyKey: key,
          bearerToken: token,
        );
      } on LaunchApiException catch (error) {
        if (!error.isUnauthorized) rethrow;
        if (!_isFlowActive(generation)) return;
        token = await guest.refreshAfterUnauthorized();
        if (!_isFlowActive(generation)) return;
        result = await api.submitRequest(
          prompt: text,
          idempotencyKey: key,
          bearerToken: token,
        );
      }
      if (!_isFlowActive(generation)) return;
      _idempotencyKey = null;
      _idempotencyPrompt = null;
      setState(() {
        _submitting = false;
        _result = result;
        _error = null;
      });
      if (result.outcome == SongRequestOutcome.queued &&
          result.requestId != null) {
        _startPolling(result.requestId!, guest, api, generation);
      }
    } on LaunchApiException catch (error) {
      if (!_isFlowActive(generation)) return;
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
        _submitting = false;
        _error = _requestErrorCopy(l10n, error);
        _errorRetryable = retryable;
        if (!retryable) {
          _idempotencyKey = null;
          _idempotencyPrompt = null;
        }
      });
    } catch (_) {
      if (!_isFlowActive(generation)) return;
      setState(() {
        _submitting = false;
        _error = l10n.t(
          "Couldn't reach the station. Check your connection and try again.",
        );
        _errorRetryable = true;
      });
    }
  }

  Future<void> _requestSimilar(RequestTrack track) async {
    if (_submitting || _candidateBusy.isNotEmpty) return;
    final AppLocalizations l10n = AppLocalizations.of(context);
    FocusScope.of(context).unfocus();
    final int generation = _beginFlow();
    final String key = _candidateKeys[track.id] ?? generateUuidV4();
    _candidateKeys[track.id] = key;
    setState(() {
      _candidateBusy.add(track.id);
      _candidateError = null;
    });
    try {
      final GuestSession guest = await ref.read(guestSessionProvider.future);
      if (!_isFlowActive(generation)) return;
      final LaunchApi api = await ref.read(launchApiProvider.future);
      if (!_isFlowActive(generation)) return;
      String token = await guest.ensureToken();
      if (!_isFlowActive(generation)) return;
      SongRequestResult result;
      try {
        result = await api.submitTrackRequest(
          trackId: track.id,
          idempotencyKey: key,
          bearerToken: token,
        );
      } on LaunchApiException catch (error) {
        if (!error.isUnauthorized) rethrow;
        if (!_isFlowActive(generation)) return;
        token = await guest.refreshAfterUnauthorized();
        if (!_isFlowActive(generation)) return;
        result = await api.submitTrackRequest(
          trackId: track.id,
          idempotencyKey: key,
          bearerToken: token,
        );
      }
      if (!_isFlowActive(generation)) return;
      _candidateKeys.clear();
      _idempotencyKey = null;
      _idempotencyPrompt = null;
      setState(() {
        _candidateBusy.remove(track.id);
        _result = result;
        _error = null;
        _errorRetryable = false;
        _candidateError = null;
      });
      if (result.outcome == SongRequestOutcome.queued &&
          result.requestId != null) {
        _startPolling(result.requestId!, guest, api, generation);
      }
    } on LaunchApiException catch (error) {
      if (!_isFlowActive(generation)) return;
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
      if (!retryable) _candidateKeys.remove(track.id);
      setState(() {
        _candidateBusy.remove(track.id);
        _candidateError = _requestErrorCopy(l10n, error);
      });
    } catch (_) {
      if (!_isFlowActive(generation)) return;
      setState(() {
        _candidateBusy.remove(track.id);
        _candidateError = l10n.t(
          "Couldn't reach the station. Check your connection and try again.",
        );
      });
    }
  }

  Future<void> _shareTrack(RequestTrack track) async {
    if (_sharing) return;
    final AppLocalizations l10n = AppLocalizations.of(context);
    final BootstrapResolution? resolution = ref
        .read(launchBootstrapControllerProvider)
        .value;
    if (resolution == null) return;
    final Uri url = launchTrackShareUri(
      resolution.bootstrap.webOrigin,
      track.id,
    );
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    final Rect? origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    setState(() => _sharing = true);
    try {
      await ref
          .read(trackShareServiceProvider)
          .shareTrack(
            title: track.title,
            caption: track.caption,
            message: l10n.t(
              'Listen to {title} on Midnight FM',
              <String, Object?>{'title': track.title},
            ),
            url: url,
            sharePositionOrigin: origin,
          );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.t("Couldn't open the share sheet."))),
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  String _requestErrorCopy(AppLocalizations l10n, LaunchApiException error) {
    if (error.isNetwork) {
      return l10n.t(
        "Couldn't reach the station. Check your connection and try again.",
      );
    }
    final String? code = error.code;
    if (code == 'CONTENT_FILTERED' ||
        code == 'INVALID_PROMPT' ||
        error.statusCode == 422) {
      return l10n.t(
        'That request was blocked by our content rules. Try different words.',
      );
    }
    if (error.isRateLimited ||
        code == 'IP_RATE_LIMITED' ||
        code == 'TOKEN_TEXT_QUOTA_EXHAUSTED' ||
        code == 'SESSION_RATE_LIMITED') {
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
    if (error.isUnauthorized) {
      return l10n.t('Something went wrong on our side. Please try again.');
    }
    return l10n.t(
      'The station had trouble with that request. Please try again.',
    );
  }

  bool _isFlowActive(int generation) => mounted && generation == _generation;

  int _beginFlow() {
    _generation++;
    _stopPolling();
    return _generation;
  }

  void _startPolling(
    String requestId,
    GuestSession guest,
    LaunchApi api,
    int generation,
  ) {
    _stopPolling();
    _activePollRequestId = requestId;
    _pollAttempts = 0;
    _pollTimer = Timer.periodic(const Duration(seconds: 9), (
      Timer timer,
    ) async {
      if (!_isFlowActive(generation) || _activePollRequestId != requestId) {
        timer.cancel();
        return;
      }
      if (_polling) return;
      _pollAttempts++;
      if (_pollAttempts > 120) {
        timer.cancel();
        if (_pollTimer == timer) _pollTimer = null;
        _activePollRequestId = null;
        return;
      }
      _polling = true;
      setState(() {});
      try {
        String token = await guest.ensureToken();
        if (!_isFlowActive(generation) || _activePollRequestId != requestId) {
          return;
        }
        SongRequestResult updated;
        try {
          updated = await api.fetchRequest(requestId, bearerToken: token);
        } on LaunchApiException catch (error) {
          if (!error.isUnauthorized) rethrow;
          if (!_isFlowActive(generation) || _activePollRequestId != requestId) {
            return;
          }
          token = await guest.refreshAfterUnauthorized();
          if (!_isFlowActive(generation) || _activePollRequestId != requestId) {
            return;
          }
          updated = await api.fetchRequest(requestId, bearerToken: token);
        }
        if (!_isFlowActive(generation) || _activePollRequestId != requestId) {
          return;
        }
        final String status = updated.request?.status ?? '';
        setState(() => _result = updated);
        if (updated.outcome != SongRequestOutcome.queued ||
            status == 'scheduled' ||
            status == 'completed' ||
            status == 'failed') {
          timer.cancel();
          if (_pollTimer == timer) _pollTimer = null;
          _activePollRequestId = null;
        }
      } catch (_) {
        // Keep the last known status; retry on the next tick.
      } finally {
        if (_isFlowActive(generation)) {
          _polling = false;
          setState(() {});
        }
      }
    });
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _activePollRequestId = null;
    _polling = false;
    _pollAttempts = 0;
  }

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final AppLocalizations l10n = AppLocalizations.of(context);
    final LaunchFlags flags = ref.watch(launchFlagsProvider);
    final bool enabled = flags.textSongRequestAvailable;

    return SingleChildScrollView(
      key: LaunchKeys.requestView,
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: RadioSpacing.maxContentWidth,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                l10n.t('Request a song'),
                style: RadioTypography.displayL.copyWith(
                  color: palette.text,
                  fontSize: 34,
                  height: 1.14,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                l10n.t(
                  "Tell us what you want to hear in the quiet hours. A feeling, a scene, a line — we'll find it a place on the air.",
                ),
                style: RadioTypography.body.copyWith(
                  color: palette.text.withValues(alpha: 0.82),
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 22),
              if (!enabled)
                _buildDisabledNotice(palette, l10n)
              else ...<Widget>[
                Text(
                  l10n.t(
                    "Your request may shape the public broadcast. Please don't include personal details.",
                  ),
                  key: LaunchKeys.requestBroadcastNotice,
                  style: RadioTypography.caption.copyWith(
                    color: palette.text.withValues(alpha: 0.78),
                    fontSize: 12.5,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 12),
                _buildInput(palette, l10n),
                const SizedBox(height: 14),
                _buildIdeas(palette, l10n),
                const SizedBox(height: 18),
                PrimaryPillButton(
                  key: LaunchKeys.requestSubmitButton,
                  label: l10n.t('Send request'),
                  loadingLabel: l10n.t('Sending request…'),
                  isLoading: _submitting,
                  tone: PrimaryPillButtonTone.pine,
                  onPressed: _canSubmit ? _submit : null,
                ),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 16),
                  _buildError(palette, l10n),
                ],
                if (_result != null) ...<Widget>[
                  const SizedBox(height: 20),
                  _buildResult(palette, l10n, _result!),
                ],
              ],
              const SizedBox(height: 26),
              Container(height: 1, color: palette.line),
              const SizedBox(height: 10),
              Text(
                l10n.t('AI-generated music'),
                style: RadioTypography.caption.copyWith(
                  color: palette.muted,
                  fontSize: 12,
                ),
              ),
              if (widget.onOpenLegal != null) ...<Widget>[
                const SizedBox(height: 4),
                Row(
                  children: <Widget>[
                    _RequestLegalLink(
                      key: LaunchKeys.requestPrivacyLink,
                      label: l10n.t('Privacy Policy'),
                      palette: palette,
                      onTap: () =>
                          widget.onOpenLegal!(LaunchLegalDocument.privacy),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        '·',
                        style: RadioTypography.caption.copyWith(
                          color: palette.muted,
                        ),
                      ),
                    ),
                    _RequestLegalLink(
                      label: l10n.t('Terms of Use'),
                      palette: palette,
                      onTap: () =>
                          widget.onOpenLegal!(LaunchLegalDocument.terms),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInput(RadioPalette palette, AppLocalizations l10n) {
    return Container(
      decoration: BoxDecoration(
        color: palette.raised.withValues(alpha: 0.86),
        border: Border.all(color: palette.line),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: TextField(
        key: LaunchKeys.requestPromptInput,
        controller: _prompt,
        enabled: !_submitting,
        maxLength: 300,
        maxLines: 4,
        minLines: 3,
        textCapitalization: TextCapitalization.sentences,
        inputFormatters: <TextInputFormatter>[
          LengthLimitingTextInputFormatter(300),
        ],
        style: RadioTypography.body.copyWith(color: palette.text),
        cursorColor: palette.signal,
        decoration: InputDecoration(
          hintText: l10n.t('A slow song for a rainy drive home…'),
          hintStyle: RadioTypography.body.copyWith(
            color: palette.muted.withValues(alpha: 0.72),
          ),
          counterStyle: RadioTypography.caption.copyWith(color: palette.muted),
        ),
      ),
    );
  }

  Widget _buildIdeas(RadioPalette palette, AppLocalizations l10n) {
    return Wrap(
      spacing: 18,
      runSpacing: 0,
      children: <Widget>[
        for (int i = 0; i < _promptIdeas.length; i++)
          _IdeaChip(
            key: LaunchKeys.requestExample(i),
            label: l10n.t(_promptIdeas[i].label),
            palette: palette,
            onTap: _submitting
                ? null
                : () {
                    _prompt.text = l10n.t(_promptIdeas[i].prompt);
                    _prompt.selection = TextSelection.collapsed(
                      offset: _prompt.text.length,
                    );
                  },
          ),
      ],
    );
  }

  Widget _buildError(RadioPalette palette, AppLocalizations l10n) {
    return Container(
      key: LaunchKeys.requestError,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: palette.signal.withValues(alpha: 0.07),
        border: Border.all(color: palette.danger.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.error_outline_rounded,
                size: 16,
                color: palette.danger,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.t('Request not sent'),
                  style: RadioTypography.caption.copyWith(
                    color: palette.danger,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _error!,
            style: RadioTypography.bodySmall.copyWith(
              color: palette.text.withValues(alpha: 0.86),
            ),
          ),
          if (_errorRetryable) ...<Widget>[
            const SizedBox(height: 4),
            TextButton(
              key: LaunchKeys.requestRetryButton,
              onPressed: _submitting ? null : _submit,
              style: TextButton.styleFrom(
                foregroundColor: palette.signalInk,
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 40),
                alignment: Alignment.centerLeft,
                tapTargetSize: MaterialTapTargetSize.padded,
              ),
              child: Text(
                l10n.t('Try again'),
                style: RadioTypography.caption.copyWith(
                  color: palette.signalInk,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.underline,
                  decorationColor: palette.signalInk,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDisabledNotice(RadioPalette palette, AppLocalizations l10n) {
    return Column(
      key: LaunchKeys.requestDisabledNotice,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          l10n.t("Requests aren't available right now."),
          style: RadioTypography.titleM.copyWith(
            color: palette.text,
            fontSize: 24,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          l10n.t(
            'Keep listening — the station is still on air. Check back a little later.',
          ),
          style: RadioTypography.bodySmall.copyWith(
            color: palette.text.withValues(alpha: 0.82),
            height: 1.6,
          ),
        ),
      ],
    );
  }

  Widget _buildResult(
    RadioPalette palette,
    AppLocalizations l10n,
    SongRequestResult result,
  ) {
    final bool isMatch = result.outcome == SongRequestOutcome.libraryMatch;
    final bool isQueued = result.outcome == SongRequestOutcome.queued;
    final bool isNoMatch = result.outcome == SongRequestOutcome.noMatch;
    return Container(
      key: LaunchKeys.requestResultCard,
      padding: const EdgeInsets.only(top: 20),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            _resultHeadline(l10n, result),
            key: LaunchKeys.requestResultOutcome,
            style: RadioTypography.titleM.copyWith(
              color: palette.text,
              fontSize: 26,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 10),
          if (isMatch) ..._matchDetails(palette, l10n, result),
          if (isQueued) ..._queuedDetails(palette, l10n, result),
          if (isNoMatch) ...<Widget>[
            Text(
              l10n.t('Try a mood, a genre, or an instrument — or rephrase it.'),
              style: RadioTypography.bodySmall.copyWith(
                color: palette.text.withValues(alpha: 0.82),
                height: 1.6,
              ),
            ),
            if (result.similarTracks.isNotEmpty) ...<Widget>[
              const SizedBox(height: 18),
              Text(
                l10n.t('Closest on the shelf'),
                style: RadioTypography.caption.copyWith(
                  color: palette.muted,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.t(
                  'These real tracks are near your idea. Request one directly.',
                ),
                style: RadioTypography.bodySmall.copyWith(
                  color: palette.text.withValues(alpha: 0.82),
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 8),
              for (final RequestTrack candidate in result.similarTracks)
                _buildSimilarCard(palette, l10n, candidate),
            ],
            if (_candidateError != null) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                _candidateError!,
                key: LaunchKeys.requestError,
                style: RadioTypography.bodySmall.copyWith(
                  color: palette.danger,
                  height: 1.5,
                ),
              ),
            ],
          ],
          if (result.track != null) ...<Widget>[
            const SizedBox(height: 14),
            Semantics(
              button: true,
              onTap: _sharing
                  ? null
                  : () => unawaited(_shareTrack(result.track!)),
              label: l10n.t('Share {title}', <String, Object?>{
                'title': result.track!.title,
              }),
              child: ExcludeSemantics(
                child: TextButton(
                  key: LaunchKeys.requestResultShareButton,
                  onPressed: _sharing
                      ? null
                      : () => unawaited(_shareTrack(result.track!)),
                  style: TextButton.styleFrom(
                    foregroundColor: palette.signalInk,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(44, 44),
                    alignment: Alignment.centerLeft,
                  ),
                  child: Text(
                    l10n.t('Share this track'),
                    style: RadioTypography.caption.copyWith(
                      color: palette.signalInk,
                      fontSize: 12.5,
                      decoration: TextDecoration.underline,
                      decorationColor: palette.signalInk,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSimilarCard(
    RadioPalette palette,
    AppLocalizations l10n,
    RequestTrack track,
  ) {
    final bool busy = _candidateBusy.contains(track.id);
    final bool disabled = busy || _submitting || _candidateBusy.isNotEmpty;
    return Container(
      key: LaunchKeys.requestSimilarTrack(track.id),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: palette.line.withValues(alpha: 0.7)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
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
                    fontSize: 18,
                  ),
                ),
                if (track.caption.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(
                    track.caption,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: RadioTypography.bodySmall.copyWith(
                      color: palette.text.withValues(alpha: 0.76),
                      height: 1.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            button: true,
            enabled: !disabled,
            onTap: disabled ? null : () => unawaited(_requestSimilar(track)),
            label: l10n.t('Request {title}', <String, Object?>{
              'title': track.title,
            }),
            child: ExcludeSemantics(
              child: TextButton(
                key: LaunchKeys.requestSimilarButton(track.id),
                onPressed: disabled
                    ? null
                    : () => unawaited(_requestSimilar(track)),
                style: TextButton.styleFrom(
                  foregroundColor: palette.signalInk,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(44, 44),
                ),
                child: Text(
                  busy ? l10n.t('Requesting…') : l10n.t('Request'),
                  style: RadioTypography.caption.copyWith(
                    color: disabled ? palette.muted : palette.signalInk,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _matchDetails(
    RadioPalette palette,
    AppLocalizations l10n,
    SongRequestResult result,
  ) {
    return <Widget>[
      if (result.degraded) ...<Widget>[
        Text(
          _degradedReasonCopy(l10n, result.disabledReason),
          key: LaunchKeys.requestResultReason,
          style: RadioTypography.bodySmall.copyWith(
            color: palette.text.withValues(alpha: 0.84),
            height: 1.6,
          ),
        ),
        const SizedBox(height: 16),
      ],
      if (result.track != null) ...<Widget>[
        Text(
          result.track!.title,
          key: LaunchKeys.requestResultTitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: RadioTypography.titleS.copyWith(
            color: palette.text,
            fontSize: 20,
          ),
        ),
        if (result.track!.caption.isNotEmpty) ...<Widget>[
          const SizedBox(height: 5),
          Text(
            result.track!.caption,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: RadioTypography.bodySmall.copyWith(
              color: palette.text.withValues(alpha: 0.76),
              height: 1.55,
            ),
          ),
        ],
        const SizedBox(height: 12),
      ],
      Text(
        _timingCopy(l10n, result),
        key: LaunchKeys.requestResultEta,
        style: RadioTypography.caption.copyWith(
          color: palette.text.withValues(alpha: 0.82),
          fontSize: 12.5,
          height: 1.5,
        ),
      ),
    ];
  }

  List<Widget> _queuedDetails(
    RadioPalette palette,
    AppLocalizations l10n,
    SongRequestResult result,
  ) {
    final String status = (result.request?.status ?? '').toLowerCase();
    final bool scheduled = status == 'scheduled' || status == 'completed';
    final bool failed = status == 'failed';
    final String body = failed
        ? l10n.t("That one didn't come together. Try another idea.")
        : scheduled
        ? l10n.t("It's ready — here's where it lands in the show.")
        : l10n.t("We'll add it to the show as soon as it's ready.");
    return <Widget>[
      Text(
        body,
        style: RadioTypography.bodySmall.copyWith(
          color: palette.text.withValues(alpha: 0.84),
          height: 1.6,
        ),
      ),
      if (result.track != null) ...<Widget>[
        const SizedBox(height: 12),
        Text(
          result.track!.title,
          key: LaunchKeys.requestResultTitle,
          style: RadioTypography.titleS.copyWith(
            color: palette.text,
            fontSize: 20,
          ),
        ),
      ],
      const SizedBox(height: 12),
      Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          Text(
            _requestStatusLabel(l10n, result),
            key: LaunchKeys.requestResultStatus,
            style: RadioTypography.caption.copyWith(
              color: palette.muted,
              fontSize: 12,
            ),
          ),
          if (!failed)
            Text(
              scheduled
                  ? _timingCopy(l10n, result)
                  : _queueSummary(l10n, result),
              key: LaunchKeys.requestResultEta,
              style: RadioTypography.caption.copyWith(
                color: palette.text.withValues(alpha: 0.82),
                fontSize: 12.5,
              ),
            ),
        ],
      ),
      if (_polling) ...<Widget>[
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            SizedBox.square(
              dimension: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.3,
                valueColor: AlwaysStoppedAnimation<Color>(palette.signalInk),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              l10n.t('Updating automatically'),
              style: RadioTypography.caption.copyWith(
                color: palette.muted,
                fontSize: 11.5,
              ),
            ),
          ],
        ),
      ],
    ];
  }

  String _resultHeadline(AppLocalizations l10n, SongRequestResult result) {
    final String status = (result.request?.status ?? '').toLowerCase();
    switch (result.outcome) {
      case SongRequestOutcome.libraryMatch:
        if (result.degraded) return l10n.t('A library pick for now.');
        return result.effectiveQueuePosition == 1
            ? l10n.t("You're next.")
            : l10n.t("You're in line.");
      case SongRequestOutcome.queued:
        if (status == 'scheduled' || status == 'completed') {
          return l10n.t('Your song is on the way.');
        }
        return l10n.t('Your song is in the studio.');
      case SongRequestOutcome.noMatch:
        return l10n.t('No match for that one yet.');
    }
  }

  String _timingCopy(AppLocalizations l10n, SongRequestResult result) {
    final int? position = result.effectiveQueuePosition;
    final int? eta = result.effectiveEtaSeconds;
    if (position == 1) {
      return eta == null
          ? l10n.t('Plays right after this song.')
          : l10n.t(
              'Plays right after this song — about {eta}.',
              <String, Object?>{'eta': _humanEta(l10n, eta)},
            );
    }
    if (position != null && position > 1) {
      return eta == null
          ? l10n.t('#{position} in line.', <String, Object?>{
              'position': position,
            })
          : l10n.t('#{position} in line · about {eta}.', <String, Object?>{
              'position': position,
              'eta': _humanEta(l10n, eta),
            });
    }
    if (eta != null) {
      return l10n.t('About {eta} from now.', <String, Object?>{
        'eta': _humanEta(l10n, eta),
      });
    }
    return l10n.t('Later in the show.');
  }

  String _queueSummary(AppLocalizations l10n, SongRequestResult result) {
    final int? position = result.effectiveQueuePosition;
    final int? eta = result.effectiveEtaSeconds;
    final List<String> parts = <String>[
      if (position != null)
        position == 1
            ? l10n.t('Next in line')
            : l10n.t('#{position} in line', <String, Object?>{
                'position': position,
              }),
      if (eta != null)
        l10n.t('about {eta}', <String, Object?>{'eta': _humanEta(l10n, eta)}),
    ];
    return parts.isEmpty ? l10n.t('Later in the show') : parts.join(' · ');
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

  String _requestStatusLabel(AppLocalizations l10n, SongRequestResult result) {
    final String status = (result.request?.status ?? '').toLowerCase();
    switch (status) {
      case 'queued':
        return l10n.t('In the studio');
      case 'generating':
        return l10n.t('Being made');
      case 'scheduled':
      case 'completed':
        return l10n.t('On the way');
      case 'failed':
        return l10n.t("Couldn't be made");
      default:
        return l10n.t('In the studio');
    }
  }

  String _degradedReasonCopy(AppLocalizations l10n, String? code) {
    switch (code) {
      case 'TOKEN_QUOTA_EXHAUSTED':
      case 'TOKEN_TEXT_QUOTA_EXHAUSTED':
      case 'GLOBAL_QUOTA_EXHAUSTED':
        return l10n.t(
          "You've reached today's limit for new songs, so we've queued a library pick instead.",
        );
      case 'ACTIVE_GENERATION_EXISTS':
        return l10n.t(
          "You already have a song in the studio. Here's a library pick in the meantime.",
        );
      case 'QUEUE_FULL':
        return l10n.t(
          "The studio is busy right now, so we've queued a library pick instead.",
        );
      case 'LIVE_GENERATION_DISABLED':
      case 'KILL_SWITCH_FORCE_LIBRARY_ONLY':
      case 'KILL_SWITCH_STOP_ALL_AI_GENERATION':
      case 'WORKER_OFFLINE':
      case 'FEATURE_DISABLED':
      default:
        return l10n.t(
          "New songs aren't being made right now, so we picked the closest match from the library.",
        );
    }
  }
}

class _IdeaChip extends StatelessWidget {
  const _IdeaChip({
    super.key,
    required this.label,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final RadioPalette palette;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    return Semantics(
      button: true,
      enabled: onTap != null,
      onTap: onTap,
      label: l10n.t('Try idea: {label}', <String, Object?>{'label': label}),
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(4),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  label,
                  style: RadioTypography.caption.copyWith(
                    color: palette.text.withValues(alpha: 0.82),
                    fontSize: 12.5,
                    decoration: TextDecoration.underline,
                    decorationColor: palette.line,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RequestLegalLink extends StatelessWidget {
  const _RequestLegalLink({
    super.key,
    required this.label,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final RadioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  label,
                  style: RadioTypography.caption.copyWith(
                    fontSize: 11.5,
                    color: palette.muted,
                    decoration: TextDecoration.underline,
                    decorationColor: palette.line,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
