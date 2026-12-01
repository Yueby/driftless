import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:driftless/src/ui/driftless_logo.dart';
import 'package:driftless/src/ui/l10n.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

Widget _wrapWithTheme({
  required Brightness brightness,
  required Widget child,
}) {
  final theme = ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF007AFF),
      brightness: brightness,
      style: ColorStyle.tinted,
    ),
  );
  return PrismApp(
    themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
    theme: theme,
    darkTheme: theme,
    localizationsDelegates: const [
      DriftlessUiLocalizations.delegate,
      DefaultWidgetsLocalizations.delegate,
    ],
    supportedLocales: const [Locale('zh', 'CN')],
    home: Center(child: child),
  );
}

Future<Color> _samplePaintedPixel(
  CustomPainter painter, {
  required int size,
  required int x,
  required int y,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  painter.paint(canvas, Size(size.toDouble(), size.toDouble()));
  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  final ByteData? data = await image.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  );
  image.dispose();
  picture.dispose();
  final offset = (y * size + x) * 4;
  final r = data!.getUint8(offset);
  final g = data.getUint8(offset + 1);
  final b = data.getUint8(offset + 2);
  final a = data.getUint8(offset + 3);
  return Color.fromARGB(a, r, g, b);
}

void main() {
  testWidgets(
    'paints Concept S faceted D geometry with single dual-surface blue palette',
    (tester) async {
      await tester.pumpWidget(
        _wrapWithTheme(
          brightness: Brightness.dark,
          child: const DriftlessLogo(size: 128),
        ),
      );
      await tester.pumpAndSettle();

      final darkPainter = tester
          .widget<CustomPaint>(
            find.descendant(
              of: find.byType(DriftlessLogo),
              matching: find.byType(CustomPaint),
            ),
          )
          .painter!;

      await tester.pumpWidget(
        _wrapWithTheme(
          brightness: Brightness.light,
          child: const DriftlessLogo(size: 128),
        ),
      );
      await tester.pumpAndSettle();

      final lightPainter = tester
          .widget<CustomPaint>(
            find.descendant(
              of: find.byType(DriftlessLogo),
              matching: find.byType(CustomPaint),
            ),
          )
          .painter!;

      // Single dual-surface palette never needs repaint across theme changes.
      expect(darkPainter.shouldRepaint(lightPainter), isFalse);
      expect(lightPainter.shouldRepaint(darkPainter), isFalse);

      // 128x128 canvas maps 1024 master grid at 1/8 scale:
      //   Stem      : x = 15.6..39.3, y = 12.3..115.8  -> sample (27, 64)
      //   Gap       : x = 39.3..49.4                   -> sample (44, 64)
      //   Shell top : x = 49.4..79.2, y = 12.3..35.3   -> sample (60, 24)
      //   Shell rt  : x = 89.3..112.4, y = 55..73      -> sample (100, 64)
      //   Cavity    : interior hollow of D             -> sample (68, 64)
      //   Chamfer   : cut outside top-right 45-deg     -> sample (108, 18)
      final samples = await tester.runAsync(() async {
        return (
          darkStem: await _samplePaintedPixel(
            darkPainter,
            size: 128,
            x: 27,
            y: 64,
          ),
          lightStem: await _samplePaintedPixel(
            lightPainter,
            size: 128,
            x: 27,
            y: 64,
          ),
          gap: await _samplePaintedPixel(darkPainter, size: 128, x: 44, y: 64),
          shellTop: await _samplePaintedPixel(
            darkPainter,
            size: 128,
            x: 60,
            y: 24,
          ),
          shellRight: await _samplePaintedPixel(
            darkPainter,
            size: 128,
            x: 100,
            y: 64,
          ),
          lightShellRight: await _samplePaintedPixel(
            lightPainter,
            size: 128,
            x: 100,
            y: 64,
          ),
          cavity: await _samplePaintedPixel(
            darkPainter,
            size: 128,
            x: 68,
            y: 64,
          ),
          chamferCut: await _samplePaintedPixel(
            darkPainter,
            size: 128,
            x: 108,
            y: 18,
          ),
        );
      });

      final s = samples!;

      // Transparent negative space: vertical gap, interior cavity, and 45-deg chamfer cut.
      expect(s.gap.a, equals(0.0));
      expect(s.cavity.a, equals(0.0));
      expect(s.chamferCut.a, equals(0.0));

      // Identical fills across dark and light themes.
      expect(s.darkStem, equals(s.lightStem));
      expect(s.shellRight, equals(s.lightShellRight));

      // Stem: Indigo Cobalt (#4B6EE0 -> #4162CE midpoint ~#4668D7).
      expect(s.darkStem.a, equals(1.0));
      expect(s.darkStem.b, greaterThan(0.78));
      expect(s.darkStem.r, greaterThan(0.22));
      expect(s.darkStem.r, lessThan(0.35));

      // Shell: Arctic Cerulean (#229CD6 -> #197FBA) — brighter green-cyan channel, lower red than stem.
      expect(s.shellRight.a, equals(1.0));
      expect(s.shellRight.g, greaterThan(s.darkStem.g));
      expect(s.shellRight.r, lessThan(s.darkStem.r));
      expect(s.shellRight.b, greaterThan(0.72));

      // Vertical gradient moves darker from top to middle of the shell.
      expect(s.shellTop.g, greaterThan(s.shellRight.g));
    },
  );

  testWidgets('renders cleanly at title bar (18) and about (52) sizes', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapWithTheme(
        brightness: Brightness.dark,
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [DriftlessLogo(size: 18), DriftlessLogo(size: 52)],
        ),
      ),
    );
    await tester.pumpAndSettle();

    final boxes = tester
        .widgetList<SizedBox>(
          find.descendant(
            of: find.byType(DriftlessLogo),
            matching: find.byType(SizedBox),
          ),
        )
        .toList();
    expect(boxes.map((b) => (b.width, b.height)), [
      (18.0, 18.0),
      (52.0, 52.0),
    ]);
  });
}
