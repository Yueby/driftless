import 'package:driftless/src/ui/about_view.dart';
import 'package:driftless/src/ui/l10n.dart';
import 'package:driftless/src/ui/widgets.dart';
import 'package:driftless/src/update/app_version.dart';
import 'package:driftless/src/update/update_controller.dart';
import 'package:driftless/src/update/update_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

class _FakeService extends UpdateService {
  _FakeService(this.result);

  final Future<ReleaseInfo> Function() result;

  @override
  Future<ReleaseInfo> fetchLatest() => result();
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

Widget _wrap(Size size, Widget child) => PrismApp(
  liquidGlass: null,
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
      expect(find.text('尚未检查'), findsOneWidget);
      expect(find.text('下载更新'), findsNothing);

      await controller.check();
      await tester.pump();
      expect(find.text('发现新版本 2.0.0'), findsOneWidget);
      expect(find.text('下载更新'), findsOneWidget);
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
    expect(find.text('开发版 0.0.0-dev'), findsOneWidget);

    await controller.check();
    await tester.pump();
    expect(find.text('检查失败'), findsOneWidget);
    expect(find.text('无法连接 GitHub'), findsOneWidget);
    expect(find.text('检查更新'), findsWidgets);
  });
}
