import 'package:driftless/src/rust/api.dart';
import 'package:driftless/src/ui/about_view.dart';
import 'package:driftless/src/ui/appearance_state.dart';
import 'package:driftless/src/ui/appearance_view.dart';
import 'package:driftless/src/ui/dashboard_view.dart';
import 'package:driftless/src/ui/device_merge.dart';
import 'package:driftless/src/ui/diagnostics_view.dart';
import 'package:driftless/src/ui/glyphs.dart';
import 'package:driftless/src/ui/l10n.dart';
import 'package:driftless/src/ui/settings_view.dart';
import 'package:driftless/src/ui/widgets.dart';
import 'package:driftless/src/update/app_version.dart';
import 'package:driftless/src/update/update_controller.dart';
import 'package:driftless/src/update/update_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

FfiEngineSnapshot _snapshot({
  String state = 'Sending',
  String platform = 'windows',
}) => FfiEngineSnapshot(
  instanceId: BigInt.one,
  state: state,
  platform: platform,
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
  transportMode: 'udp',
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

Widget _buildAppShell({
  required Size size,
  required String title,
  required double? maxWidth,
  required Widget child,
  required ValueNotifier<int> barNotifier,
  required ValueNotifier<bool> loadingNotifier,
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
      builder: (context) => FloatingBarScrim(
        child: AppBar(
          titleSpacing: isMobile ? AppSpacing.lg : AppSpacing.xl,
          title: Text(title),
        ),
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
    onRevokeTrustedPeer: (_) {},
    onSelectDevice: (_, _) {},
    onRefreshDiscovery: () {},
    onToggleSender: () {},
  );
}

SettingsView _buildSettings(
  TextEditingController nameCtrl,
  TextEditingController portCtrl,
) {
  final peer = FfiTrustedPeer(
    pubkeyB64: 'pk-pad',
    fingerprint: '1122-3344',
    name: 'Xiaomi Pad',
    pairedAtEpochSecs: BigInt.zero,
    lastSeenEpochSecs: BigInt.zero,
  );
  return SettingsView(
    isAndroid: false,
    snapshot: _snapshot(state: 'Idle'),
    localIps: const ['192.168.31.10'],
    busy: false,
    isReceiverRunning: false,
    isSenderRunning: false,
    autoConnectTrusted: true,
    autoStartReceiverOnLaunch: false,
    autoReconnect: true,
    muteLocalOnStream: true,
    closeToTray: true,
    launchAtStartup: false,
    pauseOnNoisy: true,
    multiDevicePolicy: 'reject_busy',
    preferredPeerPubkey: 'pk-pad',
    deviceNameController: nameCtrl,
    trustedPeers: [peer],
    discoveredReceivers: const [],
    receiverPortController: portCtrl,
    targetBufferMs: 24,
    adaptiveJitterEnabled: true,
    receiverTryExclusive: false,
    captureMode: 'process_loopback',
    sampleFormat: 'f32',
    redundancyMode: 'auto',
    endpoints: const [],
    selectedDeviceId: null,
    loadingEndpoints: false,
    appearanceSummary: '深色 · 天蓝 · 标准玻璃',
    onAutoConnectTrustedChanged: (_) {},
    onAutoStartReceiverOnLaunchChanged: (_) {},
    onAutoReconnectChanged: (_) {},
    onMuteLocalOnStreamChanged: (_) {},
    onCloseToTrayChanged: (_) {},
    onLaunchAtStartupChanged: (_) {},
    onPauseOnNoisyChanged: (_) {},
    onMultiDevicePolicyChanged: (_) {},
    onSaveDeviceName: () {},
    onTogglePreferredPeer: (_) {},
    onRevokeTrustedPeer: (_) {},
    onReceiverPortChanged: (_) {},
    onBufferPresetChanged: (_) {},
    onAdaptiveJitterChanged: (_) {},
    onTryExclusiveChanged: (_) {},
    onRefreshIps: () {},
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
      final devices390 = cardRectForTitle('设备');
      final telemetry390 = cardRectForTitle('链路遥测');
      expect(spark390.top, greaterThanOrEqualTo(hero390.bottom));
      expect(telemetry390.top, greaterThanOrEqualTo(devices390.bottom));
      expect(devices390.right, greaterThanOrEqualTo(390 * 0.90));

      // 900: compact desktop, no overflow
      await pumpAt(const Size(900, 760));
      expect(
        cardRectForTitle('链路遥测').top,
        greaterThanOrEqualTo(cardRectForTitle('设备').bottom),
      );

      // 1280: top row in 1 row, lower section still stacked (preserves 1100-1300 look)
      await pumpAt(const Size(1280, 800));
      final hero1280 = tester.getRect(find.byType(HeroStatusBackdrop));
      final spark1280 = tester.getRect(find.byType(SparklineCard).last);
      final devices1280 = cardRectForTitle('设备');
      final telemetry1280 = cardRectForTitle('链路遥测');
      expect(hero1280.top, closeTo(84.0, 0.5));
      expect(spark1280.top, closeTo(hero1280.top, 0.5));
      expect(telemetry1280.top, greaterThanOrEqualTo(devices1280.bottom));
      expect(spark1280.right, greaterThanOrEqualTo(1280 * 0.85));

      // 1920: full-width grid, Devices & Telemetry side-by-side, top clearance preserved
      await pumpAt(const Size(1920, 1080));
      final hero1920 = tester.getRect(find.byType(HeroStatusBackdrop));
      final spark1920 = tester.getRect(find.byType(SparklineCard).last);
      final devices1920 = cardRectForTitle('设备');
      final telemetry1920 = cardRectForTitle('链路遥测');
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
      final hero3840 = tester.getRect(find.byType(HeroStatusBackdrop));
      final spark3840 = tester.getRect(find.byType(SparklineCard).last);
      final devices3840 = cardRectForTitle('设备');
      final telemetry3840 = cardRectForTitle('链路遥测');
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
            barNotifier: barNotifier,
            loadingNotifier: loadingNotifier,
            child: _buildSettings(nameCtrl, portCtrl),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
      }

      List<Rect> allCardRects() => [
        for (var i = 0; i < 6; i++)
          tester.getRect(find.byType(SectionCard).at(i)),
      ];

      void expectSingleColumn(List<Rect> rects) {
        expect(rects, hasLength(6));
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
      // On mobile (<680), SettingControlRow stacks control below its label.
      final captureLabel390 = tester.getRect(find.text('采集音源'));
      final captureSegment390 = tester.getRect(find.text('系统内录'));
      expect(captureSegment390.top, greaterThan(captureLabel390.bottom));

      // 900: compact desktop single column, no overflow
      await pumpAt(const Size(900, 800));
      expectSingleColumn(allCardRects());

      // 1200, 1920, 2560, 3840: single column capped at 880 px and centered
      for (final size in const [
        Size(1200, 900),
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

        // Inline desktop rows: label on left, bounded control on right.
        final captureLabel = tester.getRect(find.text('采集音源'));
        final captureSegment = tester.getRect(find.text('系统内录'));
        expect(captureSegment.left, greaterThan(captureLabel.right));
        expect(
          (captureSegment.center.dy - captureLabel.center.dy).abs(),
          lessThan(12.0),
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
        Size(1920, 1080),
        Size(3840, 2160),
      ];

      // AppearanceView: single vertical column, centered at 880 px
      for (final size in wideSizes) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          _buildAppShell(
            size: size,
            title: '外观与主题',
            maxWidth: AdaptivePageScrollView.singleColumnMaxWidth,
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
      }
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

        final pages = <(String, double?, Widget)>[
          ('仪表盘', null, _buildDashboard(portCtrl)),
          (
            '设置',
            AdaptivePageScrollView.singleColumnMaxWidth,
            _buildSettings(nameCtrl, portCtrl),
          ),
          (
            '外观与主题',
            AdaptivePageScrollView.singleColumnMaxWidth,
            AppearanceView(
              settings: const AppearanceSettings(useDynamicColor: false),
              onChanged: (_) {},
            ),
          ),
          (
            '网络与硬件诊断',
            AdaptivePageScrollView.singleColumnMaxWidth,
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
            '关于',
            AdaptivePageScrollView.singleColumnMaxWidth,
            AboutView(updates: updates, onInstallStarted: () {}),
          ),
        ];

        for (final (title, maxWidth, page) in pages) {
          await tester.pumpWidget(
            _buildAppShell(
              size: size,
              title: title,
              maxWidth: maxWidth,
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
}
