import 'dart:ui' show PointerDeviceKind;

import 'package:driftless/src/ui/driftless_logo.dart';
import 'package:driftless/src/ui/glyphs.dart';
import 'package:driftless/src/ui/l10n.dart';
import 'package:driftless/src/ui/window_title_bar.dart';
import 'package:driftless/src/window/window_controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

const _channel = MethodChannel('com.driftless.app/window');

Widget _buildApp({
  required Widget child,
  WindowControls? controls,
  bool? enabled,
  Brightness brightness = Brightness.dark,
  LiquidGlassQuality? liquidGlass,
  bool wrapInBuilder = true,
}) {
  final theme = ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF007AFF),
      brightness: brightness,
      style: ColorStyle.tinted,
    ),
  );
  return PrismApp(
    themeMode: brightness == Brightness.dark
        ? ThemeMode.dark
        : ThemeMode.light,
    theme: theme,
    darkTheme: theme,
    liquidGlass: liquidGlass,
    localizationsDelegates: const [
      DriftlessUiLocalizations.delegate,
      DefaultWidgetsLocalizations.delegate,
    ],
    supportedLocales: const [Locale('zh', 'CN')],
    builder: wrapInBuilder
        ? (context, navChild) => DriftlessWindowFrame(
            controls: controls,
            enabled: enabled,
            child: ViewScope(
              size: MediaQuery.sizeOf(context),
              isMobile: MediaQuery.sizeOf(context).width < 680,
              child: navChild!,
            ),
          )
        : (context, navChild) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: MediaQuery.sizeOf(context).width < 680,
            child: navChild!,
          ),
    home: wrapInBuilder
        ? child
        : DriftlessWindowFrame(
            controls: controls,
            enabled: enabled,
            child: child,
          ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  List<String> mockWindowChannel({bool initialMaximized = false}) {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      if (call.method == 'isMaximized') {
        return initialMaximized;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(_channel, null);
      _channel.setMethodCallHandler(null);
    });
    return calls;
  }

  Future<void> emitMaximizedChanged(bool maximized) async {
    await messenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(MethodCall('maximizedChanged', maximized)),
      null,
    );
  }

  testWidgets(
    'caption buttons dispatch minimize, toggleMaximize, and close',
    (tester) async {
      final calls = mockWindowChannel();
      final controls = WindowControls.forTesting(isSupported: true);

      await tester.pumpWidget(
        _buildApp(
          controls: controls,
          enabled: true,
          child: const Center(child: Text('Body')),
        ),
      );
      await tester.pumpAndSettle();
      calls.clear();

      await tester.tap(find.byKey(DriftlessWindowFrame.minimizeButtonKey));
      await tester.tap(find.byKey(DriftlessWindowFrame.maximizeButtonKey));
      await tester.tap(find.byKey(DriftlessWindowFrame.closeButtonKey));
      await tester.pumpAndSettle();

      expect(calls, ['minimize', 'toggleMaximize', 'close']);
    },
  );

  testWidgets(
    'drag region starts native drag on pan and toggles maximize on double tap',
    (tester) async {
      final calls = mockWindowChannel();
      final controls = WindowControls.forTesting(isSupported: true);

      await tester.pumpWidget(
        _buildApp(
          controls: controls,
          enabled: true,
          child: const Center(child: Text('Body')),
        ),
      );
      await tester.pumpAndSettle();
      calls.clear();

      final dragFinder = find.byKey(DriftlessWindowFrame.dragRegionKey);
      await tester.drag(dragFinder, const Offset(48, 0));
      await tester.pumpAndSettle();
      expect(calls, ['startDrag']);

      calls.clear();
      final center = tester.getCenter(dragFinder);
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(calls, ['toggleMaximize']);
    },
  );

  testWidgets('maximize button switches glyph and tooltip on maximizedChanged', (
    tester,
  ) async {
    mockWindowChannel(initialMaximized: false);
    final controls = WindowControls.forTesting(isSupported: true);

    await tester.pumpWidget(
      _buildApp(
        controls: controls,
        enabled: true,
        child: const Center(child: Text('Body')),
      ),
    );
    await tester.pumpAndSettle();

    GlyphIcon maximizeGlyph() => tester.widget<GlyphIcon>(
      find.descendant(
        of: find.byKey(DriftlessWindowFrame.maximizeButtonKey),
        matching: find.byType(GlyphIcon),
      ),
    );

    Tooltip maximizeTooltip() => tester.widget<Tooltip>(
      find.descendant(
        of: find.byKey(DriftlessWindowFrame.maximizeButtonKey),
        matching: find.byType(Tooltip),
      ),
    );

    expect(maximizeGlyph().glyph, same(DriftlessGlyphs.windowMaximize));
    expect(maximizeTooltip().message, '最大化');

    await emitMaximizedChanged(true);
    await tester.pump();
    expect(maximizeGlyph().glyph, same(DriftlessGlyphs.windowRestore));
    expect(maximizeTooltip().message, '还原');

    await emitMaximizedChanged(false);
    await tester.pump();
    expect(maximizeGlyph().glyph, same(DriftlessGlyphs.windowMaximize));
    expect(maximizeTooltip().message, '最大化');
  });

  testWidgets(
    'close button hovers with semantic destructive red and white icon, other icons stay neutral',
    (tester) async {
      mockWindowChannel();
      final controls = WindowControls.forTesting(isSupported: true);

      await tester.pumpWidget(
        _buildApp(
          controls: controls,
          enabled: true,
          brightness: Brightness.dark,
          child: const Center(child: Text('Body')),
        ),
      );
      await tester.pumpAndSettle();

      final closeFinder = find.byKey(DriftlessWindowFrame.closeButtonKey);
      final minFinder = find.byKey(DriftlessWindowFrame.minimizeButtonKey);
      final cs = tester.element(closeFinder).colorScheme;

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);

      // Hover minimize button -> neutral overlay fill, neutral icon color.
      await gesture.moveTo(tester.getCenter(minFinder));
      await tester.pumpAndSettle();
      final minBox = tester.widget<AnimatedContainer>(
        find.descendant(
          of: minFinder,
          matching: find.byType(AnimatedContainer),
        ),
      );
      final minIcon = tester.widget<GlyphIcon>(
        find.descendant(of: minFinder, matching: find.byType(GlyphIcon)),
      );
      expect(
        (minBox.decoration as BoxDecoration?)?.color,
        cs.onSurface.withValues(alpha: 0.06),
      );
      expect(minIcon.color, cs.onSurface);

      // Hover close button -> semantic destructive red fill + white icon.
      await gesture.moveTo(tester.getCenter(closeFinder));
      await tester.pumpAndSettle();
      final closeBox = tester.widget<AnimatedContainer>(
        find.descendant(
          of: closeFinder,
          matching: find.byType(AnimatedContainer),
        ),
      );
      final closeIcon = tester.widget<GlyphIcon>(
        find.descendant(of: closeFinder, matching: find.byType(GlyphIcon)),
      );
      expect((closeBox.decoration as BoxDecoration?)?.color, cs.destructive);
      expect(closeIcon.color, Colors.white);
      expect(closeIcon.glyph, same(Glyphs.close));
    },
  );

  testWidgets('narrow window ellipsizes title while keeping all caption buttons', (
    tester,
  ) async {
    mockWindowChannel();
    final controls = WindowControls.forTesting(isSupported: true);

    await tester.binding.setSurfaceSize(const Size(240, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _buildApp(
        controls: controls,
        enabled: true,
        brightness: Brightness.light,
        child: const Center(child: Text('Narrow Body')),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byKey(DriftlessWindowFrame.dragRegionKey),
        matching: find.byType(DriftlessLogo),
      ),
      findsOneWidget,
    );
    expect(find.text('Driftless'), findsOneWidget);
    expect(find.byKey(DriftlessWindowFrame.minimizeButtonKey), findsOneWidget);
    expect(find.byKey(DriftlessWindowFrame.maximizeButtonKey), findsOneWidget);
    expect(find.byKey(DriftlessWindowFrame.closeButtonKey), findsOneWidget);

    for (final key in [
      DriftlessWindowFrame.minimizeButtonKey,
      DriftlessWindowFrame.maximizeButtonKey,
      DriftlessWindowFrame.closeButtonKey,
    ]) {
      expect(
        tester.getSize(find.byKey(key)).width,
        DriftlessWindowFrame.captionButtonWidth,
      );
    }
  });

  testWidgets('returns child without a title bar when unsupported', (
    tester,
  ) async {
    expect(WindowControls.isSupported, isFalse);

    await tester.pumpWidget(
      _buildApp(child: const Center(child: Text('Plain Body'))),
    );
    await tester.pumpAndSettle();

    expect(find.text('Plain Body'), findsOneWidget);
    expect(find.byKey(DriftlessWindowFrame.dragRegionKey), findsNothing);
    expect(find.byKey(DriftlessWindowFrame.minimizeButtonKey), findsNothing);
    expect(find.byKey(DriftlessWindowFrame.maximizeButtonKey), findsNothing);
    expect(find.byKey(DriftlessWindowFrame.closeButtonKey), findsNothing);
  });
}
