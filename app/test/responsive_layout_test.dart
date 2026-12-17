import 'package:driftless/src/rust/api.dart';
import 'package:driftless/src/ui/about_view.dart';
import 'package:driftless/src/ui/appearance_state.dart';
import 'package:driftless/src/ui/appearance_view.dart';
import 'package:driftless/src/ui/dashboard_view.dart';
import 'package:driftless/src/ui/device_merge.dart';
import 'package:driftless/src/ui/diagnostics_view.dart';
import 'package:driftless/src/ui/firewall_card.dart';
import 'package:driftless/src/ui/glyphs.dart';
import 'package:driftless/src/ui/l10n.dart';
import 'package:driftless/src/ui/role_switch_bar.dart';
import 'package:driftless/src/ui/settings_view.dart';
import 'package:driftless/src/ui/trusted_peers_view.dart';
import 'package:driftless/src/ui/widgets.dart';
import 'package:driftless/src/update/app_version.dart';
import 'package:driftless/src/update/update_controller.dart';
import 'package:driftless/src/update/update_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

FfiEngineSnapshot _snapshot({
  String state = 'Sending',
  String platform = 'windows',
  String transportMode = 'udp',
  List<String> usbReverseReady = const [],
  String? usbReverseError,
}) => FfiEngineSnapshot(
  instanceId: BigInt.one,
  state: state,
  platform: platform,
  usbReverseReady: usbReverseReady,
  usbReverseError: usbReverseError,
  packetsReceived: BigInt.from(4200),
  packetsLost: BigInt.from(2),
  outOfOrder: BigInt.zero,
  jitterP50Ms: 0.4,
  jitterP99Ms: 0.8,
  jitterMaxMs: 1.5,
  maxGapMs: 2.0,
  reconnectAttempt: 0,
  playbackMuted: false,
  role: platform == 'android' ? 'receiver' : 'sender',
  peerAddr: '192.168.31.168:19480',
  transportMode: transportMode,
  captureMode: 'process_loopback',
  srcSampleRate: 48000,
  dstSampleRate: 48000,
  channels: 2,
  wireFormat: 'f32',
  formatGen: 1,
  targetBufferMs: 24,
  bufferLevelMs: 16,
  driftPpm: -1.5,
  rttMs: 2.2,
  outputLatencyMs: 8.5,
  estimatedE2ELatencyMs: 22.0,
  latWireMs: 1.8,
  latJitterBufferMs: 10.2,
  latSinkQueueMs: 3.0,
  latResamplerMs: 1.2,
  latOutputMs: 4.5,
  latSenderMs: 1.3,
  underruns: BigInt.zero,
  overruns: BigInt.zero,
  packetsSent: BigInt.from(9600),
  rmsDbfs: -18.5,
  peakDbfs: -6.0,
  aaudioSharingMode: 'Exclusive',
  aaudioBurstFrames: 96,
  audioPriorityDenied: false,
  encrypted: true,
  sasCode: '123-456',
  peerName: 'Xiaomi Pad',
  localDeviceName: 'Studio PC',
  localFingerprint: 'AB12-CD34',
  adaptiveJitterEnabled: true,
  multiDevicePolicy: 'reject_busy',
  adaptiveTargetMs: 24,
  screenOff: false,
  redundancyMode: 'auto',
  redundancyActive: true,
  redundancyRecovered: BigInt.zero,
  qosActive: true,
  audioRouteName: '扬声器',
  isBluetoothRoute: false,
);

class _IdleUpdateService extends UpdateService {
  @override
  Future<ReleaseInfo> fetchLatest() =>
      Future<ReleaseInfo>.error(const UpdateException('offline'));
}

const _backButtonKey = ValueKey('test_app_bar_back');
const _refreshButtonKey = ValueKey('test_app_bar_refresh');
const _backButtonTooltip = '返回设置';
const _refreshButtonTooltip = '刷新网络与附近设备';

Rect _appBarTitleRect(WidgetTester tester, String title) => tester.getRect(
  find.descendant(of: find.byType(AppBar), matching: find.text(title)),
);

Rect _appBarBackRect(WidgetTester tester) => tester.getRect(
  find.descendant(of: find.byType(AppBar), matching: find.byKey(_backButtonKey)),
);

Rect _appBarRefreshRect(WidgetTester tester) => tester.getRect(
  find.descendant(
    of: find.byType(AppBar),
    matching: find.byKey(_refreshButtonKey),
  ),
);

Widget _buildAppShell({
  required Size size,
  required String title,
  required double? maxWidth,
  required Widget child,
  required ValueNotifier<int> barNotifier,
  required ValueNotifier<bool> loadingNotifier,
  bool hasBackButton = false,
  VoidCallback? onBack,
  bool showRefresh = false,
  VoidCallback? onRefresh,
  double textScale = 1.0,
}) {
  final isMobile = size.width < 680;
  final destinations = const [
    (glyph: DriftlessGlyphs.dashboard, label: '仪表盘'),
    (glyph: DriftlessGlyphs.settings, label: '设置'),
  ];

  final scaffold = PrismScaffold(
    bar: ScaffoldBar(
      isCompact: false,
      backgroundColor: Colors.transparent,
      listenable: barNotifier,
      loading: loadingNotifier,
      builder: (context) => AdaptivePageAppBar(
        isMobile: isMobile,
        title: title,
        maxWidth: maxWidth,
        leading: hasBackButton
            ? Center(
                child: TonalButtonTheme(
                  size: TonalButtonSize.bar,
                  child: ElasticPress(
                    child: IconButton(
                      key: _backButtonKey,
                      tooltip: _backButtonTooltip,
                      onPressed: onBack ?? () {},
                      icon: const GlyphIcon(DriftlessGlyphs.back, size: 20),
                    ),
                  ),
                ),
              )
            : null,
        actions: showRefresh
            ? [
                TonalButtonTheme(
                  size: TonalButtonSize.bar,
                  child: ElasticPress(
                    child: IconButton(
                      key: _refreshButtonKey,
                      tooltip: _refreshButtonTooltip,
                      onPressed: onRefresh ?? () {},
                      icon: const GlyphIcon(
                        DriftlessGlyphs.refresh,
                        size: 20,
                        fill: 0,
                      ),
                    ),
                  ),
                ),
              ]
            : const [],
      ),
    ),
    foot: isMobile
        ? NavigationDock(
            destinations: [
              for (final d in destinations)
                NavigationDockDestination(glyph: d.glyph, label: d.label),
            ],
            selectedIndex: 0,
            onSelected: (_) {},
          )
        : null,
    footInset: isMobile ? 76 : 0,
    body: Builder(
      builder: (bodyContext) => AdaptivePageScrollView(
        isMobile: isMobile,
        maxWidth: maxWidth,
        child: child,
      ),
    ),
  );

  final Widget shell = isMobile
      ? scaffold
      : Surface(
          color: const Color(0xFF101218),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NavigationSidebar(
                destinations: [
                  for (final d in destinations)
                    SidebarDestination(glyph: d.glyph, label: d.label),
                ],
                selectedIndex: 0,
                expanded: true,
                onSelected: (_) {},
                onToggle: () {},
              ),
              Expanded(child: scaffold),
            ],
          ),
        );

  return PrismApp(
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
        ViewScope(size: size, isMobile: isMobile, child: inner!),
    home: shell,
  );
}

DashboardView _buildDashboard(TextEditingController portCtrl) {
  const receivers = [
    FfiDiscoveredReceiver(
      fullname: 'Pad._driftless._tcp.local.',
      name: 'Xiaomi Pad',
      host: '192.168.31.168',
      port: 19480,
      fingerprint: '1122-3344',
      pubkeyB64: 'pk-pad',
      trusted: true,
    ),
    FfiDiscoveredReceiver(
      fullname: 'Phone._driftless._tcp.local.',
      name: 'Pixel 9 Pro',
      host: '192.168.31.169',
      port: 19480,
      fingerprint: '5566-7788',
      pubkeyB64: 'pk-phone',
      trusted: true,
    ),
    FfiDiscoveredReceiver(
      fullname: 'Tablet._driftless._tcp.local.',
      name: 'Galaxy Tab',
      host: '192.168.31.170',
      port: 19480,
      fingerprint: '99AA-BBCC',
      pubkeyB64: 'pk-tab',
      trusted: false,
    ),
  ];
  return DashboardView(
    role: 'send',
    isAndroid: false,
    snapshot: _snapshot(),
    localIps: const ['192.168.31.10'],
    latencyHistory: List<double>.filled(36, 20),
    latencyRevision: 1,
    levelHistory: List<double>.filled(36, 42),
    levelRevision: 1,
    receiverPortController: portCtrl,
    targetBufferMs: 24,
    adaptiveJitterEnabled: true,
    isReceiverRunning: false,
    lastTarget: const Lan(
      host: '192.168.31.168',
      port: 19480,
      pubkeyB64: 'pk-pad',
      name: 'Xiaomi Pad',
    ),
    discoveryOrder: const {},
    lastTrustedHosts: const {},
    captureMode: 'process_loopback',
    redundancyMode: 'auto',
    isSenderRunning: true,
    discoveredReceivers: receivers,
    usbDevices: const [],
    activeUsbSerial: null,
    usbDeviceNames: const {},
    trustedPeers: const [],
    preferredPeerPubkey: 'pk-pad',
    busy: false,
    busyStarting: false,
    cancellingPair: false,
    onBufferPresetChanged: (_) {},
    onAdaptiveJitterChanged: (_) {},
    onToggleReceiver: () {},
    onSelectDevice: (_, _) {},
    onRefreshDiscovery: () {},
    onToggleSender: () {},
  );
}

SettingsView _buildSettings(
  TextEditingController nameCtrl,
  TextEditingController portCtrl, {
  bool isAndroid = false,
}) {
  final peer = FfiTrustedPeer(
    pubkeyB64: 'pk-pad',
    fingerprint: '1122-3344',
    name: 'Xiaomi Pad',
    pairedAtEpochSecs: BigInt.zero,
    lastSeenEpochSecs: BigInt.zero,
  );
  return SettingsView(
    isAndroid: isAndroid,
    snapshot: _snapshot(
      state: 'Idle',
      platform: isAndroid ? 'android' : 'windows',
    ),
    busy: false,
    isReceiverRunning: false,
    isSenderRunning: false,
    defaultRole: '',
    autoEnterRole: true,
    autoReconnect: true,
    muteLocalOnStream: true,
    closeToTray: true,
    launchAtStartup: false,
    pauseOnNoisy: true,
    multiDevicePolicy: 'reject_busy',
    deviceNameController: nameCtrl,
    trustedPeers: [peer],
    discoveredReceivers: const [],
    receiverPortController: portCtrl,
    targetBufferMs: 24,
    adaptiveJitterEnabled: true,
    receiverTryExclusive: false,
    captureMode: isAndroid ? 'android_playback' : 'process_loopback',
    sampleFormat: 'f32',
    redundancyMode: 'auto',
    endpoints: const [],
    selectedDeviceId: null,
    loadingEndpoints: false,
    appearanceSummary: '深色 · 天蓝 · 标准玻璃',
    onDefaultRoleChanged: (_) {},
    onAutoEnterRoleChanged: (_) {},
    onAutoReconnectChanged: (_) {},
    onMuteLocalOnStreamChanged: (_) {},
    onCloseToTrayChanged: (_) {},
    onLaunchAtStartupChanged: (_) {},
    onPauseOnNoisyChanged: (_) {},
    onMultiDevicePolicyChanged: (_) {},
    onSaveDeviceName: () {},
    onOpenTrustedPeers: () {},
    onReceiverPortChanged: (_) {},
    onBufferPresetChanged: (_) {},
    onAdaptiveJitterChanged: (_) {},
    onTryExclusiveChanged: (_) {},
    onCaptureModeChanged: (_) {},
    onDeviceChanged: (_) {},
    onRefreshEndpoints: () {},
    onSampleFormatChanged: (_) {},
    onRedundancyModeChanged: (_) {},
    onOpenAppearance: () {},
    onOpenDiagnostics: () {},
    aboutSummary: 'v1.0.0',
    onOpenAbout: () {},
  );
}

void main() {
  testWidgets(
    'Dashboard adapts across 390, 900, 1280, 1920, 2560, 3840 and spans full width on wide screens',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      final barNotifier = ValueNotifier<int>(0);
      final loadingNotifier = ValueNotifier<bool>(false);
      addTearDown(() {
        portCtrl.dispose();
        barNotifier.dispose();
        loadingNotifier.dispose();
        tester.binding.setSurfaceSize(null);
      });

      Future<void> pumpAt(Size size) async {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          _buildAppShell(
            size: size,
            title: '仪表盘',
            maxWidth: null,
            showRefresh: true,
            barNotifier: barNotifier,
            loadingNotifier: loadingNotifier,
            child: _buildDashboard(portCtrl),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);
      }

      Rect cardRectForTitle(String label) => tester.getRect(
        find
            .ancestor(of: find.text(label), matching: find.byType(SectionCard))
            .first,
      );

      // 390: mobile single column
      await pumpAt(const Size(390, 844));
      final hero390 = tester.getRect(find.byType(HeroStatusBackdrop));
      final spark390 = tester.getRect(find.byType(SparklineCard).first);
      final devices390 = cardRectForTitle('附近设备');
      final telemetry390 = cardRectForTitle('链路遥测');
      expect(spark390.top, greaterThanOrEqualTo(hero390.bottom));
      expect(telemetry390.top, greaterThanOrEqualTo(devices390.bottom));
      expect(devices390.right, greaterThanOrEqualTo(390 * 0.90));

      // 900: compact desktop, no overflow
      await pumpAt(const Size(900, 760));
      expect(
        cardRectForTitle('链路遥测').top,
        greaterThanOrEqualTo(cardRectForTitle('附近设备').bottom),
      );

      // 1280: top row in 1 row, lower section splits cleanly side-by-side (splitLower >= 960)
      await pumpAt(const Size(1280, 800));
      final hero1280 = tester.getRect(find.byType(HeroStatusBackdrop));
      final spark1280 = tester.getRect(find.byType(SparklineCard).last);
      final devices1280 = cardRectForTitle('附近设备');
      final telemetry1280 = cardRectForTitle('链路遥测');
      expect(hero1280.top, closeTo(84.0, 0.5));
      expect(spark1280.top, closeTo(hero1280.top, 0.5));
      expect(devices1280.top, closeTo(telemetry1280.top, 0.5));
      expect(telemetry1280.left, greaterThan(devices1280.right));
      expect(spark1280.right, greaterThanOrEqualTo(1280 * 0.85));

      // 1920: full-width grid, Devices & Telemetry side-by-side, top clearance preserved
      await pumpAt(const Size(1920, 1080));
      final scaffold1920 = tester.getRect(find.byType(PrismScaffold));
      final title1920 = _appBarTitleRect(tester, '仪表盘');
      final hero1920 = tester.getRect(find.byType(HeroStatusBackdrop));
      final spark1920 = tester.getRect(find.byType(SparklineCard).last);
      final devices1920 = cardRectForTitle('附近设备');
      final telemetry1920 = cardRectForTitle('链路遥测');
      expect(title1920.left, closeTo(scaffold1920.left + AppSpacing.xl, 0.5));
      expect(title1920.left, closeTo(hero1920.left, 0.5));
      expect(hero1920.top, closeTo(hero1280.top, 0.5));
      expect(devices1920.top, closeTo(telemetry1920.top, 0.5));
      expect(telemetry1920.left, greaterThan(devices1920.right));
      expect(spark1920.right, greaterThanOrEqualTo(1920 * 0.85));
      expect(telemetry1920.right, greaterThanOrEqualTo(1920 * 0.85));

      // 2560: side-by-side + 2-column device grid
      await pumpAt(const Size(2560, 1440));
      final pad2560 = tester.getRect(find.text('Xiaomi Pad').last);
      final pixel2560 = tester.getRect(find.text('Pixel 9 Pro'));
      expect(pixel2560.left, greaterThan(pad2560.right));
      expect(
        cardRectForTitle('链路遥测').right,
        greaterThanOrEqualTo(2560 * 0.85),
      );

      // 3840 (4K): full-width span >= 85%, 3-column device grid, expanded details clean
      await pumpAt(const Size(3840, 2160));
      final scaffold3840 = tester.getRect(find.byType(PrismScaffold));
      final title3840 = _appBarTitleRect(tester, '仪表盘');
      final hero3840 = tester.getRect(find.byType(HeroStatusBackdrop));
      final spark3840 = tester.getRect(find.byType(SparklineCard).last);
      final devices3840 = cardRectForTitle('附近设备');
      final telemetry3840 = cardRectForTitle('链路遥测');
      expect(title3840.left, closeTo(scaffold3840.left + AppSpacing.xl, 0.5));
      expect(title3840.left, closeTo(hero3840.left, 0.5));
      expect(hero3840.top, closeTo(hero1280.top, 0.5));
      expect(devices3840.top, closeTo(telemetry3840.top, 0.5));
      expect(telemetry3840.left, greaterThan(devices3840.right));
      expect(spark3840.right, greaterThanOrEqualTo(3840 * 0.85));
      expect(telemetry3840.right, greaterThanOrEqualTo(3840 * 0.85));

      final pad3840 = tester.getRect(find.text('Xiaomi Pad').last);
      final pixel3840 = tester.getRect(find.text('Pixel 9 Pro'));
      final tab3840 = tester.getRect(find.text('Galaxy Tab'));
      expect(pixel3840.left, greaterThan(pad3840.right));
      expect(tab3840.left, greaterThan(pixel3840.right));

      await tester.tap(find.text('详情'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('采样率'), findsOneWidget);
      expect(find.text('保护'), findsOneWidget);
      expect(
        tester.getRect(find.text('加密')).left,
        greaterThan(tester.getRect(find.text('采样率')).right),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Settings stays a single centered column capped at singleColumnMaxWidth across 390, 900, 1200, 1920, 2560, 3840',
    (tester) async {
      final nameCtrl = TextEditingController();
      final portCtrl = TextEditingController(text: '19480');
      final barNotifier = ValueNotifier<int>(0);
      final loadingNotifier = ValueNotifier<bool>(false);
      addTearDown(() {
        nameCtrl.dispose();
        portCtrl.dispose();
        barNotifier.dispose();
        loadingNotifier.dispose();
        tester.binding.setSurfaceSize(null);
      });

      Future<void> pumpAt(Size size) async {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          _buildAppShell(
            size: size,
            title: '设置',
            maxWidth: AdaptivePageScrollView.singleColumnMaxWidth,
            showRefresh: true,
            barNotifier: barNotifier,
            loadingNotifier: loadingNotifier,
            child: _buildSettings(nameCtrl, portCtrl),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
      }

      List<Rect> allCardRects() => [
        for (var i = 0; i < 5; i++)
          tester.getRect(find.byType(SectionCard).at(i)),
      ];

      void expectSingleColumn(List<Rect> rects) {
        expect(rects, hasLength(5));
        for (var i = 1; i < rects.length; i++) {
          expect(rects[i].left, closeTo(rects[0].left, 0.5));
          expect(rects[i].right, closeTo(rects[0].right, 0.5));
          expect(rects[i].top, greaterThanOrEqualTo(rects[i - 1].bottom));
        }
      }

      // 390: mobile single column, fills width minus 16px horizontal padding
      await pumpAt(const Size(390, 844));
      final rects390 = allCardRects();
      expectSingleColumn(rects390);
      expect(rects390.first.width, closeTo(390 - AppSpacing.lg * 2, 1.0));
      final scaffold390 = tester.getRect(find.byType(PrismScaffold));
      expect(
        _appBarTitleRect(tester, '设置').left,
        closeTo(scaffold390.left + AppSpacing.lg, 0.5),
      );
      // On mobile (<680), SettingControlRow stacks control below its label.
      final captureLabel390 = tester.getRect(find.text('采集音源'));
      final captureSegment390 = tester.getRect(find.text('系统内录'));
      expect(captureSegment390.top, greaterThan(captureLabel390.bottom));

      // 900: compact desktop single column, no overflow
      await pumpAt(const Size(900, 800));
      final rects900 = allCardRects();
      expectSingleColumn(rects900);
      expect(_appBarTitleRect(tester, '设置').left, closeTo(rects900.first.left, 0.5));
      expect(_appBarRefreshRect(tester).right, closeTo(rects900.first.right, 0.5));

      // 1200, 1280, 1920, 2560, 3840: single column capped at 880 px and centered,
      // header title left aligns with column left and refresh right aligns with column right
      for (final size in const [
        Size(1200, 900),
        Size(1280, 720),
        Size(1920, 1080),
        Size(2560, 1440),
        Size(3840, 2160),
      ]) {
        await pumpAt(size);
        final rects = allCardRects();
        expectSingleColumn(rects);
        expect(
          rects.first.width,
          closeTo(AdaptivePageScrollView.singleColumnMaxWidth, 0.5),
        );

        final scaffoldRect = tester.getRect(find.byType(PrismScaffold));
        final leftMargin = rects.first.left - scaffoldRect.left;
        final rightMargin = scaffoldRect.right - rects.first.right;
        expect(leftMargin, closeTo(rightMargin, 1.5));

        final titleRect = _appBarTitleRect(tester, '设置');
        final refreshRect = _appBarRefreshRect(tester);
        expect(titleRect.left, closeTo(rects.first.left, 0.5));
        expect(refreshRect.right, closeTo(rects.first.right, 0.5));

        // Inline desktop rows: label (plus its description) on the left,
        // bounded control vertically centered against that block on the right.
        final captureLabel = tester.getRect(find.text('采集音源'));
        final captureSegment = tester.getRect(find.text('系统内录'));
        expect(captureSegment.left, greaterThan(captureLabel.right));
        expect(
          (captureSegment.center.dy - captureLabel.center.dy).abs(),
          lessThan(32.0),
        );
      }
    },
  );

  testWidgets(
    'Sub-pages (Appearance, Diagnostics, About) stay single centered columns at 1200, 1920, 3840',
    (tester) async {
      final udpPort = TextEditingController(text: '19480');
      final barNotifier = ValueNotifier<int>(0);
      final loadingNotifier = ValueNotifier<bool>(false);
      final updates = UpdateController(
        service: _IdleUpdateService(),
        current: const AppVersion(1, 0, 0),
        platform: UpdatePlatform.windows,
      );
      addTearDown(() {
        udpPort.dispose();
        barNotifier.dispose();
        loadingNotifier.dispose();
        updates.dispose();
        tester.binding.setSurfaceSize(null);
      });

      const wideSizes = [
        Size(1200, 900),
        Size(1280, 720),
        Size(1920, 1080),
        Size(3840, 2160),
      ];

      void expectSubPageHeaderAligned({
        required Size size,
        required String title,
        required Rect columnRect,
        required Rect scaffoldRect,
        required bool hasRefresh,
      }) {
        final titleRect = _appBarTitleRect(tester, title);
        final backRect = _appBarBackRect(tester);
        expect(backRect.left, greaterThanOrEqualTo(scaffoldRect.left));
        expect(titleRect.left, greaterThan(backRect.right));
        if (size.width >= 1280) {
          expect(titleRect.left, closeTo(columnRect.left, 0.5));
        } else {
          // Narrower desktop without enough margin to outdent: back button
          // aligns cleanly with the column's left edge.
          expect(backRect.left, closeTo(columnRect.left, 0.5));
        }
        if (hasRefresh) {
          expect(_appBarRefreshRect(tester).right, closeTo(columnRect.right, 0.5));
        }
      }

      // AppearanceView: single vertical column, centered at 880 px
      for (final size in wideSizes) {
        var backTapped = false;
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          _buildAppShell(
            size: size,
            title: '外观与主题',
            maxWidth: AdaptivePageScrollView.singleColumnMaxWidth,
            hasBackButton: true,
            onBack: () => backTapped = true,
            barNotifier: barNotifier,
            loadingNotifier: loadingNotifier,
            child: AppearanceView(
              settings: const AppearanceSettings(useDynamicColor: false),
              onChanged: (_) {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.takeException(), isNull);

        final themeCard = tester.getRect(
          find
              .ancestor(of: find.text('主题'), matching: find.byType(SectionCard))
              .first,
        );
        final glassCard = tester.getRect(
          find
              .ancestor(
                of: find.text('液态玻璃'),
                matching: find.byType(SectionCard),
              )
              .first,
        );
        expect(glassCard.left, closeTo(themeCard.left, 0.5));
        expect(glassCard.right, closeTo(themeCard.right, 0.5));
        expect(glassCard.top, greaterThanOrEqualTo(themeCard.bottom));
        expect(
          themeCard.width,
          closeTo(AdaptivePageScrollView.singleColumnMaxWidth, 0.5),
        );

        final scaffoldRect = tester.getRect(find.byType(PrismScaffold));
        final leftMargin = themeCard.left - scaffoldRect.left;
        final rightMargin = scaffoldRect.right - themeCard.right;
        expect(leftMargin, closeTo(rightMargin, 1.5));
        expectSubPageHeaderAligned(
          size: size,
          title: '外观与主题',
          columnRect: themeCard,
          scaffoldRect: scaffoldRect,
          hasRefresh: false,
        );

        await tester.tap(find.byKey(_backButtonKey));
        await tester.pump();
        expect(backTapped, isTrue);

        // Inline label-left, control-right rows inside 880 px column.
        final modeLabel = tester.getRect(find.text('模式'));
        final modeSegment = tester.getRect(find.text('跟随系统'));
        expect(modeSegment.left, greaterThan(modeLabel.right));
      }

      // DiagnosticsView: single vertical column, centered at 880 px
      for (final size in wideSizes) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          _buildAppShell(
            size: size,
            title: '网络与硬件诊断',
            maxWidth: AdaptivePageScrollView.singleColumnMaxWidth,
            hasBackButton: true,
            showRefresh: true,
            barNotifier: barNotifier,
            loadingNotifier: loadingNotifier,
            child: DiagnosticsView(
              snapshot: _snapshot(),
              instanceId: BigInt.one,
              localIps: const ['192.168.31.10'],
              networkError: null,
              probeTryExclusive: false,
              audioProbeBusy: false,
              audioProbeError: null,
              udpPortController: udpPort,
              udpMessage: null,
              onRefreshNetwork: () {},
              onProbeTryExclusiveChanged: (_) {},
              onRunAudioProbe: () {},
              onStartUdpProbe: () {},
              onStopUdpProbe: () {},
              onExportLatencyTrace: () async => '',
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.takeException(), isNull);

        Rect diagCard(String title) => tester.getRect(
          find
              .ancestor(of: find.text(title), matching: find.byType(SectionCard))
              .first,
        );
        final cards = [
          diagCard('延迟构成'),
          diagCard('引擎与网络'),
          diagCard('音频硬件探测'),
          diagCard('UDP 抖动探针'),
        ];
        expect(find.text('实验功能：反向传输'), findsNothing);
        for (var i = 1; i < cards.length; i++) {
          expect(cards[i].left, closeTo(cards[0].left, 0.5));
          expect(cards[i].right, closeTo(cards[0].right, 0.5));
          expect(cards[i].top, greaterThanOrEqualTo(cards[i - 1].bottom));
        }
        expect(
          cards.first.width,
          closeTo(AdaptivePageScrollView.singleColumnMaxWidth, 0.5),
        );

        final scaffoldRect = tester.getRect(find.byType(PrismScaffold));
        final leftMargin = cards.first.left - scaffoldRect.left;
        final rightMargin = scaffoldRect.right - cards.first.right;
        expect(leftMargin, closeTo(rightMargin, 1.5));
        expectSubPageHeaderAligned(
          size: size,
          title: '网络与硬件诊断',
          columnRect: cards.first,
          scaffoldRect: scaffoldRect,
          hasRefresh: true,
        );

        // Desktop probe button stays compact rather than stretching across 880 px.
        final probeButton = tester.getRect(
          find
              .ancestor(
                of: find.text('开启探针'),
                matching: find.byType(FilledButton),
              )
              .first,
        );
        expect(probeButton.width, lessThan(260));
      }

      // AboutView: centered single column sharing the same 880 px maxWidth
      for (final size in wideSizes) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          _buildAppShell(
            size: size,
            title: '关于',
            maxWidth: AdaptivePageScrollView.singleColumnMaxWidth,
            hasBackButton: true,
            barNotifier: barNotifier,
            loadingNotifier: loadingNotifier,
            child: AboutView(updates: updates, onInstallStarted: () {}),
          ),
        );
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.takeException(), isNull);

        final heroRect = tester.getRect(find.byType(HeroStatusBackdrop));
        final scaffoldRect = tester.getRect(find.byType(PrismScaffold));
        final leftMargin = heroRect.left - scaffoldRect.left;
        final rightMargin = scaffoldRect.right - heroRect.right;
        expect(
          heroRect.width,
          closeTo(AdaptivePageScrollView.singleColumnMaxWidth, 0.5),
        );
        expect(leftMargin, closeTo(rightMargin, 1.5));
        expectSubPageHeaderAligned(
          size: size,
          title: '关于',
          columnRect: heroRect,
          scaffoldRect: scaffoldRect,
          hasRefresh: false,
        );
      }

      // Mobile (<680) sub-page preserves standard mobile back-button + title layout.
      var mobileBackTapped = false;
      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpWidget(
        _buildAppShell(
          size: const Size(390, 844),
          title: '外观与主题',
          maxWidth: AdaptivePageScrollView.singleColumnMaxWidth,
          hasBackButton: true,
          onBack: () => mobileBackTapped = true,
          barNotifier: barNotifier,
          loadingNotifier: loadingNotifier,
          child: AppearanceView(
            settings: const AppearanceSettings(useDynamicColor: false),
            onChanged: (_) {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(tester.takeException(), isNull);
      final mobileScaffold = tester.getRect(find.byType(PrismScaffold));
      final mobileBack = _appBarBackRect(tester);
      final mobileTitle = _appBarTitleRect(tester, '外观与主题');
      expect(mobileBack.left, closeTo(mobileScaffold.left + AppSpacing.lg, 0.5));
      expect(mobileTitle.left, greaterThan(mobileBack.right));
      await tester.tap(find.byKey(_backButtonKey));
      await tester.pump();
      expect(mobileBackTapped, isTrue);
    },
  );

  testWidgets(
    'All views render cleanly at 1.35x text scale across 390, 900, 1200, 1280, 1920, 3840',
    (tester) async {
      final nameCtrl = TextEditingController();
      final portCtrl = TextEditingController(text: '19480');
      final udpPort = TextEditingController(text: '19480');
      final barNotifier = ValueNotifier<int>(0);
      final loadingNotifier = ValueNotifier<bool>(false);
      final updates = UpdateController(
        service: _IdleUpdateService(),
        current: const AppVersion(1, 0, 0),
        platform: UpdatePlatform.windows,
      );
      addTearDown(() {
        nameCtrl.dispose();
        portCtrl.dispose();
        udpPort.dispose();
        barNotifier.dispose();
        loadingNotifier.dispose();
        updates.dispose();
        tester.binding.setSurfaceSize(null);
      });

      const sizes = [
        Size(390, 844),
        Size(900, 760),
        Size(1200, 800),
        Size(1280, 800),
        Size(1920, 1080),
        Size(3840, 2160),
      ];

      for (final size in sizes) {
        await tester.binding.setSurfaceSize(size);

        final pages = <(String, double?, bool, bool, Widget)>[
          ('仪表盘', null, false, true, _buildDashboard(portCtrl)),
          (
            '设置',
            AdaptivePageScrollView.singleColumnMaxWidth,
            false,
            true,
            _buildSettings(nameCtrl, portCtrl),
          ),
          (
            '设置',
            AdaptivePageScrollView.singleColumnMaxWidth,
            false,
            true,
            _buildSettings(nameCtrl, portCtrl, isAndroid: true),
          ),
          (
            '外观与主题',
            AdaptivePageScrollView.singleColumnMaxWidth,
            true,
            false,
            AppearanceView(
              settings: const AppearanceSettings(useDynamicColor: false),
              onChanged: (_) {},
            ),
          ),
          (
            '网络与硬件诊断',
            AdaptivePageScrollView.singleColumnMaxWidth,
            true,
            true,
            DiagnosticsView(
              snapshot: _snapshot(),
              instanceId: BigInt.one,
              localIps: const ['192.168.31.10'],
              networkError: null,
              probeTryExclusive: false,
              audioProbeBusy: false,
              audioProbeError: null,
              udpPortController: udpPort,
              udpMessage: null,
              onRefreshNetwork: () {},
              onProbeTryExclusiveChanged: (_) {},
              onRunAudioProbe: () {},
              onStartUdpProbe: () {},
              onStopUdpProbe: () {},
              onExportLatencyTrace: () async => '',
            ),
          ),
          (
            '关于与更新',
            AdaptivePageScrollView.singleColumnMaxWidth,
            true,
            false,
            AboutView(updates: updates, onInstallStarted: () {}),
          ),
          (
            '已信任设备',
            AdaptivePageScrollView.singleColumnMaxWidth,
            true,
            false,
            TrustedPeersView(
              isAndroid: size.width < 680,
              trustedPeers: [
                FfiTrustedPeer(
                  pubkeyB64: 'pk-pad',
                  fingerprint: '1122-3344',
                  name: 'Xiaomi Pad 6 Pro Long Name',
                  pairedAtEpochSecs: BigInt.zero,
                  lastSeenEpochSecs: BigInt.zero,
                ),
              ],
              discoveredReceivers: const [],
              preferredPeerPubkey: 'pk-pad',
              onTogglePreferredPeer: (_) {},
              onRevokeTrustedPeer: (_) {},
            ),
          ),
        ];

        for (final (title, maxWidth, hasBack, showRefresh, page) in pages) {
          await tester.pumpWidget(
            _buildAppShell(
              size: size,
              title: title,
              maxWidth: maxWidth,
              hasBackButton: hasBack,
              showRefresh: showRefresh,
              barNotifier: barNotifier,
              loadingNotifier: loadingNotifier,
              textScale: 1.35,
              child: page,
            ),
          );
          await tester.pump(const Duration(milliseconds: 150));
          final error = tester.takeException();
          expect(
            error,
            isNull,
            reason:
                'Overflow or error on $title at $size with 1.35x textScale:\n'
                '${error is FlutterError ? error.toStringDeep() : error}',
          );
        }
      }
    },
  );

  testWidgets(
    'Dashboard role switch and unified Windows-receive / Android-send layouts render cleanly across 390, 900, 1920 at 1.35x text scale',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      final barNotifier = ValueNotifier<int>(0);
      final loadingNotifier = ValueNotifier<bool>(false);
      addTearDown(() {
        portCtrl.dispose();
        barNotifier.dispose();
        loadingNotifier.dispose();
        tester.binding.setSurfaceSize(null);
      });

      const pc = FfiDiscoveredReceiver(
        fullname: 'Studio-PC._driftless._tcp.local.',
        name: 'Studio PC',
        host: '192.168.31.10',
        port: 19480,
        fingerprint: 'AB12-CD34',
        pubkeyB64: 'pk-win',
        trusted: true,
      );

      for (final size in const [
        Size(390, 844),
        Size(900, 760),
        Size(1920, 1080),
      ]) {
        await tester.binding.setSurfaceSize(size);

        // 1) Windows receive role (streaming over USB -> role switch locked + USB ready row)
        final winReceiveSnap = _snapshot(
          state: 'ReceivingStreaming',
          platform: 'windows',
          transportMode: 'usb_tcp',
          usbReverseReady: const ['SER-PAD'],
        );
        await tester.pumpWidget(
          _buildAppShell(
            size: size,
            title: dashboardRoleAppBarTitle('receive'),
            maxWidth: null,
            showRefresh: true,
            barNotifier: barNotifier,
            loadingNotifier: loadingNotifier,
            textScale: 1.35,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: size.width < 680 ? AppSpacing.md : AppSpacing.lg,
              children: [
                DashboardRoleBar(
                  role: 'receive',
                  isAndroid: false,
                  snapshot: winReceiveSnap,
                  onRoleChanged: (_) {},
                ),
                DashboardView(
                  role: 'receive',
                  isAndroid: false,
                  snapshot: winReceiveSnap,
                  localIps: const ['192.168.31.10', '10.0.0.8'],
                  latencyHistory: List<double>.filled(36, 20),
                  latencyRevision: 1,
                  levelHistory: List<double>.filled(36, 40),
                  levelRevision: 1,
                  receiverPortController: portCtrl,
                  targetBufferMs: 24,
                  adaptiveJitterEnabled: true,
                  isReceiverRunning: true,
                  lastTarget: null,
                  discoveryOrder: const {},
                  lastTrustedHosts: const {},
                  captureMode: 'process_loopback',
                  redundancyMode: 'auto',
                  isSenderRunning: false,
                  discoveredReceivers: const [],
                  usbDevices: const [],
                  activeUsbSerial: null,
                  usbDeviceNames: const {'SER-PAD': 'Xiaomi Pad 6 Pro'},
                  trustedPeers: const [],
                  preferredPeerPubkey: null,
                  busy: false,
                  busyStarting: false,
                  cancellingPair: false,
                  onBufferPresetChanged: (_) {},
                  onAdaptiveJitterChanged: (_) {},
                  onToggleReceiver: () {},
                  onSelectDevice: (_, _) {},
                  onRefreshDiscovery: () {},
                  onToggleSender: () {},
                ),
              ],
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          tester.takeException(),
          isNull,
          reason: 'Windows receive overflow at $size with 1.35x textScale',
        );
        expect(find.text('仪表盘 · 接收'), findsOneWidget);
        expect(find.text('接收附近设备发来的声音并在本机播放'), findsOneWidget);
        expect(find.text('USB 已就绪 · Xiaomi Pad 6 Pro'), findsOneWidget);
        expect(find.text('缓冲'), findsOneWidget);
        expect(find.text('已信任设备'), findsNothing);
        expect(find.text('链路遥测'), findsOneWidget);

        if (size.width >= 1920) {
          final bufferCard = tester.getRect(
            find
                .ancestor(
                  of: find.text('缓冲'),
                  matching: find.byType(SectionCard),
                )
                .first,
          );
          final telemetryCard = tester.getRect(
            find
                .ancestor(
                  of: find.text('链路遥测'),
                  matching: find.byType(SectionCard),
                )
                .first,
          );
          expect(telemetryCard.left, greaterThan(bufferCard.right));
        }

        // 2) Android send role (idle with USB available -> TransportModeSwitch + offline trusted device)
        final androidSendSnap = _snapshot(state: 'Idle', platform: 'android');
        final offlineTrusted = FfiTrustedPeer(
          pubkeyB64: 'pk-offline',
          fingerprint: '1122-3344',
          name: 'Workstation PC',
          pairedAtEpochSecs: BigInt.zero,
          lastSeenEpochSecs: BigInt.zero,
        );
        await tester.pumpWidget(
          _buildAppShell(
            size: size,
            title: dashboardRoleAppBarTitle('send'),
            maxWidth: null,
            showRefresh: true,
            barNotifier: barNotifier,
            loadingNotifier: loadingNotifier,
            textScale: 1.35,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: size.width < 680 ? AppSpacing.md : AppSpacing.lg,
              children: [
                DashboardRoleBar(
                  role: 'send',
                  isAndroid: true,
                  snapshot: androidSendSnap,
                  onRoleChanged: (_) {},
                ),
                DashboardView(
                  role: 'send',
                  isAndroid: true,
                  snapshot: androidSendSnap,
                  localIps: const ['192.168.31.168'],
                  latencyHistory: List<double>.filled(36, 0),
                  latencyRevision: 0,
                  levelHistory: List<double>.filled(36, 0),
                  levelRevision: 0,
                  receiverPortController: portCtrl,
                  targetBufferMs: 24,
                  adaptiveJitterEnabled: true,
                  isReceiverRunning: false,
                  lastTarget: null,
                  discoveryOrder: const {},
                  lastTrustedHosts: const {},
                  captureMode: 'android_playback',
                  redundancyMode: 'auto',
                  isSenderRunning: false,
                  discoveredReceivers: const [pc],
                  usbDevices: const [],
                  activeUsbSerial: null,
                  usbDeviceNames: const {},
                  trustedPeers: [offlineTrusted],
                  preferredPeerPubkey: null,
                  busy: false,
                  busyStarting: false,
                  cancellingPair: false,
                  probeUsbReverse: () async => true,
                  onBufferPresetChanged: (_) {},
                  onAdaptiveJitterChanged: (_) {},
                  onToggleReceiver: () {},
                  onSelectDevice: (_, _) {},
                  onRefreshDiscovery: () {},
                  onToggleSender: () {},
                ),
              ],
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          tester.takeException(),
          isNull,
          reason: 'Android send overflow at $size with 1.35x textScale',
        );
        expect(find.text('仪表盘 · 发送'), findsOneWidget);
        expect(find.text('附近设备'), findsOneWidget);
        expect(find.text('链路遥测'), findsOneWidget);
        expect(find.text('Workstation PC'), findsOneWidget);
        expect(find.text('有线'), findsNWidgets(2));

        if (size.width >= 1920) {
          final nearbyCard = tester.getRect(
            find
                .ancestor(
                  of: find.text('附近设备'),
                  matching: find.byType(SectionCard),
                )
                .first,
          );
          final telemetryCard = tester.getRect(
            find
                .ancestor(
                  of: find.text('链路遥测'),
                  matching: find.byType(SectionCard),
                )
                .first,
          );
          expect(telemetryCard.left, greaterThan(nearbyCard.right));
        }
      }
    },
  );

  testWidgets(
    'Windows firewall Diagnostics card and receive-panel waiting hint render cleanly across 390, 900, 1920 at 1.35x text scale',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      final udpPort = TextEditingController(text: '19480');
      final barNotifier = ValueNotifier<int>(0);
      final loadingNotifier = ValueNotifier<bool>(false);
      addTearDown(() {
        portCtrl.dispose();
        udpPort.dispose();
        barNotifier.dispose();
        loadingNotifier.dispose();
        tester.binding.setSurfaceSize(null);
      });

      final firewallController = FirewallController(
        checkFirewall: () async => const FfiFirewallStatus(
          verdict: 'no_allow_for_profile',
          exePath: r'C:\Driftless\driftless.exe',
          profiles: ['Private', 'Public', 'Domain'],
        ),
        fixFirewall: () async => const FfiFirewallFixResult(
          outcome: 'failed',
          message: 'Elevated firewall command failed (exit code 1)',
        ),
        removeFirewallRule: () async =>
            const FfiFirewallFixResult(outcome: 'cancelled'),
      );
      addTearDown(firewallController.dispose);
      await firewallController.check();
      await firewallController.fix();

      for (final size in const [
        Size(390, 844),
        Size(900, 760),
        Size(1920, 1080),
      ]) {
        await tester.binding.setSurfaceSize(size);

        // 1) DiagnosticsView with FirewallCard (profiles + primary action + UAC copy + warning notice)
        await tester.pumpWidget(
          _buildAppShell(
            size: size,
            title: '网络与硬件诊断',
            maxWidth: AdaptivePageScrollView.singleColumnMaxWidth,
            hasBackButton: true,
            showRefresh: true,
            barNotifier: barNotifier,
            loadingNotifier: loadingNotifier,
            textScale: 1.35,
            child: DiagnosticsView(
              snapshot: _snapshot(platform: 'windows'),
              instanceId: BigInt.one,
              localIps: const ['192.168.31.10'],
              networkError: null,
              probeTryExclusive: false,
              audioProbeBusy: false,
              audioProbeError: null,
              udpPortController: udpPort,
              udpMessage: null,
              onRefreshNetwork: () {},
              onProbeTryExclusiveChanged: (_) {},
              onRunAudioProbe: () {},
              onStartUdpProbe: () {},
              onStopUdpProbe: () {},
              onExportLatencyTrace: () async => '',
              firewallController: firewallController,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(
          tester.takeException(),
          isNull,
          reason: 'FirewallCard overflow at $size with 1.35x textScale',
        );
        expect(find.text('入站防火墙'), findsOneWidget);
        expect(find.text('一键放行'), findsOneWidget);
        expect(find.text('专用'), findsOneWidget);
        expect(find.text('公用'), findsOneWidget);
        expect(find.text('域'), findsOneWidget);

        // 2) Windows receive dashboard with waiting firewall hint + 去诊断 button
        final waitingSnap = _snapshot(
          state: 'ReceivingWaiting',
          platform: 'windows',
        );
        await tester.pumpWidget(
          _buildAppShell(
            size: size,
            title: dashboardRoleAppBarTitle('receive'),
            maxWidth: null,
            showRefresh: true,
            barNotifier: barNotifier,
            loadingNotifier: loadingNotifier,
            textScale: 1.35,
            child: DashboardView(
              role: 'receive',
              isAndroid: false,
              snapshot: waitingSnap,
              localIps: const ['192.168.31.10', '10.0.0.8'],
              latencyHistory: List<double>.filled(36, 0),
              latencyRevision: 0,
              levelHistory: List<double>.filled(36, 0),
              levelRevision: 0,
              receiverPortController: portCtrl,
              targetBufferMs: 24,
              adaptiveJitterEnabled: true,
              isReceiverRunning: true,
              lastTarget: null,
              discoveryOrder: const {},
              lastTrustedHosts: const {},
              captureMode: 'process_loopback',
              redundancyMode: 'auto',
              isSenderRunning: false,
              discoveredReceivers: const [],
              usbDevices: const [],
              activeUsbSerial: null,
              usbDeviceNames: const {},
              trustedPeers: const [],
              preferredPeerPubkey: null,
              busy: false,
              busyStarting: false,
              cancellingPair: false,
              firewallVerdict: 'no_allow_for_profile',
              firewallHintDelay: Duration.zero,
              onOpenDiagnostics: () {},
              onBufferPresetChanged: (_) {},
              onAdaptiveJitterChanged: (_) {},
              onToggleReceiver: () {},
              onSelectDevice: (_, _) {},
              onRefreshDiscovery: () {},
              onToggleSender: () {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 150));
        expect(
          tester.takeException(),
          isNull,
          reason:
              'Windows receive firewall hint overflow at $size with 1.35x textScale',
        );
        expect(
          find.text(
            '还没有设备连接，可能被 Windows 防火墙拦截，可去「诊断」一键放行或改用 USB 连接',
          ),
          findsOneWidget,
        );
        expect(find.text('去诊断'), findsOneWidget);
      }
    },
  );
}
