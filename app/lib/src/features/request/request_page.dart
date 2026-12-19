import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api.dart';
import '../../core/format/format.dart';
import '../../core/models/models.dart';
import '../../core/room/room.dart';
import '../../core/session/session.dart';
import '../../design_system/design_system.dart';

const String _title = '把此刻，\n说成一首歌。';
const String _promptHint = '写下一个场景、一种声音，\n或一句心事…';
const String _emptyPromptMessage = '写一句想听的吧。';
const String _promptTooLongMessage = '点歌描述最多 300 字，请精简后重试。';
const String _submitLabel = '请她唱这一首';
const String _submittingLabel = '正在交给暖暖…';
const String _queueEntryLabel = '去歌单查看进度';
const String _afterSubmitHint = '成形之前，可等新歌，也可先听旧曲';
const String _activeRequestMessage = '你已有一首正在生成。';
const String _cacheHitMessage = '曲库里已有这一首，已为你排入';
const String _waitPolicyHint = '新歌成形前，暖暖会陪着你。';
const String _emptyQueueMessage = '已排入队列';
const String _publicPromptNotice = 'AI 主播暖暖会据此生成歌曲；\n点歌内容会显示在公开歌单中，请勿填写敏感信息。';

const int _maxPromptLength = 300;
const int _minDurationSeconds = 30;
const int _maxDurationSeconds = 300;
const int _durationStepSeconds = 15;
const int _defaultDurationSeconds = 210;

const List<String> _inspirations = <String>[
  '雨夜城市民谣',
  '深夜 Lo-Fi',
  '80 年代合成器流行',
  '温柔木吉他',
];

const List<({String code, String label})> _languages =
    <({String code, String label})>[
      (code: 'zh', label: '中文'),
      (code: 'en', label: '英文'),
      (code: 'ja', label: '日文'),
      (code: 'instrumental', label: '纯音乐'),
    ];

/// The Request tab: a warm-paper, editorial page for describing a song and
/// handing it to 暖暖.
///
/// The host shell owns the [Scaffold] and the bottom navigation. This page
/// paints its own [RadioSurfaceScope], atmosphere backdrop and [SafeArea].
class RequestPage extends ConsumerStatefulWidget {
  const RequestPage({super.key});

  @override
  ConsumerState<RequestPage> createState() => _RequestPageState();
}

/// The queued / cache-hit confirmation shown above the primary action.
@immutable
class _RequestResult {
  const _RequestResult.queued({
    required this.requestId,
    this.queuePosition,
    this.etaSeconds,
    this.waitPolicy = WaitPolicy.wait,
  }) : isCacheHit = false;

  const _RequestResult.cacheHit()
    : requestId = null,
      queuePosition = null,
      etaSeconds = null,
      waitPolicy = WaitPolicy.wait,
      isCacheHit = true;

  final String? requestId;
  final int? queuePosition;
  final int? etaSeconds;
  final WaitPolicy waitPolicy;
  final bool isCacheHit;

  _RequestResult copyWith({
    int? queuePosition,
    int? etaSeconds,
    WaitPolicy? waitPolicy,
  }) {
    return _RequestResult.queued(
      requestId: requestId,
      queuePosition: queuePosition ?? this.queuePosition,
      etaSeconds: etaSeconds ?? this.etaSeconds,
      waitPolicy: waitPolicy ?? this.waitPolicy,
    );
  }
}

class _RequestPageState extends ConsumerState<RequestPage> {
  final TextEditingController _promptController = TextEditingController();
  final TextEditingController _vocalStyleController = TextEditingController();
  final TextEditingController _lyricsController = TextEditingController();

  String _language = 'zh';
  int _durationSeconds = _defaultDurationSeconds;
  bool _advancedExpanded = false;
  bool _submitting = false;
  bool _waitPolicySaving = false;
  bool _showQueueLink = false;
  String? _errorMessage;
  String? _waitPolicyMessage;
  _RequestResult? _result;

  bool get _canSubmit => _promptController.text.trim().isNotEmpty;

  @override
  void dispose() {
    _promptController.dispose();
    _vocalStyleController.dispose();
    _lyricsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final RoomState room = ref.watch(roomControllerProvider);
    // The value getter keeps the previous id across a provider refresh; any
    // resolved id is enough to compare requester_session_id with requests.
    final String? clientSessionId = ref.watch(clientSessionIdProvider).value;
    ref.listen<RoomState>(roomControllerProvider, (_, RoomState next) {
      _reconcileTrackedRequest(next);
    });
    final SongRequestDto? ownActive = _ownActiveRequest(
      room.snapshot,
      clientSessionId,
    );

    return RadioSurfaceScope(
      surface: RadioSurface.paper,
      child: Builder(
        builder: (BuildContext context) =>
            _buildPage(context, context.radioPalette, ownActive),
      ),
    );
  }

  Widget _buildPage(
    BuildContext context,
    RadioPalette palette,
    SongRequestDto? ownActive,
  ) {
    return AtmosphereBackdrop.request(
      imageAsset: 'assets/images/atmosphere_paper.jpg',
      child: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: RadioSpacing.maxContentWidth,
            ),
            child: SizedBox.expand(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Expanded(child: _buildScrollBody(context, palette)),
                  _buildFooter(context, palette, ownActive),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Scrollable editorial body
  // ---------------------------------------------------------------------

  Widget _buildScrollBody(BuildContext context, RadioPalette palette) {
    return SingleChildScrollView(
      key: const ValueKey<String>('request-scroll'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(
        RadioSpacing.pageHorizontal,
        20,
        RadioSpacing.pageHorizontal,
        24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const RadioEyebrow('点歌', uppercase: false),
          const SizedBox(height: 10),
          Semantics(
            header: true,
            child: Text(
              _title,
              style: RadioTypography.displayL.copyWith(
                fontSize: 44,
                height: 1.16,
                color: palette.text,
              ),
            ),
          ),
          const SizedBox(height: 24),
          _buildPromptField(palette),
          const SizedBox(height: 6),
          _buildAdvancedToggle(palette),
          if (_advancedExpanded) _buildAdvancedPanel(palette),
          const SizedBox(height: 28),
          Text(
            '从这些声音开始',
            style: RadioTypography.caption.copyWith(color: palette.muted),
          ),
          const SizedBox(height: 4),
          _buildInspirations(palette),
        ],
      ),
    );
  }

  Widget _buildPromptField(RadioPalette palette) {
    return TextField(
      key: const ValueKey<String>('request-prompt'),
      controller: _promptController,
      minLines: 3,
      maxLines: null,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      cursorColor: palette.signal,
      cursorWidth: 1.5,
      style: RadioTypography.body.copyWith(
        fontSize: 21,
        height: 1.5,
        color: palette.text,
      ),
      decoration: InputDecoration(
        hintText: _promptHint,
        hintStyle: RadioTypography.body.copyWith(
          fontSize: 21,
          height: 1.5,
          color: palette.muted,
        ),
        isDense: true,
        filled: false,
        contentPadding: const EdgeInsets.only(top: 4, bottom: 14),
        border: _underline(palette.line),
        enabledBorder: _underline(palette.line),
        focusedBorder: _underline(palette.signal),
      ),
      onChanged: (String _) {
        setState(() {
          _errorMessage = null;
          _showQueueLink = false;
        });
      },
    );
  }

  Widget _buildAdvancedToggle(RadioPalette palette) {
    return Semantics(
      button: true,
      toggled: _advancedExpanded,
      label: '更多定制',
      hint: '人声 · 语言 · 时长 · 歌词',
      excludeSemantics: true,
      child: InkWell(
        key: const ValueKey<String>('request-advanced-toggle'),
        onTap: () => setState(() => _advancedExpanded = !_advancedExpanded),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: RadioSpacing.minTap),
          child: Row(
            children: <Widget>[
              Text(
                '更多定制',
                style: RadioTypography.bodySmall.copyWith(
                  color: palette.text,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '人声 · 语言 · 时长 · 歌词',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RadioTypography.caption.copyWith(color: palette.muted),
                ),
              ),
              const SizedBox(width: 8),
              RadioLineIcon(
                _advancedExpanded ? RadioGlyph.close : RadioGlyph.plus,
                size: 20,
                color: palette.text,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAdvancedPanel(RadioPalette palette) {
    final TextStyle labelStyle = RadioTypography.caption.copyWith(
      color: palette.muted,
    );
    final String languageLabel = _languages
        .firstWhere(
          (({String code, String label}) item) => item.code == _language,
        )
        .label;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: 12),
        Text('人声风格', style: labelStyle),
        const SizedBox(height: 2),
        TextField(
          key: const ValueKey<String>('request-vocal-style'),
          controller: _vocalStyleController,
          textInputAction: TextInputAction.next,
          cursorColor: palette.signal,
          style: RadioTypography.body.copyWith(color: palette.text),
          decoration: _compactDecoration(palette, hintText: '比如：轻柔女声、烟嗓男声'),
        ),
        const SizedBox(height: 14),
        Container(
          constraints: const BoxConstraints(minHeight: RadioSpacing.minTap),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.line)),
          ),
          child: Row(
            children: <Widget>[
              Expanded(child: Text('语言', style: labelStyle)),
              Semantics(
                label: '语言',
                value: languageLabel,
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    key: const ValueKey<String>('request-language'),
                    value: _language,
                    isDense: true,
                    elevation: 0,
                    dropdownColor: palette.raised,
                    borderRadius: BorderRadius.zero,
                    icon: Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: RadioLineIcon(
                        RadioGlyph.chevronDown,
                        size: 20,
                        color: palette.muted,
                      ),
                    ),
                    style: RadioTypography.body.copyWith(color: palette.text),
                    items: <DropdownMenuItem<String>>[
                      for (final ({String code, String label}) item
                          in _languages)
                        DropdownMenuItem<String>(
                          key: ValueKey<String>(
                            'request-language-${item.code}',
                          ),
                          value: item.code,
                          child: Text(item.label),
                        ),
                    ],
                    onChanged: (String? value) {
                      if (value == null) return;
                      setState(() => _language = value);
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(child: Text('时长', style: labelStyle)),
            Text(
              '$_durationSeconds 秒',
              style: RadioTypography.mono.copyWith(
                fontSize: 12,
                color: palette.text,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderThemeData(
            trackHeight: 1.5,
            activeTrackColor: palette.signal,
            inactiveTrackColor: palette.line,
            thumbColor: palette.signal,
            overlayColor: palette.signal.withValues(alpha: 0.12),
            activeTickMarkColor: palette.line,
            inactiveTickMarkColor: palette.line,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
            showValueIndicator: ShowValueIndicator.onlyForDiscrete,
            valueIndicatorColor: palette.text,
            valueIndicatorTextStyle: RadioTypography.mono.copyWith(
              color: palette.base,
            ),
          ),
          child: Slider(
            key: const ValueKey<String>('request-duration'),
            min: _minDurationSeconds.toDouble(),
            max: _maxDurationSeconds.toDouble(),
            divisions:
                (_maxDurationSeconds - _minDurationSeconds) ~/
                _durationStepSeconds,
            value: _durationSeconds.toDouble(),
            label: '$_durationSeconds 秒',
            semanticFormatterCallback: (double value) => '${value.round()} 秒',
            onChanged: (double value) {
              setState(() => _durationSeconds = value.round());
            },
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              '$_minDurationSeconds 秒',
              style: RadioTypography.mono.copyWith(
                fontSize: 11,
                color: palette.muted,
              ),
            ),
            Text(
              '$_maxDurationSeconds 秒',
              style: RadioTypography.mono.copyWith(
                fontSize: 11,
                color: palette.muted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text('歌词', style: labelStyle),
        const SizedBox(height: 2),
        TextField(
          key: const ValueKey<String>('request-lyrics'),
          controller: _lyricsController,
          minLines: 2,
          maxLines: 5,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          cursorColor: palette.signal,
          style: RadioTypography.body.copyWith(color: palette.text),
          decoration: _compactDecoration(palette, hintText: '留空也没关系，电台会按描述作词'),
        ),
      ],
    );
  }

  Widget _buildInspirations(RadioPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int i = 0; i < _inspirations.length; i++) ...<Widget>[
          if (i > 0) Divider(height: 1, thickness: 1, color: palette.line),
          Semantics(
            button: true,
            label: _inspirations[i],
            excludeSemantics: true,
            child: InkWell(
              key: ValueKey<String>('request-inspiration-$i'),
              onTap: () => _fillPrompt(_inspirations[i]),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: RadioSpacing.minTap,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _inspirations[i],
                    style: RadioTypography.body.copyWith(color: palette.text),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  // ---------------------------------------------------------------------
  // Footer: result, waiting policy, error and primary action
  // ---------------------------------------------------------------------

  Widget _buildFooter(
    BuildContext context,
    RadioPalette palette,
    SongRequestDto? ownActive,
  ) {
    final _RequestResult? result = _result;
    final bool hasOwnActive = ownActive != null;
    final bool canSubmit = _canSubmit;

    VoidCallback? primaryAction;
    if (_submitting) {
      primaryAction = null;
    } else if (hasOwnActive) {
      primaryAction = _openQueue;
    } else if (canSubmit) {
      primaryAction = _submit;
    }

    Widget button = PrimaryPillButton(
      key: const ValueKey<String>('request-submit'),
      label: hasOwnActive ? _queueEntryLabel : _submitLabel,
      tone: PrimaryPillButtonTone.pine,
      onPressed: primaryAction,
      isLoading: _submitting,
      loadingLabel: _submittingLabel,
    );
    // An empty / whitespace draft cannot be submitted. The disabled button
    // still explains itself when tapped, without calling add.
    if (!_submitting && !hasOwnActive && !canSubmit) {
      button = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _showValidationHint,
        child: button,
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        RadioSpacing.pageHorizontal,
        8,
        RadioSpacing.pageHorizontal,
        16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (hasOwnActive)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                _activeRequestMessage,
                style: RadioTypography.bodySmall.copyWith(color: palette.text),
              ),
            ),
          if (result != null) _buildResultBlock(palette, result),
          if (_errorMessage != null) _buildErrorLine(palette),
          const SizedBox(height: 10),
          Text(
            _publicPromptNotice,
            textAlign: TextAlign.center,
            style: RadioTypography.caption.copyWith(color: palette.muted),
          ),
          const SizedBox(height: 10),
          button,
          const SizedBox(height: 8),
          Text(
            _afterSubmitHint,
            textAlign: TextAlign.center,
            style: RadioTypography.caption.copyWith(color: palette.muted),
          ),
        ],
      ),
    );
  }

  Widget _buildResultBlock(RadioPalette palette, _RequestResult result) {
    if (result.isCacheHit) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          _cacheHitMessage,
          style: RadioTypography.bodySmall.copyWith(color: palette.text),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            _queuedSummary(result),
            style: RadioTypography.bodySmall.copyWith(color: palette.text),
          ),
          Row(
            children: <Widget>[
              _buildWaitOption(palette, '等新歌', WaitPolicy.wait, result),
              const SizedBox(width: 18),
              _buildWaitOption(palette, '先听旧曲', WaitPolicy.oldFirst, result),
            ],
          ),
          if (_waitPolicyMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                _waitPolicyMessage!,
                style: RadioTypography.caption.copyWith(color: palette.muted),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildWaitOption(
    RadioPalette palette,
    String label,
    WaitPolicy policy,
    _RequestResult result,
  ) {
    final bool selected = result.waitPolicy == policy;
    final bool enabled =
        !_waitPolicySaving && !selected && result.requestId != null;
    final Color textColor = selected
        ? palette.signalInk
        : (enabled ? palette.muted : palette.muted.withValues(alpha: 0.6));

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey<String>('request-wait-policy-${policy.wire}'),
        onTap: enabled ? () => _selectWaitPolicy(policy) : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: RadioSpacing.minTap),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? palette.signal : Colors.transparent,
                width: 1.5,
              ),
            ),
          ),
          child: Text(
            label,
            style: RadioTypography.bodySmall.copyWith(
              color: textColor,
              fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorLine(RadioPalette palette) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Text(
              _errorMessage!,
              style: RadioTypography.caption.copyWith(color: palette.danger),
            ),
          ),
          if (_showQueueLink)
            Semantics(
              button: true,
              label: _queueEntryLabel,
              child: InkWell(
                onTap: _openQueue,
                child: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    _queueEntryLabel,
                    style: RadioTypography.caption.copyWith(
                      color: palette.signalInk,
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

  String _queuedSummary(_RequestResult result) {
    final String position = result.queuePosition == null
        ? _emptyQueueMessage
        : '已排第 ${result.queuePosition} 位';
    final int? eta = result.etaSeconds;
    if (eta == null) return position;
    return '$position · 约 ${formatEta(eta)}';
  }

  // ---------------------------------------------------------------------
  // Actions and state reconciliation
  // ---------------------------------------------------------------------

  void _fillPrompt(String text) {
    _promptController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() {
      _errorMessage = null;
      _showQueueLink = false;
    });
  }

  void _showValidationHint() {
    final String prompt = _promptController.text.trim();
    final String? message = prompt.isEmpty
        ? _emptyPromptMessage
        : (prompt.runes.length > _maxPromptLength
              ? _promptTooLongMessage
              : null);
    if (message == null) return;
    setState(() => _errorMessage = message);
    _announce(message);
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final String prompt = _promptController.text.trim();
    if (prompt.isEmpty) {
      setState(() => _errorMessage = _emptyPromptMessage);
      _announce(_emptyPromptMessage);
      return;
    }
    if (prompt.runes.length > _maxPromptLength) {
      setState(() => _errorMessage = _promptTooLongMessage);
      _announce(_promptTooLongMessage);
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
      _showQueueLink = false;
      _waitPolicyMessage = null;
      _result = null;
    });

    try {
      final CreateSongRequestResponse response = await ref
          .read(roomControllerProvider.notifier)
          .add(
            prompt: prompt,
            lyrics: _trimToNull(_lyricsController.text),
            vocalStyle: _trimToNull(_vocalStyleController.text),
            language: _language,
            targetDurationSec: _durationSeconds,
            waitPolicy: WaitPolicy.wait,
          );
      if (!mounted) return;
      String announcement = '';
      setState(() {
        _submitting = false;
        announcement = _applyResponse(response);
      });
      if (announcement.isNotEmpty) _announce(announcement);
    } on RadioApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMessage = error.userMessage;
        _showQueueLink =
            error.code == 'SESSION_ACTIVE_REQUEST_LIMIT' ||
            error.code == 'UNIQUE_CONFLICT';
      });
      _announce(error.userMessage);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMessage = kRadioUnknownErrorMessage;
      });
      _announce(kRadioUnknownErrorMessage);
    }
  }

  /// Applies a successful submission, clears the draft and returns the line
  /// that should be announced to assistive technology.
  String _applyResponse(CreateSongRequestResponse response) {
    if (response.outcome == CreateSongRequestOutcome.cacheHit) {
      _result = const _RequestResult.cacheHit();
      _waitPolicyMessage = null;
      _errorMessage = null;
      _showQueueLink = false;
      _clearDraft();
      return _cacheHitMessage;
    }

    final SongRequestDto? request = response.request;
    if (request == null) {
      _result = const _RequestResult.queued(requestId: null);
      _clearDraft();
      return _emptyQueueMessage;
    }

    final SongRequestDto? live = _findRequest(
      ref.read(roomControllerProvider).snapshot,
      request.id,
    );
    final _RequestResult result = _RequestResult.queued(
      requestId: request.id,
      queuePosition: request.queuePosition ?? live?.queuePosition,
      etaSeconds: request.etaSeconds ?? live?.etaSeconds,
      waitPolicy: live?.waitPolicy ?? request.waitPolicy,
    );
    _result = result;
    _waitPolicyMessage = null;
    _errorMessage = null;
    _showQueueLink = false;
    _clearDraft();
    return _queuedSummary(result);
  }

  void _clearDraft() {
    _promptController.clear();
    _vocalStyleController.clear();
    _lyricsController.clear();
    _language = 'zh';
    _durationSeconds = _defaultDurationSeconds;
    _advancedExpanded = false;
  }

  Future<void> _selectWaitPolicy(WaitPolicy policy) async {
    final _RequestResult? current = _result;
    final String? requestId = current?.requestId;
    if (current == null || requestId == null || _waitPolicySaving) return;
    if (current.isCacheHit || current.waitPolicy == policy) return;

    final WaitPolicy previous = current.waitPolicy;
    setState(() {
      _waitPolicySaving = true;
      _errorMessage = null;
      _showQueueLink = false;
      _waitPolicyMessage = null;
      _result = current.copyWith(waitPolicy: policy);
    });

    try {
      final SetWaitPolicyResponse response = await ref
          .read(roomControllerProvider.notifier)
          .setWaitPolicy(requestId, policy);
      if (!mounted) return;
      String? message;
      if (policy == WaitPolicy.oldFirst) {
        final TrackDto? fallback = response.fallbackTrack;
        if (fallback != null) message = '《${fallback.title}》先陪你等。';
      } else {
        message = _waitPolicyHint;
      }
      setState(() {
        _waitPolicySaving = false;
        _result = _result?.copyWith(
          waitPolicy: response.request?.waitPolicy ?? policy,
        );
        _waitPolicyMessage = message;
      });
      if (message != null) _announce(message);
    } on RadioApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _waitPolicySaving = false;
        _result = _result?.copyWith(waitPolicy: previous);
        _errorMessage = error.userMessage;
      });
      _announce(error.userMessage);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _waitPolicySaving = false;
        _result = _result?.copyWith(waitPolicy: previous);
        _errorMessage = kRadioUnknownErrorMessage;
      });
      _announce(kRadioUnknownErrorMessage);
    }
  }

  void _openQueue() {
    FocusScope.of(context).unfocus();
    ref
        .read(roomControllerProvider.notifier)
        .selectTab(TextBottomNav.queueIndex);
  }

  /// Keeps the queued result tied to the real request: a terminal status or
  /// an absent queue entry ends the confirmation and wait-policy choices.
  void _reconcileTrackedRequest(RoomState room) {
    final _RequestResult? result = _result;
    final String? requestId = result?.requestId;
    if (result == null || requestId == null) return;
    final RoomSnapshotDto? snapshot = room.snapshot;
    if (snapshot == null) return;

    final SongRequestDto? live = _findRequest(snapshot, requestId);
    if (live == null || !live.isActive) {
      if (!mounted) return;
      setState(() {
        _result = null;
        _waitPolicyMessage = null;
        _waitPolicySaving = false;
      });
      return;
    }

    final WaitPolicy policy = _waitPolicySaving
        ? result.waitPolicy
        : live.waitPolicy;
    final bool changed =
        policy != result.waitPolicy ||
        live.queuePosition != result.queuePosition ||
        live.etaSeconds != result.etaSeconds;
    if (!changed || !mounted) return;
    setState(() {
      _result = result.copyWith(
        queuePosition: live.queuePosition,
        etaSeconds: live.etaSeconds,
        waitPolicy: policy,
      );
    });
  }

  void _announce(String message) {
    if (!MediaQuery.supportsAnnounceOf(context)) return;
    SemanticsService.sendAnnouncement(
      View.of(context),
      message,
      Directionality.of(context),
    );
  }
}

// ---------------------------------------------------------------------
// Small shared helpers
// ---------------------------------------------------------------------

SongRequestDto? _findRequest(RoomSnapshotDto? snapshot, String requestId) {
  if (snapshot == null) return null;
  for (final SongRequestDto request in snapshot.generationQueue) {
    if (request.id == requestId) return request;
  }
  return null;
}

SongRequestDto? _ownActiveRequest(
  RoomSnapshotDto? snapshot,
  String? clientSessionId,
) {
  if (snapshot == null || clientSessionId == null || clientSessionId.isEmpty) {
    return null;
  }
  for (final SongRequestDto request in snapshot.generationQueue) {
    if (request.requesterSessionId == clientSessionId && request.isActive) {
      return request;
    }
  }
  return null;
}

String? _trimToNull(String value) {
  final String trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

InputBorder _underline(Color color) {
  return UnderlineInputBorder(
    borderSide: BorderSide(color: color, width: 1),
    borderRadius: BorderRadius.zero,
  );
}

InputDecoration _compactDecoration(
  RadioPalette palette, {
  required String hintText,
}) {
  return InputDecoration(
    hintText: hintText,
    hintStyle: RadioTypography.bodySmall.copyWith(color: palette.muted),
    isDense: true,
    filled: false,
    contentPadding: const EdgeInsets.only(top: 8, bottom: 10),
    border: _underline(palette.line),
    enabledBorder: _underline(palette.line),
    focusedBorder: _underline(palette.signal),
  );
}
