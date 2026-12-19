import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/radio_api_exception.dart';
import '../../core/models/models.dart';
import '../../core/room/room.dart';
import '../../design_system/design_system.dart';

const List<({double db, String label})> _duckingOptions =
    <({double db, String label})>[
      (db: -6, label: '轻度 -6dB'),
      (db: -14, label: '标准 -14dB'),
      (db: -24, label: '深度 -24dB'),
    ];

const List<({String? value, String label})> _voiceOptions =
    <({String? value, String label})>[
      (value: null, label: '默认（暖暖）'),
      (value: '暖暖', label: '暖暖'),
      (value: '奈芙尔', label: '奈芙尔'),
      (value: '沐夏', label: '沐夏'),
      (value: '御姐', label: '御姐'),
      (value: '温柔男声', label: '温柔男声'),
      (value: '大叔', label: '大叔'),
    ];

const List<int> _sleepMinutesOptions = <int>[0, 15, 30, 60];

/// Opens the private-room soundstage control sheet.
Future<void> showPrivateSoundstageSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext context) => const PrivateSoundstageSheet(),
  );
}

class PrivateSoundstageSheet extends ConsumerStatefulWidget {
  const PrivateSoundstageSheet({super.key});

  @override
  ConsumerState<PrivateSoundstageSheet> createState() =>
      _PrivateSoundstageSheetState();
}

class _PrivateSoundstageSheetState
    extends ConsumerState<PrivateSoundstageSheet> {
  RoomSettingsDto? _localSettings;
  Timer? _debounceTimer;
  Timer? _countdownTimer;
  String? _error;

  @override
  void initState() {
    super.initState();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _countdownTimer?.cancel();
    super.dispose();
  }

  RoomSettingsDto _effectiveSettings(RoomSnapshotDto? snapshot) {
    return _localSettings ?? snapshot?.settings ?? RoomSettingsDto.defaults;
  }

  void _applyPatch(RoomSettingsPatch patch, {bool debounce = false}) {
    final current = _effectiveSettings(ref.read(roomSnapshotProvider));
    DateTime? nextSleep = current.sleepTimerEndsAt;
    bool clearSleep = false;
    if (patch.sleepTimerMinutes != null) {
      if (patch.sleepTimerMinutes! <= 0) {
        clearSleep = true;
      } else {
        nextSleep = DateTime.now().toUtc().add(
          Duration(minutes: patch.sleepTimerMinutes!),
        );
      }
    }
    setState(() {
      _error = null;
      _localSettings = current.copyWith(
        musicVolume: patch.musicVolume,
        djVolume: patch.djVolume,
        duckingDb: patch.duckingDb,
        ambientSound: patch.ambientSound,
        ambientVolume: patch.ambientVolume,
        djVoice: patch.djVoice,
        clearDjVoice: patch.clearDjVoice,
        personaPreset: patch.personaPreset,
        sleepTimerEndsAt: nextSleep,
        clearSleepTimer: clearSleep,
      );
    });

    Future<void> send() async {
      try {
        final updated = await ref
            .read(roomControllerProvider.notifier)
            .updateSettings(patch);
        if (!mounted) return;
        setState(() {
          _localSettings = updated.settings ?? _localSettings;
        });
      } on RadioApiException catch (err) {
        if (!mounted) return;
        setState(() => _error = err.userMessage);
      } catch (_) {
        if (!mounted) return;
        setState(() => _error = kRadioUnknownErrorMessage);
      }
    }

    if (debounce) {
      _debounceTimer?.cancel();
      _debounceTimer = Timer(const Duration(milliseconds: 160), () {
        unawaited(send());
      });
    } else {
      unawaited(send());
    }
  }

  String? _formatRemaining(DateTime? endsAt) {
    if (endsAt == null) return null;
    final diff = endsAt.toUtc().difference(DateTime.now().toUtc());
    if (diff <= Duration.zero) return null;
    final mins = diff.inMinutes;
    final secs = diff.inSeconds % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(roomSnapshotProvider);
    final settings = _effectiveSettings(snapshot);
    const palette = RadioPalette.night;
    final remaining = _formatRemaining(settings.sleepTimerEndsAt);

    return RadioSurfaceScope(
      surface: RadioSurface.night,
      child: Container(
        decoration: BoxDecoration(
          color: palette.base,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(
            top: BorderSide(color: palette.line, width: RadioStroke.hairline),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const RadioEyebrow('PRIVATE SOUNDSTAGE'),
                          const SizedBox(height: 4),
                          Text(
                            '私人声场控制台',
                            style: RadioTypography.titleM.copyWith(
                              color: palette.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '支持连麦语音直控',
                      style: RadioTypography.caption.copyWith(
                        color: palette.muted,
                      ),
                    ),
                  ],
                ),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(
                    _error!,
                    style: RadioTypography.caption.copyWith(
                      color: palette.danger,
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                _SliderRow(
                  label: '背景音乐音量',
                  value: settings.musicVolume,
                  onChanged: (double v) =>
                      _applyPatch(RoomSettingsPatch(musicVolume: v), debounce: true),
                ),
                const SizedBox(height: 12),
                _SliderRow(
                  label: '主播人声音量',
                  value: settings.djVolume,
                  onChanged: (double v) =>
                      _applyPatch(RoomSettingsPatch(djVolume: v), debounce: true),
                ),
                const SizedBox(height: 16),
                _SectionLabel('说话时音乐压低'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _duckingOptions.map((opt) {
                    final active = settings.duckingDb.round() == opt.db.round();
                    return _OptionChip(
                      label: opt.label,
                      active: active,
                      onTap: () =>
                          _applyPatch(RoomSettingsPatch(duckingDb: opt.db)),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                _SectionLabel('环境底噪预设'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: AmbientSoundPreset.values.map((preset) {
                    return _OptionChip(
                      label: preset.label,
                      active: settings.ambientSound == preset,
                      onTap: () => _applyPatch(
                        RoomSettingsPatch(ambientSound: preset),
                      ),
                    );
                  }).toList(),
                ),
                if (settings.ambientSound != AmbientSoundPreset.none) ...<Widget>[
                  const SizedBox(height: 10),
                  _SliderRow(
                    label: '环境底噪音效音量',
                    value: settings.ambientVolume,
                    onChanged: (double v) => _applyPatch(
                      RoomSettingsPatch(ambientVolume: v),
                      debounce: true,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                _SectionLabel('主播陪伴风格'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: PersonaPreset.values.map((preset) {
                    return _OptionChip(
                      label: preset.label,
                      active: settings.personaPreset == preset,
                      onTap: () => _applyPatch(
                        RoomSettingsPatch(personaPreset: preset),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                _SectionLabel('主播音色'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _voiceOptions.map((opt) {
                    final active = settings.djVoice == opt.value;
                    return _OptionChip(
                      label: opt.label,
                      active: active,
                      onTap: () => _applyPatch(
                        opt.value == null
                            ? const RoomSettingsPatch(clearDjVoice: true)
                            : RoomSettingsPatch(djVoice: opt.value),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    const Expanded(child: _SectionLabel('睡眠定时')),
                    if (remaining != null)
                      Text(
                        '剩余 $remaining 后暂停',
                        style: RadioTypography.caption.copyWith(
                          color: palette.signalInk,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _sleepMinutesOptions.map((mins) {
                    final active = mins == 0 && remaining == null;
                    return _OptionChip(
                      label: mins == 0 ? '关闭' : '$mins 分钟',
                      active: active,
                      onTap: () => _applyPatch(
                        RoomSettingsPatch(sleepTimerMinutes: mins),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.radioPalette;
    return Text(
      text,
      style: RadioTypography.caption.copyWith(color: palette.muted),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.radioPalette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              label,
              style: RadioTypography.bodySmall.copyWith(color: palette.text),
            ),
            Text(
              '${(value * 100).round()}%',
              style: RadioTypography.mono.copyWith(color: palette.signalInk),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: palette.signalInk,
            inactiveTrackColor: palette.line,
            thumbColor: palette.text,
            overlayColor: palette.signalInk.withValues(alpha: 0.16),
            trackHeight: 2,
          ),
          child: Slider(
            value: value.clamp(0.0, 1.0),
            min: 0,
            max: 1,
            divisions: 20,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

class _OptionChip extends StatelessWidget {
  const _OptionChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.radioPalette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(RadioRadii.circle),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(RadioRadii.circle),
          color: active
              ? palette.signalInk.withValues(alpha: 0.18)
              : Colors.transparent,
          border: Border.all(
            color: active ? palette.signalInk : palette.line,
            width: RadioStroke.hairline,
          ),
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
