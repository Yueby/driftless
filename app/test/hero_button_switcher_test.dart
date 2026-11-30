import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import 'package:driftless/src/ui/widgets.dart';

void main() {
  testWidgets(
    'ScallopedHeroButton survives rapid busy/isRunning flips and unmount + focus',
    (tester) async {
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = previousOnError);

      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      Widget buildApp({
        required bool busy,
        required bool isRunning,
        required bool showDashboard,
      }) {
        return PrismApp(
          liquidGlass: null,
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF007AFF),
              brightness: Brightness.dark,
            ),
          ),
          builder: (context, child) => ViewScope(
            size: const Size(1280, 800),
            isMobile: false,
            child: child!,
          ),
          home: Surface(
            color: const Color(0xFF101218),
            child: Column(
              children: [
                Focus(
                  focusNode: focusNode,
                  child: const SizedBox(width: 16, height: 16),
                ),
                if (showDashboard)
                  Row(
                    children: [
                      IconTheme(
                        data: const IconThemeData(size: 24),
                        child: ScallopedHeroButton(
                          isRunning: isRunning,
                          busy: busy,
                          semanticLabel: 'toggle',
                          onPressed: () {},
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                  )
                else
                  const Text('settings'),
              ],
            ),
          ),
        );
      }

      await tester.pumpWidget(
        buildApp(busy: false, isRunning: false, showDashboard: true),
      );
      await tester.pump(const Duration(milliseconds: 400));

      // Rapidly toggle busy/isRunning multiple times inside the 220ms window.
      await tester.pumpWidget(
        buildApp(busy: true, isRunning: false, showDashboard: true),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpWidget(
        buildApp(busy: false, isRunning: false, showDashboard: true),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpWidget(
        buildApp(busy: true, isRunning: false, showDashboard: true),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpWidget(
        buildApp(busy: false, isRunning: true, showDashboard: true),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpWidget(
        buildApp(busy: true, isRunning: true, showDashboard: true),
      );
      await tester.pump(const Duration(milliseconds: 400));

      // Unmount dashboard (simulating tab switch to Settings).
      await tester.pumpWidget(
        buildApp(busy: false, isRunning: false, showDashboard: false),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // Trigger focus notification on the route's FocusScope.
      focusNode.requestFocus();
      await tester.pump();

      expect(
        errors,
        isEmpty,
        reason: errors.map((e) => e.exceptionAsString()).join('\n---\n'),
      );
    },
  );

  testWidgets(
    'ScallopedHeroButton isolates painting with RepaintBoundary and avoids AnimatedBuilder',
    (tester) async {
      await tester.pumpWidget(
        PrismApp(
          liquidGlass: null,
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF007AFF),
              brightness: Brightness.dark,
            ),
          ),
          builder: (context, child) => ViewScope(
            size: const Size(800, 600),
            isMobile: false,
            child: child!,
          ),
          home: Surface(
            color: const Color(0xFF101218),
            child: Center(
              child: ScallopedHeroButton(
                isRunning: true,
                busy: false,
                semanticLabel: 'stop',
                onPressed: () {},
              ),
            ),
          ),
        ),
      );

      final buttonFinder = find.byType(ScallopedHeroButton);
      expect(
        find.descendant(
          of: buttonFinder,
          matching: find.byType(RepaintBoundary),
        ),
        findsAtLeastNWidgets(2),
      );

      final buttonStack = find
          .descendant(of: buttonFinder, matching: find.byType(Stack))
          .first;
      expect(
        find.descendant(
          of: buttonStack,
          matching: find.byType(AnimatedBuilder),
        ),
        findsNothing,
      );

      // Spinning drives CustomPaint via its repaint Listenable without
      // rebuilding the widget or allocating a new CustomPainter each frame.
      final polygonPaintFinder = find
          .descendant(of: buttonStack, matching: find.byType(CustomPaint))
          .first;
      final initialPainter = tester
          .widget<CustomPaint>(polygonPaintFinder)
          .painter;
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      final afterSpinPainter = tester
          .widget<CustomPaint>(polygonPaintFinder)
          .painter;
      expect(identical(initialPainter, afterSpinPainter), isTrue);
    },
  );

  testWidgets(
    'ScallopedHeroButton stops spinning when idle, disableAnimations, TickerMode disabled, or app hidden',
    (tester) async {
      Widget buildScene({
        required bool isRunning,
        bool disableAnimations = false,
        bool tickerEnabled = true,
      }) {
        return MediaQuery(
          data: MediaQueryData(disableAnimations: disableAnimations),
          child: TickerMode(
            enabled: tickerEnabled,
            child: PrismApp(
              liquidGlass: null,
              theme: ThemeData(
                colorScheme: ColorScheme.fromSeed(
                  seedColor: const Color(0xFF007AFF),
                  brightness: Brightness.dark,
                ),
              ),
              builder: (context, child) => ViewScope(
                size: const Size(800, 600),
                isMobile: false,
                child: child!,
              ),
              home: Surface(
                color: const Color(0xFF101218),
                child: Center(
                  child: ScallopedHeroButton(
                    isRunning: isRunning,
                    busy: false,
                    semanticLabel: 'toggle',
                    onPressed: () {},
                  ),
                ),
              ),
            ),
          ),
        );
      }

      // Idle: no continuous frame scheduling after settle.
      await tester.pumpWidget(buildScene(isRunning: false));
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Active: continuously schedules spin frames.
      await tester.pumpWidget(buildScene(isRunning: true));
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.binding.hasScheduledFrame, isTrue);

      // Reduce motion / disableAnimations: spin stops and settles cleanly.
      await tester.pumpWidget(
        buildScene(isRunning: true, disableAnimations: true),
      );
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Re-enable animations: spin resumes.
      await tester.pumpWidget(buildScene(isRunning: true));
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.binding.hasScheduledFrame, isTrue);

      // TickerMode disabled (offscreen/background tab): spin stops.
      await tester.pumpWidget(
        buildScene(isRunning: true, tickerEnabled: false),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Re-enable TickerMode: spin resumes.
      await tester.pumpWidget(buildScene(isRunning: true, tickerEnabled: true));
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.binding.hasScheduledFrame, isTrue);

      // App hidden (minimized to tray / backgrounded): spin pauses.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.binding.hasScheduledFrame, isFalse);

      // App resumed: spin resumes.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.binding.hasScheduledFrame, isTrue);

      // Back to idle: spin stops and settles cleanly.
      await tester.pumpWidget(buildScene(isRunning: false));
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
    },
  );
}
