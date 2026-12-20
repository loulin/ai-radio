import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design_system/design_system.dart';
import '../../i18n/app_localizations.dart';
import '../../i18n/locale_controller.dart';
import 'launch_keys.dart';

/// Opens the language picker from the Settings sheet.
Future<void> showLaunchLanguageSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (BuildContext sheetContext) => const RadioSurfaceScope(
      surface: RadioSurface.night,
      child: LaunchLanguageSheet(),
    ),
  );
}

/// Language picker: native names, the current selection checked, and a
/// cancel/back path. Choosing a language updates the whole app in place.
class LaunchLanguageSheet extends ConsumerWidget {
  const LaunchLanguageSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final RadioPalette palette = context.radioPalette;
    final AppLocalizations l10n = AppLocalizations.of(context);
    final Locale currentLocale = ref.watch(
      appLocaleControllerProvider.select(
        (AppLocaleState state) => state.locale,
      ),
    );
    return Container(
      key: LaunchKeys.languageSheet,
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
                      l10n.t('Language'),
                      style: RadioTypography.titleM.copyWith(
                        color: palette.text,
                        fontSize: 24,
                      ),
                    ),
                  ),
                  LineIconButton(
                    key: LaunchKeys.languageSheetClose,
                    icon: RadioGlyph.close,
                    label: l10n.t('Close language picker'),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              for (final AppLanguageOption option in appLanguageOptions)
                _LanguageOptionRow(
                  key: LaunchKeys.languageOption(option.tag),
                  option: option,
                  selected: option.locale == currentLocale,
                  palette: palette,
                  onTap: () {
                    ref
                        .read(appLocaleControllerProvider.notifier)
                        .setLocale(option.locale);
                    Navigator.of(context).maybePop();
                  },
                ),
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: LaunchKeys.languageSheetCancel,
                  onPressed: () => Navigator.of(context).maybePop(),
                  style: TextButton.styleFrom(
                    foregroundColor: palette.muted,
                    minimumSize: const Size(44, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                  child: Text(
                    l10n.t('Cancel'),
                    style: RadioTypography.caption.copyWith(
                      color: palette.muted,
                      decoration: TextDecoration.underline,
                      decorationColor: palette.line,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LanguageOptionRow extends StatelessWidget {
  const _LanguageOptionRow({
    super.key,
    required this.option,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final AppLanguageOption option;
  final bool selected;
  final RadioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: option.nativeName,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 52),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: palette.line.withValues(alpha: 0.55),
                  ),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      option.nativeName,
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
                      size: 18,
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
