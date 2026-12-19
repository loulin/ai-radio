import 'dart:math' as math;

import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const Size _phone = Size(393, 852);

double _linear(double channel) => channel <= 0.04045
    ? channel / 12.92
    : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color color) =>
    0.2126 * _linear(color.r) +
    0.7152 * _linear(color.g) +
    0.0722 * _linear(color.b);

double _contrast(Color a, Color b) {
  final double la = _luminance(a);
  final double lb = _luminance(b);
  final double lighter = math.max(la, lb);
  final double darker = math.min(la, lb);
  return (lighter + 0.05) / (darker + 0.05);
}

Widget _host(
  Widget child, {
  RadioSurface surface = RadioSurface.night,
  bool disableAnimations = true,
  bool withScope = true,
}) {
  final Widget content = withScope
      ? RadioSurfaceScope(
          surface: surface,
          child: Scaffold(body: child),
        )
      : Scaffold(body: child);
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildRadioTheme(surface),
    home: MediaQuery(
      data: MediaQueryData(
        size: _phone,
        devicePixelRatio: 1,
        disableAnimations: disableAnimations,
      ),
      child: content,
    ),
  );
}

Future<void> _pumpPhone(
  WidgetTester tester,
  Widget child, {
  RadioSurface surface = RadioSurface.night,
  bool disableAnimations = true,
  bool withScope = true,
}) async {
  await tester.binding.setSurfaceSize(_phone);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    _host(
      child,
      surface: surface,
      disableAnimations: disableAnimations,
      withScope: withScope,
    ),
  );
}

void main() {
  test('both surface palettes clear the contrast floor and share signal', () {
    for (final RadioSurface surface in RadioSurface.values) {
      final RadioPalette p = surface.palette;
      expect(_contrast(p.text, p.base), greaterThanOrEqualTo(7.0));
      expect(_contrast(p.muted, p.base), greaterThanOrEqualTo(4.5));
      expect(_contrast(p.signalInk, p.base), greaterThanOrEqualTo(4.5));
      expect(_contrast(p.danger, p.base), greaterThanOrEqualTo(4.5));
      expect(p.line.a, lessThan(1.0));
    }

    expect(RadioPalette.night.base, const Color(0xFF111B18));
    expect(RadioPalette.paper.base, const Color(0xFFE9DFD2));
    expect(RadioPalette.night.signal, RadioTokens.signal);
    expect(RadioPalette.paper.signal, RadioTokens.signal);
    expect(RadioPalette.night.ivory, RadioTokens.ivory);
    expect(RadioPalette.paper.pine, RadioTokens.pine);

    expect(RadioTypography.displayXl.fontFamily, 'Noto Serif SC');
    expect(RadioTypography.label.fontSize, 11);
    expect(
      RadioTypography.mono.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );
  });

  testWidgets('buildRadioTheme paints the fixed surface colours', (
    WidgetTester tester,
  ) async {
    final ThemeData night = buildRadioTheme(RadioSurface.night);
    final ThemeData paper = buildRadioTheme(RadioSurface.paper);
    expect(night.scaffoldBackgroundColor, RadioPalette.night.base);
    expect(paper.scaffoldBackgroundColor, RadioPalette.paper.base);
    expect(night.brightness, Brightness.dark);
    expect(paper.brightness, Brightness.light);
    expect(paper.textTheme.bodyMedium?.color, RadioPalette.paper.text);
    expect(night.textTheme.labelSmall?.color, RadioPalette.night.muted);

    await _pumpPhone(
      tester,
      Builder(
        builder: (BuildContext context) => ColoredBox(
          color: context.radioPalette.base,
          child: const SizedBox.expand(),
        ),
      ),
      surface: RadioSurface.paper,
    );
    final BuildContext inner = tester.element(find.byType(ColoredBox));
    expect(inner.radioSurface, RadioSurface.paper);
    expect(inner.radioPalette.base, RadioPalette.paper.base);
  });

  testWidgets('buildRadioTheme alone carries the surface role', (
    WidgetTester tester,
  ) async {
    await _pumpPhone(
      tester,
      Builder(
        builder: (BuildContext context) => Text(context.radioSurface.name),
      ),
      surface: RadioSurface.paper,
      withScope: false,
    );
    expect(find.text('paper'), findsOneWidget);
    expect(
      tester.element(find.text('paper')).radioPalette.base,
      RadioPalette.paper.base,
    );
  });

  testWidgets('TextBottomNav marks one selected tab and reports taps', (
    WidgetTester tester,
  ) async {
    int tapped = -1;
    await _pumpPhone(
      tester,
      Align(
        alignment: Alignment.bottomCenter,
        child: TextBottomNav(
          currentIndex: 0,
          onTap: (int index) => tapped = index,
        ),
      ),
    );

    expect(find.text('直播'), findsOneWidget);
    expect(find.text('点歌'), findsOneWidget);
    expect(find.text('歌单'), findsOneWidget);
    expect(find.text('曲库'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('直播')).style!.color,
      RadioPalette.night.text,
    );
    expect(
      tester.widget<Text>(find.text('点歌')).style!.color,
      RadioPalette.night.muted,
    );

    int signalDots() => tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(TextBottomNav),
            matching: find.byType(DecoratedBox),
          ),
        )
        .where((DecoratedBox box) {
          final Decoration decoration = box.decoration;
          return decoration is BoxDecoration &&
              decoration.color == RadioPalette.night.signal;
        })
        .length;

    expect(signalDots(), 1);
    await tester.tap(find.text('歌单'));
    await tester.pump();
    expect(tapped, 2);

    await tester.pumpWidget(
      _host(
        Align(
          alignment: Alignment.bottomCenter,
          child: TextBottomNav(
            currentIndex: 2,
            onTap: (int index) => tapped = index,
          ),
        ),
      ),
    );
    expect(
      tester.widget<Text>(find.text('歌单')).style!.color,
      RadioPalette.night.text,
    );
    expect(
      tester.widget<Text>(find.text('直播')).style!.color,
      RadioPalette.night.muted,
    );
    expect(signalDots(), 1);
  });

  testWidgets('LineIconButton exposes label/semantics and active colour', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    int taps = 0;

    await _pumpPhone(
      tester,
      Center(
        child: LineIconButton(
          icon: RadioGlyph.heart,
          label: '收藏',
          semanticLabel: '收藏曲目',
          showLabel: true,
          isToggle: true,
          onPressed: () => taps++,
        ),
      ),
    );

    expect(find.text('收藏'), findsOneWidget);
    expect(find.bySemanticsLabel('收藏曲目'), findsOneWidget);
    final Size buttonSize = tester.getSize(find.byType(LineIconButton));
    expect(buttonSize.width, greaterThanOrEqualTo(44));
    expect(buttonSize.height, greaterThanOrEqualTo(44));
    final RadioLineIcon mock = tester.widget<RadioLineIcon>(
      find.byType(RadioLineIcon),
    );
    expect(mock.glyph, RadioGlyph.heart);
    expect(mock.color, RadioPalette.night.text);

    await tester.tap(find.bySemanticsLabel('收藏曲目'));
    await tester.pump();
    expect(taps, 1);

    await tester.pumpWidget(
      _host(
        Center(
          child: LineIconButton(
            icon: RadioGlyph.heart,
            label: '收藏',
            semanticLabel: '收藏曲目',
            showLabel: true,
            isToggle: true,
            active: true,
            onPressed: () => taps++,
          ),
        ),
      ),
    );
    expect(
      tester.widget<RadioLineIcon>(find.byType(RadioLineIcon)).color,
      RadioPalette.night.signal,
    );
    handle.dispose();
  });

  testWidgets(
    'PrimaryPillButton is tappable only when enabled and exposes pine',
    (WidgetTester tester) async {
      int taps = 0;
      await _pumpPhone(
        tester,
        Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: PrimaryPillButton(
              label: '请她唱这一首',
              tone: PrimaryPillButtonTone.pine,
              onPressed: () => taps++,
            ),
          ),
        ),
        surface: RadioSurface.paper,
      );

      expect(find.text('请她唱这一首'), findsOneWidget);
      final Material material = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(PrimaryPillButton),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(material.color, RadioTokens.pine);
      expect(tester.getSize(find.byType(PrimaryPillButton)).height, 56);

      await tester.tap(find.text('请她唱这一首'));
      await tester.pump();
      expect(taps, 1);

      await tester.pumpWidget(
        _host(
          Center(
            child: PrimaryPillButton(
              label: '请她唱这一首',
              tone: PrimaryPillButtonTone.pine,
              isLoading: true,
              loadingLabel: '正在交给暖暖…',
              onPressed: () => taps++,
            ),
          ),
          surface: RadioSurface.paper,
        ),
      );
      expect(find.text('正在交给暖暖…'), findsOneWidget);
      await tester.tap(find.byType(PrimaryPillButton));
      await tester.pump();
      expect(taps, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    },
  );

  testWidgets('TrackRow renders pin/play actions and the archived variant', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    final List<String> calls = <String>[];

    await _pumpPhone(
      tester,
      TrackRow(
        title: '雨夜末班车',
        meta: '#104 · 城市民谣 · 2:00 · 播过 3 次 · 随时可播',
        onPin: () => calls.add('pin'),
        onPlay: () => calls.add('play'),
      ),
    );

    expect(find.text('雨夜末班车'), findsOneWidget);
    expect(find.text('#104 · 城市民谣 · 2:00 · 播过 3 次 · 随时可播'), findsOneWidget);
    expect(find.bySemanticsLabel('收藏曲目'), findsOneWidget);
    expect(find.bySemanticsLabel('加入播放队列'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('收藏曲目'));
    await tester.tap(find.bySemanticsLabel('加入播放队列'));
    await tester.pump();
    expect(calls, <String>['pin', 'play']);

    await tester.pumpWidget(
      _host(
        TrackRow(
          title: '雨夜末班车',
          meta: '#104',
          isPinned: true,
          onPin: () => calls.add('pin'),
          onPlay: () => calls.add('play'),
        ),
      ),
    );
    expect(find.bySemanticsLabel('取消收藏'), findsOneWidget);
    final RadioLineIcon pinIcon = tester.widget<RadioLineIcon>(
      find.byWidgetPredicate(
        (Widget widget) =>
            widget is RadioLineIcon && widget.glyph == RadioGlyph.pin,
      ),
    );
    expect(pinIcon.color, RadioPalette.night.signal);

    await tester.pumpWidget(
      _host(
        TrackRow(
          title: '雨夜末班车',
          meta: '#104 · 已归档',
          archived: true,
          onPin: () => calls.add('pin'),
          onPlay: () => calls.add('play'),
          onRegenerate: () => calls.add('regenerate'),
        ),
      ),
    );
    expect(find.text('重新制作'), findsOneWidget);
    expect(find.byType(LineIconButton), findsNothing);
    expect(
      tester.widget<Text>(find.text('雨夜末班车')).style!.color,
      RadioPalette.night.muted,
    );
    await tester.tap(find.text('重新制作'));
    await tester.pump();
    expect(calls.last, 'regenerate');
    handle.dispose();
  });

  testWidgets(
    'SignalDot breathes, shows signal colour and respects reduce motion',
    (WidgetTester tester) async {
      await _pumpPhone(
        tester,
        const Center(child: SignalDot()),
        disableAnimations: false,
      );

      final Container dot = tester.widget<Container>(
        find.descendant(
          of: find.byType(SignalDot),
          matching: find.byType(Container),
        ),
      );
      expect(
        (dot.decoration! as BoxDecoration).color,
        RadioPalette.night.signal,
      );
      final Finder dotOpacity = find.descendant(
        of: find.byType(SignalDot),
        matching: find.byType(Opacity),
      );
      final double first = tester.widget<Opacity>(dotOpacity).opacity;
      await tester.pump(const Duration(milliseconds: 700));
      final double second = tester.widget<Opacity>(dotOpacity).opacity;
      expect(second, greaterThan(first));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _host(const Center(child: SignalDot()), disableAnimations: true),
      );
      expect(
        find.descendant(
          of: find.byType(SignalDot),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );
      await tester.pump(const Duration(seconds: 2));
      expect(
        find.descendant(
          of: find.byType(SignalDot),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'SignalWave carries progress/colours and stills under reduce motion',
    (WidgetTester tester) async {
      await _pumpPhone(
        tester,
        const Center(
          child: SizedBox(
            width: 260,
            child: SignalWave(progress: 0.5, progressColor: Colors.orange),
          ),
        ),
        disableAnimations: true,
      );

      expect(find.byType(ExcludeSemantics), findsWidgets);
      SignalWavePainter readPainter() =>
          tester
                  .widget<CustomPaint>(
                    find.descendant(
                      of: find.byType(SignalWave),
                      matching: find.byType(CustomPaint),
                    ),
                  )
                  .painter!
              as SignalWavePainter;

      expect(readPainter().progress, 0.5);
      expect(readPainter().progressColor, Colors.orange);
      expect(readPainter().animate, isFalse);
      expect(readPainter().phase, 0);
      expect(tester.getSize(find.byType(SignalWave)).height, 54);

      await tester.pumpWidget(
        _host(
          const Center(
            child: SizedBox(width: 260, child: SignalWave(progress: 0.5)),
          ),
          disableAnimations: false,
        ),
      );
      await tester.pump(const Duration(milliseconds: 800));
      final SignalWavePainter moving = readPainter();
      expect(moving.animate, isTrue);
      expect(moving.phase, greaterThan(0));

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('AtmosphereBackdrop scenes build and the scrim stays in 40–65%', (
    WidgetTester tester,
  ) async {
    final List<Widget Function()> scenes = <Widget Function()>[
      () => AtmosphereBackdrop.onAir(
        child: const Center(child: Text('atmosphere')),
      ),
      () => AtmosphereBackdrop.request(
        child: const Center(child: Text('atmosphere')),
      ),
      () => AtmosphereBackdrop.live(
        child: const Center(child: Text('atmosphere')),
      ),
      () => AtmosphereBackdrop.queue(
        child: const Center(child: Text('atmosphere')),
      ),
      () => AtmosphereBackdrop.library(
        child: const Center(child: Text('atmosphere')),
      ),
    ];
    for (final Widget Function() scene in scenes) {
      await _pumpPhone(tester, scene());
      expect(find.text('atmosphere'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await _pumpPhone(
      tester,
      AtmosphereBackdrop(
        surface: RadioSurface.night,
        scrimOpacity: 0.99,
        child: const SizedBox.expand(),
      ),
    );
    final LinearGradient gradient = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((DecoratedBox box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((BoxDecoration decoration) => decoration.gradient)
        .whereType<LinearGradient>()
        .first;
    expect(gradient.colors.length, 3);
    for (final Color color in gradient.colors) {
      expect(color.a, greaterThanOrEqualTo(0.40));
      expect(color.a, lessThanOrEqualTo(0.65));
    }
  });
}
