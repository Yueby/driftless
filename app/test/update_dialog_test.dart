import 'dart:async';
import 'dart:io';

import 'package:driftless/src/ui/driftless_logo.dart';
import 'package:driftless/src/ui/l10n.dart';
import 'package:driftless/src/ui/update_dialog.dart';
import 'package:driftless/src/update/app_version.dart';
import 'package:driftless/src/update/update_controller.dart';
import 'package:driftless/src/update/update_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

class _FakeService extends UpdateService {
  _FakeService(this.onFetch, {this.onDownload});

  Future<ReleaseInfo> Function() onFetch;
  Future<File> Function(
    ReleaseAsset asset,
    void Function(int received, int total)? onProgress,
    bool Function()? isCancelled,
  )?
  onDownload;

  int fetchCalls = 0;
  int downloadCalls = 0;

  @override
  Future<ReleaseInfo> fetchLatest() {
    fetchCalls++;
    return onFetch();
  }

  @override
  Future<File> download(
    ReleaseAsset asset,
    Directory directory, {
    void Function(int received, int total)? onProgress,
    bool Function()? isCancelled,
  }) {
    downloadCalls++;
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

class _TestableUpdateController extends UpdateController {
  _TestableUpdateController({
    required super.service,
    super.current,
    super.platform,
    this.onInstall,
  });

  Future<bool> Function()? onInstall;
  int installCalls = 0;
  int cancelCalls = 0;

  @override
  void cancelDownload() {
    cancelCalls++;
    super.cancelDownload();
  }

  @override
  Future<bool> install() async {
    installCalls++;
    if (onInstall case final handler?) {
      return handler();
    }
    return true;
  }
}

ReleaseInfo _release(String tag, {String notes = '- feat: 自动检查更新弹窗\n- fix: 修复若干问题'}) =>
    ReleaseInfo(
      tag: tag,
      version: AppVersion.tryParse(tag)!,
      notes: notes,
      pageUrl: 'https://example.test',
      assets: const [
        ReleaseAsset(
          name: 'Driftless-Setup-2.0.0.exe',
          url: 'https://example.test/setup.exe',
          size: 20 * 1024 * 1024,
          sha256: 'abc',
        ),
        ReleaseAsset(
          name: 'Driftless-2.0.0.apk',
          url: 'https://example.test/app.apk',
          size: 18 * 1024 * 1024,
          sha256: 'def',
        ),
      ],
    );

Widget _hostApp({
  required Size size,
  required Brightness brightness,
  required VoidCallback Function(BuildContext context) opener,
  double textScale = 1.0,
}) {
  return PrismApp(
    liquidGlass: null,
    textScale: textScale,
    localizationsDelegates: const [
      DriftlessUiLocalizations.delegate,
      DefaultWidgetsLocalizations.delegate,
    ],
    supportedLocales: const [Locale('zh', 'CN')],
    themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF007AFF),
        brightness: Brightness.light,
      ),
    ),
    darkTheme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF007AFF),
        brightness: Brightness.dark,
      ),
    ),
    builder: (context, inner) =>
        ViewScope(size: size, isMobile: size.width < 680, child: inner!),
    home: Builder(
      builder: (context) => Surface(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Center(
          child: TextButton(
            onPressed: opener(context),
            child: const Text('OPEN'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  test('isAudioSessionActiveForUpdate matches only active streaming states', () {
    expect(isAudioSessionActiveForUpdate('Sending'), isTrue);
    expect(isAudioSessionActiveForUpdate('Reconnecting'), isTrue);
    expect(isAudioSessionActiveForUpdate('ReceivingStreaming'), isTrue);
    expect(isAudioSessionActiveForUpdate('Idle'), isFalse);
    expect(isAudioSessionActiveForUpdate('ReceivingWaiting'), isFalse);
  });

  for (final config in [
    (size: const Size(360, 800), brightness: Brightness.dark, scale: 1.0),
    (size: const Size(360, 800), brightness: Brightness.light, scale: 1.35),
    (size: const Size(1280, 900), brightness: Brightness.dark, scale: 1.0),
    (size: const Size(1280, 900), brightness: Brightness.light, scale: 1.0),
  ]) {
    testWidgets(
      'UpdateDialog renders cleanly at ${config.size.width.toInt()}px ${config.brightness.name} ${config.scale}x',
      (tester) async {
        tester.view.physicalSize = config.size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final service = _FakeService(() async => _release('v2.0.0'));
        final controller = _TestableUpdateController(
          service: service,
          current: const AppVersion(1, 0, 0),
          platform: UpdatePlatform.windows,
        );
        addTearDown(controller.dispose);
        await controller.check();

        await tester.pumpWidget(
          _hostApp(
            size: config.size,
            brightness: config.brightness,
            textScale: config.scale,
            opener: (context) => () => unawaited(
              showUpdateDialog(
                context: context,
                updates: controller,
                onInstallStarted: () {},
                closeOnInstallStarted: false,
              ),
            ),
          ),
        );

        await tester.tap(find.text('OPEN'));
        await tester.pumpAndSettle();

        expect(find.byType(DriftlessLogo), findsOneWidget);
        expect(find.text('发现新版本 v2.0.0'), findsOneWidget);
        expect(find.text('当前 v1.0.0'), findsOneWidget);
        expect(find.textContaining('自动检查更新弹窗'), findsOneWidget);
        expect(find.text('稍后'), findsOneWidget);
        expect(find.text('立即更新'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('omits release notes section when ReleaseInfo.notes is empty', (
    tester,
  ) async {
    final service = _FakeService(() async => _release('v2.0.0', notes: ''));
    final controller = _TestableUpdateController(
      service: service,
      current: const AppVersion(1, 0, 0),
      platform: UpdatePlatform.windows,
    );
    addTearDown(controller.dispose);
    await controller.check();

    await tester.pumpWidget(
      _hostApp(
        size: const Size(360, 800),
        brightness: Brightness.dark,
        opener: (context) => () => unawaited(
          showUpdateDialog(
            context: context,
            updates: controller,
            onInstallStarted: () {},
            closeOnInstallStarted: false,
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    expect(find.text('发现新版本 v2.0.0'), findsOneWidget);
    expect(find.text('当前 v1.0.0'), findsOneWidget);
    expect(find.text('更新内容'), findsNothing);
    expect(find.text('稍后'), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);
  });

  testWidgets('dismisses via 稍后, Esc key, and scrim tap when available', (
    tester,
  ) async {
    final service = _FakeService(() async => _release('v2.0.0'));
    final controller = _TestableUpdateController(
      service: service,
      current: const AppVersion(1, 0, 0),
      platform: UpdatePlatform.windows,
    );
    addTearDown(controller.dispose);
    await controller.check();

    await tester.pumpWidget(
      _hostApp(
        size: const Size(800, 600),
        brightness: Brightness.dark,
        opener: (context) => () => unawaited(
          showUpdateDialog(
            context: context,
            updates: controller,
            onInstallStarted: () {},
            closeOnInstallStarted: false,
          ),
        ),
      ),
    );

    // 1. Dismiss with 稍后
    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateDialog), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateDialog), findsNothing);

    // 2. Dismiss with Escape key
    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateDialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(UpdateDialog), findsNothing);

    // 3. Dismiss with scrim tap
    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateDialog), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateDialog), findsNothing);
  });

  testWidgets(
    'downloads in-place (determinate & indeterminate), blocks scrim/Esc, and auto-installs on Windows',
    (tester) async {
      final downloadCompleter = Completer<File>();
      void Function(int received, int total)? reportProgress;

      final service = _FakeService(
        () async => _release('v2.0.0'),
        onDownload: (asset, onProgress, isCancelled) {
          reportProgress = onProgress;
          return downloadCompleter.future;
        },
      );
      var quitCalled = false;
      final controller = _TestableUpdateController(
        service: service,
        current: const AppVersion(1, 0, 0),
        platform: UpdatePlatform.windows,
        onInstall: () async => true,
      );
      addTearDown(controller.dispose);
      await controller.check();

      await tester.pumpWidget(
        _hostApp(
          size: const Size(800, 600),
          brightness: Brightness.dark,
          opener: (context) => () => unawaited(
            showUpdateDialog(
              context: context,
              updates: controller,
              onInstallStarted: () => quitCalled = true,
              closeOnInstallStarted: false,
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('立即更新'));
      await tester.pump();

      // Starts at 0% determinate
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('0%'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);

      // Update determinate progress to 40%
      reportProgress?.call(8, 20);
      await tester.pump();
      expect(find.text('40%'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        closeTo(0.4, 0.001),
      );

      // Switch to indeterminate progress (total <= 0)
      reportProgress?.call(10, -1);
      await tester.pump();
      expect(find.text('正在获取…'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        isNull,
      );

      // Scrim tap and Esc do NOT dismiss while downloading
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(UpdateDialog), findsOneWidget);

      // Finish download -> auto-invokes install() and onInstallStarted
      downloadCompleter.complete(File('Driftless-update.exe'));
      await tester.pump();
      await tester.pump();

      expect(controller.installCalls, 1);
      expect(quitCalled, isTrue);
    },
  );

  testWidgets('cancel button calls cancelDownload and returns to available', (
    tester,
  ) async {
    final downloadCompleter = Completer<File>();
    final service = _FakeService(
      () async => _release('v2.0.0'),
      onDownload: (asset, onProgress, isCancelled) => downloadCompleter.future,
    );
    final controller = _TestableUpdateController(
      service: service,
      current: const AppVersion(1, 0, 0),
      platform: UpdatePlatform.windows,
    );
    addTearDown(controller.dispose);
    await controller.check();

    await tester.pumpWidget(
      _hostApp(
        size: const Size(800, 600),
        brightness: Brightness.dark,
        opener: (context) => () => unawaited(
          showUpdateDialog(
            context: context,
            updates: controller,
            onInstallStarted: () {},
            closeOnInstallStarted: false,
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('立即更新'));
    await tester.pump();
    await tester.tap(find.text('取消'));
    await tester.pump();

    expect(controller.cancelCalls, 1);

    downloadCompleter.completeError(const UpdateException('已取消下载。'));
    await tester.pumpAndSettle();

    expect(controller.stage, UpdateStage.available);
    expect(find.text('立即更新'), findsOneWidget);
    expect(find.text('稍后'), findsOneWidget);
  });

  testWidgets(
    'Android permission flow shows hint on false, retries install, and closes dialog on true',
    (tester) async {
      var allowInstall = false;
      final service = _FakeService(
        () async => _release('v2.0.0'),
        onDownload: (asset, onProgress, isCancelled) async {
          onProgress?.call(10, 10);
          return File('Driftless-update.apk');
        },
      );
      var installStartedCalls = 0;
      final controller = _TestableUpdateController(
        service: service,
        current: const AppVersion(1, 0, 0),
        platform: UpdatePlatform.android,
        onInstall: () async => allowInstall,
      );
      addTearDown(controller.dispose);
      await controller.check();

      await tester.pumpWidget(
        _hostApp(
          size: const Size(360, 800),
          brightness: Brightness.dark,
          opener: (context) => () => unawaited(
            showUpdateDialog(
              context: context,
              updates: controller,
              onInstallStarted: () => installStartedCalls++,
              closeOnInstallStarted: true,
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('立即更新'));
      await tester.pumpAndSettle();

      // Auto-install returned false -> dialog stays open with permission hint
      expect(controller.installCalls, 1);
      expect(installStartedCalls, 0);
      expect(find.byType(UpdateDialog), findsOneWidget);
      expect(
        find.text('请先允许 Driftless 安装应用，返回后点「立即安装」'),
        findsOneWidget,
      );
      expect(find.text('立即安装'), findsOneWidget);

      // User grants permission and taps 立即安装 -> succeeds and closes dialog
      allowInstall = true;
      await tester.tap(find.text('立即安装'));
      await tester.pumpAndSettle();

      expect(controller.installCalls, 2);
      expect(installStartedCalls, 1);
      expect(find.byType(UpdateDialog), findsNothing);
    },
  );

  testWidgets(
    'failed stage displays error text and retries download when asset is known or check otherwise',
    (tester) async {
      // Case 1: Download fails while asset is known -> 重试 calls download()
      var failDownload = true;
      final service = _FakeService(
        () async => _release('v2.0.0'),
        onDownload: (asset, onProgress, isCancelled) async {
          if (failDownload) {
            throw const UpdateException('下载中断：网络已断开');
          }
          return File('Driftless-update.exe');
        },
      );
      final controller = _TestableUpdateController(
        service: service,
        current: const AppVersion(1, 0, 0),
        platform: UpdatePlatform.windows,
        onInstall: () async => true,
      );
      addTearDown(controller.dispose);
      await controller.check();

      await tester.pumpWidget(
        _hostApp(
          size: const Size(800, 600),
          brightness: Brightness.dark,
          opener: (context) => () => unawaited(
            showUpdateDialog(
              context: context,
              updates: controller,
              onInstallStarted: () {},
              closeOnInstallStarted: true,
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('立即更新'));
      await tester.pumpAndSettle();

      expect(controller.stage, UpdateStage.failed);
      expect(find.text('下载中断：网络已断开'), findsOneWidget);
      expect(find.text('关闭'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(service.downloadCalls, 1);
      expect(service.fetchCalls, 1);

      failDownload = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();

      expect(service.downloadCalls, 2);
      expect(service.fetchCalls, 1);
      expect(find.byType(UpdateDialog), findsNothing);

      // Case 2: Check failed (no asset known) -> 重试 calls check()
      var failFetch = true;
      final checkService = _FakeService(() async {
        if (failFetch) {
          throw const UpdateException('无法连接 GitHub');
        }
        return _release('v2.0.0');
      });
      final checkController = _TestableUpdateController(
        service: checkService,
        current: const AppVersion(1, 0, 0),
        platform: UpdatePlatform.windows,
      );
      addTearDown(checkController.dispose);
      await checkController.check();
      expect(checkController.stage, UpdateStage.failed);
      expect(checkController.asset, isNull);

      await tester.pumpWidget(
        _hostApp(
          size: const Size(800, 600),
          brightness: Brightness.dark,
          opener: (context) => () => unawaited(
            showUpdateDialog(
              context: context,
              updates: checkController,
              onInstallStarted: () {},
              closeOnInstallStarted: false,
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      expect(find.text('无法连接 GitHub'), findsOneWidget);
      expect(find.text('关闭'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);

      failFetch = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();

      expect(checkService.fetchCalls, 2);
      expect(checkService.downloadCalls, 0);
      expect(checkController.stage, UpdateStage.available);
      expect(find.text('立即更新'), findsOneWidget);
    },
  );
}
