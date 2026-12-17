import 'dart:async';
import 'dart:io';

import 'package:driftless/src/ui/about_view.dart';
import 'package:driftless/src/ui/driftless_logo.dart';
import 'package:driftless/src/ui/l10n.dart';
import 'package:driftless/src/ui/widgets.dart';
import 'package:driftless/src/update/app_version.dart';
import 'package:driftless/src/update/update_controller.dart';
import 'package:driftless/src/update/update_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

class _FakeService extends UpdateService {
  _FakeService(this.result, {this.onDownload});

  final Future<ReleaseInfo> Function() result;
  final Future<File> Function(
    ReleaseAsset asset,
    void Function(int received, int total)? onProgress,
    bool Function()? isCancelled,
  )?
  onDownload;

  @override
  Future<ReleaseInfo> fetchLatest() => result();

  @override
  Future<File> download(
    ReleaseAsset asset,
    Directory directory, {
    void Function(int received, int total)? onProgress,
    bool Function()? isCancelled,
  }) {
    if (onDownload case final handler?) {
      return handler(asset, onProgress, isCancelled);
    }
    return super.download(
      asset,
      directory,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
  }
}

ReleaseInfo _release(String tag) => ReleaseInfo(
  tag: tag,
  version: AppVersion.tryParse(tag)!,
  notes: '- feat: 新增关于页面\n- fix: 修复一个问题',
  pageUrl: 'https://example.test',
  assets: const [
    ReleaseAsset(
      name: 'Driftless-Setup-2.0.0.exe',
      url: 'https://example.test/setup.exe',
      size: 20 * 1024 * 1024,
      sha256: 'abc',
    ),
  ],
);

Widget _wrap(Size size, Widget child, {double textScale = 1.0}) => PrismApp(
  liquidGlass: null,
  textScale: textScale,
  localizationsDelegates: const [
    DriftlessUiLocalizations.delegate,
    DefaultWidgetsLocalizations.delegate,
  ],
  supportedLocales: const [Locale('zh', 'CN')],
  theme: ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF007AFF),
      brightness: Brightness.dark,
    ),
  ),
  builder: (context, inner) =>
      ViewScope(size: size, isMobile: size.width < 680, child: inner!),
  home: Surface(
    color: const Color(0xFF101218),
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: child,
    ),
  ),
);

void main() {
  for (final size in [const Size(1280, 900), const Size(390, 800)]) {
    testWidgets('AboutView shows the version and update flow at ${size.width.toInt()} px', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final controller = UpdateController(
        service: _FakeService(() async => _release('v2.0.0')),
        current: const AppVersion(1, 0, 0),
        platform: UpdatePlatform.windows,
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrap(size, AboutView(updates: controller, onInstallStarted: () {})),
      );
      expect(find.text('Driftless'), findsOneWidget);
      expect(find.text('v1.0.0'), findsOneWidget);
      expect(find.text('检查更新'), findsOneWidget);
      expect(find.text('尚未检查'), findsOneWidget);
      expect(find.text('下载更新'), findsNothing);
      expect(find.byType(TonalButton), findsNothing);
      expect(find.byType(SectionCard), findsNWidgets(2));
      expect(find.byType(KeyValueRow), findsNothing);
      expect(find.textContaining('MIT OR Apache-2.0'), findsNothing);
      expect(find.textContaining('GPL-3.0-only'), findsOneWidget);
      expect(find.textContaining('prism_ui'), findsOneWidget);

      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.text('发现新版本 v2.0.0'), findsOneWidget);
      expect(find.text('可更新'), findsOneWidget);
      expect(find.text('下载更新'), findsOneWidget);
      expect(find.byType(TonalButton), findsOneWidget);
      expect(find.textContaining('新增关于页面'), findsOneWidget);
      expect(find.text('安装包 20.0 MB'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('AboutView marks a development build and reports a failed check', (
    tester,
  ) async {
    final controller = UpdateController(
      service: _FakeService(() async => throw const UpdateException('无法连接 GitHub')),
      platform: UpdatePlatform.windows,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _wrap(
        const Size(1280, 900),
        AboutView(updates: controller, onInstallStarted: () {}),
      ),
    );
    expect(find.text('开发版 v0.0.0-dev'), findsOneWidget);

    await controller.check();
    await tester.pump();
    expect(find.text('检查失败'), findsOneWidget);
    expect(find.text('无法连接 GitHub'), findsOneWidget);
    expect(find.text('点击重新检查更新'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.byType(TonalButton), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AboutView),
        matching: find.byType(Opacity),
      ),
      findsNothing,
    );
  });

  testWidgets(
    'AboutView uses native Driftless components across download stages at 1.35x text scale',
    (tester) async {
      const size = Size(390, 800);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final downloadCompleter = Completer<File>();
      final controller = UpdateController(
        service: _FakeService(
          () async => _release('v2.0.0'),
          onDownload: (asset, onProgress, isCancelled) {
            onProgress?.call(8, 20);
            return downloadCompleter.future;
          },
        ),
        current: const AppVersion(1, 0, 0),
        platform: UpdatePlatform.windows,
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrap(
          size,
          AboutView(updates: controller, onInstallStarted: () {}),
          textScale: 1.35,
        ),
      );

      expect(find.byType(HeroStatusBackdrop), findsOneWidget);
      expect(find.byType(SectionCard), findsNWidgets(2));
      expect(find.byType(DriftlessNavRow), findsNWidgets(4));
      expect(find.byType(KeyValueRow), findsNothing);
      expect(find.byType(TonalButton), findsNothing);
      expect(find.byType(Opacity), findsNothing);

      await controller.check();
      await tester.pump();
      expect(find.byType(TonalButton), findsOneWidget);

      final downloadFuture = controller.download();
      await tester.pump();
      expect(find.text('正在下载 v2.0.0'), findsOneWidget);
      expect(find.text('40%'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('取消下载'), findsOneWidget);
      expect(find.byType(TonalButton), findsNothing);
      expect(find.byType(Opacity), findsNothing);

      downloadCompleter.complete(File('Driftless-Setup-2.0.0.exe'));
      await downloadFuture;
      await tester.pump();
      expect(find.text('已下载 v2.0.0'), findsOneWidget);
      expect(find.text('待安装'), findsOneWidget);
      expect(find.text('立即安装'), findsOneWidget);
      expect(find.byType(TonalButton), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('AboutView shows transparent brand logo without a plate while keeping UI icons neutral', (
    tester,
  ) async {
    final controller = UpdateController(
      service: _FakeService(() async => _release('v2.0.0')),
      current: const AppVersion(1, 0, 0),
      platform: UpdatePlatform.windows,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _wrap(
        const Size(1280, 900),
        AboutView(updates: controller, onInstallStarted: () {}),
      ),
    );

    final ctx = tester.element(find.byType(AboutView));
    final cs = ctx.colorScheme;

    final identityLogoFinder = find.descendant(
      of: find.byType(HeroStatusBackdrop),
      matching: find.byType(DriftlessLogo),
    );
    expect(identityLogoFinder, findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(HeroStatusBackdrop),
        matching: find.byType(GlyphIcon),
      ),
      findsNothing,
    );
    // Ensure the brand logo is rendered directly without a tinted plate behind it.
    final plateAncestors = tester.widgetList<DecoratedBox>(
      find.ancestor(
        of: identityLogoFinder,
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is ShapeDecoration &&
              (w.decoration as ShapeDecoration).color ==
                  SurfaceLevel.block.colorOf(cs),
        ),
      ),
    );
    expect(plateAncestors, isEmpty);

    final navIcons = tester
        .widgetList<GlyphIcon>(
          find.descendant(
            of: find.byType(DriftlessNavRow),
            matching: find.byType(GlyphIcon),
          ),
        )
        .toList();
    // SectionCard headers already carry glyphs, so grouped rows only show
    // trailing chevrons (no duplicated leading icon badges), including the
    // interactive 检查更新 row.
    expect(navIcons, hasLength(4));
    for (final icon in navIcons) {
      expect(icon.glyph, Glyphs.chevronForward);
      expect(icon.color, cs.onSurfaceVariant);
    }

    for (final icon in tester.widgetList<GlyphIcon>(
      find.descendant(
        of: find.byType(InfoHeader),
        matching: find.byType(GlyphIcon),
      ),
    )) {
      expect(icon.color, cs.onSurfaceVariant);
    }
  });
}
