import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/launch/guest_session.dart';
import '../../core/launch/launch_api.dart';
import '../../design_system/design_system.dart';
import '../../i18n/app_localizations.dart';
import 'launch_keys.dart';

class ReportReasonOption {
  const ReportReasonOption(this.code, this.label);
  final String code;
  final String label;
}

const List<ReportReasonOption> launchReportReasons = <ReportReasonOption>[
  ReportReasonOption('copyright', 'Copyright infringement'),
  ReportReasonOption('sexual_content', 'Sexual content'),
  ReportReasonOption('hate_harassment', 'Hate or harassment'),
  ReportReasonOption('violence', 'Violence or threats'),
  ReportReasonOption('misinformation', 'Misinformation'),
  ReportReasonOption('other', 'Something else'),
];

/// Opens the modal report sheet on the night surface.
Future<void> showLaunchReportSheet(
  BuildContext context, {
  String? trackId,
  String? requestId,
  required String subjectLabel,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (BuildContext sheetContext) {
      return RadioSurfaceScope(
        surface: RadioSurface.night,
        child: LaunchReportSheet(
          trackId: trackId,
          requestId: requestId,
          subjectLabel: subjectLabel,
        ),
      );
    },
  );
}

class LaunchReportSheet extends ConsumerStatefulWidget {
  const LaunchReportSheet({
    super.key,
    this.trackId,
    this.requestId,
    required this.subjectLabel,
  });

  final String? trackId;
  final String? requestId;
  final String subjectLabel;

  @override
  ConsumerState<LaunchReportSheet> createState() => _LaunchReportSheetState();
}

class _LaunchReportSheetState extends ConsumerState<LaunchReportSheet> {
  final TextEditingController _details = TextEditingController();
  String? _reason;
  bool _submitting = false;
  bool _success = false;
  String? _error;
  String? _reportId;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final String? reason = _reason;
    if (reason == null || _submitting) return;
    final AppLocalizations l10n = AppLocalizations.of(context);
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final GuestSession guest = await ref.read(guestSessionProvider.future);
      final String? token = await guest.peekToken();
      final LaunchApi api = await ref.read(launchApiProvider.future);
      ReportResult result;
      try {
        result = await api.submitReport(
          trackId: widget.trackId,
          requestId: widget.requestId,
          reason: reason,
          details: _details.text,
          bearerToken: token,
        );
      } on LaunchApiException catch (error) {
        if (error.isUnauthorized && token != null) {
          result = await api.submitReport(
            trackId: widget.trackId,
            requestId: widget.requestId,
            reason: reason,
            details: _details.text,
          );
        } else {
          rethrow;
        }
      }
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _success = true;
        _reportId = result.id;
      });
    } on LaunchApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = _reportErrorCopy(l10n, error);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = l10n.t(
          "We couldn't send your report. Please try again.",
        );
      });
    }
  }

  String _reportErrorCopy(AppLocalizations l10n, LaunchApiException error) {
    if (error.isNetwork) {
      return l10n.t(
        "Couldn't reach the station. Check your connection and try again.",
      );
    }
    if (error.isRateLimited) {
      return l10n.t(
        'Too many reports from this connection today. Please try again tomorrow.',
      );
    }
    return l10n.t("We couldn't send your report. Please try again.");
  }

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final AppLocalizations l10n = AppLocalizations.of(context);
    final double keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: Container(
        key: LaunchKeys.reportSheet,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        ),
        decoration: BoxDecoration(
          color: palette.raised,
          border: Border(top: BorderSide(color: palette.line)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 36,
                    height: 3,
                    decoration: BoxDecoration(
                      color: palette.line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        l10n.t('Report this track'),
                        style: RadioTypography.titleM.copyWith(
                          color: palette.text,
                          fontSize: 24,
                        ),
                      ),
                    ),
                    LineIconButton(
                      key: LaunchKeys.reportCloseButton,
                      icon: RadioGlyph.close,
                      label: l10n.t('Close report'),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                  ],
                ),
                if (_success)
                  _buildSuccess(palette, l10n)
                else
                  _buildForm(palette, l10n),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildForm(RadioPalette palette, AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: 6),
        Text(
          l10n.t(
            'Reporting: {subject}',
            <String, Object?>{'subject': widget.subjectLabel},
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: RadioTypography.bodySmall.copyWith(color: palette.muted),
        ),
        const SizedBox(height: 18),
        Text(
          l10n.t('Reason'),
          style: RadioTypography.caption.copyWith(
            color: palette.muted,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 4),
        for (final ReportReasonOption option in launchReportReasons)
          _ReasonRow(
            key: LaunchKeys.reportReason(option.code),
            label: l10n.t(option.label),
            selected: _reason == option.code,
            palette: palette,
            onTap: _submitting
                ? null
                : () => setState(() {
                    _reason = option.code;
                    _error = null;
                  }),
          ),
        const SizedBox(height: 16),
        Text(
          l10n.t('Details (optional)'),
          style: RadioTypography.caption.copyWith(
            color: palette.muted,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: palette.base.withValues(alpha: 0.72),
            border: Border.all(color: palette.line),
          ),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: TextField(
            key: LaunchKeys.reportDetailsInput,
            controller: _details,
            enabled: !_submitting,
            maxLength: 1000,
            maxLines: 3,
            minLines: 2,
            style: RadioTypography.body.copyWith(color: palette.text),
            cursorColor: palette.signal,
            decoration: InputDecoration(
              hintText: l10n.t(
                "Tell us what's wrong — including if this imitates a real artist or person.",
              ),
              hintStyle: RadioTypography.body.copyWith(
                color: palette.muted.withValues(alpha: 0.8),
              ),
              counterStyle: RadioTypography.caption.copyWith(
                color: palette.muted,
              ),
            ),
          ),
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            _error!,
            key: LaunchKeys.reportError,
            style: RadioTypography.caption.copyWith(color: palette.danger),
          ),
        ],
        const SizedBox(height: 16),
        PrimaryPillButton(
          key: LaunchKeys.reportSubmitButton,
          label: l10n.t('Submit report'),
          loadingLabel: l10n.t('Sending report…'),
          isLoading: _submitting,
          onPressed: _reason == null || _submitting ? null : _submit,
        ),
        const SizedBox(height: 12),
        Text(
          l10n.t('Reports help us keep the station safe.'),
          style: RadioTypography.caption.copyWith(color: palette.muted),
        ),
      ],
    );
  }

  Widget _buildSuccess(RadioPalette palette, AppLocalizations l10n) {
    return Column(
      key: LaunchKeys.reportSuccess,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: 22),
        Text(
          l10n.t("Thanks — we'll take a look."),
          style: RadioTypography.titleM.copyWith(color: palette.text),
        ),
        const SizedBox(height: 10),
        Text(
          l10n.t("If it breaks our rules, we'll remove it from the station."),
          style: RadioTypography.bodySmall.copyWith(
            color: palette.text.withValues(alpha: 0.82),
            height: 1.65,
          ),
        ),
        if (_reportId != null) ...<Widget>[
          const SizedBox(height: 14),
          Text(
            l10n.t(
              'Ref. {reference}',
              <String, Object?>{
                'reference': _reportId!.substring(
                  0,
                  _reportId!.length.clamp(0, 8),
                ),
              },
            ),
            style: RadioTypography.mono.copyWith(
              color: palette.muted,
              fontSize: 11,
            ),
          ),
        ],
        const SizedBox(height: 24),
        PrimaryPillButton(
          key: LaunchKeys.reportDoneButton,
          label: l10n.t('Done'),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ],
    );
  }
}

class _ReasonRow extends StatelessWidget {
  const _ReasonRow({
    super.key,
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final RadioPalette palette;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null,
      label: label,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: palette.line.withValues(alpha: 0.55),
                  ),
                ),
              ),
              child: Row(
                children: <Widget>[
                  SizedBox.square(
                    dimension: 22,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected ? palette.signal : palette.muted,
                          width: selected ? 1.8 : 1.2,
                        ),
                      ),
                      child: selected
                          ? Center(
                              child: Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: palette.signal,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      label,
                      style: RadioTypography.body.copyWith(
                        color: palette.text,
                        fontWeight: selected
                            ? FontWeight.w500
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (selected)
                    RadioLineIcon(
                      RadioGlyph.check,
                      size: 16,
                      color: palette.signal,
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
