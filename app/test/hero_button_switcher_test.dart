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
}
