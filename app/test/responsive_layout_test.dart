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
    'Settings adapts 1 -> 2 -> 3 columns across 390, 900, 1280, 1920, 2560, 3840 and spans wide viewports',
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
            maxWidth: null,
            barNotifier: barNotifier,
            loadingNotifier: loadingNotifier,
            child: _buildSettings(nameCtrl, portCtrl),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
      }

      Rect cardRect(String label) => tester.getRect(
        find
            .ancestor(of: find.text(label), matching: find.byType(SectionCard))
            .first,
      );

      // 390: mobile single column
      await pumpAt(const Size(390, 844));
      final cards390 = tester
          .widgetList(find.byType(SectionCard))
          .toList();
      expect(cards390, hasLength(6));
      final rects390 = [
        for (var i = 0; i < 6; i++)
          tester.getRect(find.byType(SectionCard).at(i)),
      ];
      for (var i = 1; i < rects390.length; i++) {
        expect(rects390[i].left, closeTo(rects390[0].left, 0.5));
        expect(rects390[i].top, greaterThanOrEqualTo(rects390[i - 1].bottom));
      }

      // 900: compact desktop single column, no overflow
      await pumpAt(const Size(900, 800));
      expect(
        cardRect('音频与传输').top,
        greaterThanOrEqualTo(cardRect('设备与信任').bottom),
      );

      // 1280: 2 columns
      await pumpAt(const Size(1280, 900));
      final auto1280 = cardRect('连接与自动化');
      final audio1280 = cardRect('音频与传输');
      expect(audio1280.top, closeTo(auto1280.top, 0.5));
      expect(audio1280.left, greaterThan(auto1280.right));
      expect(audio1280.right, greaterThanOrEqualTo(1280 * 0.85));

      // 1920: 3 columns spanning full width (>= 85% of viewport)
      await pumpAt(const Size(1920, 1080));
      final auto1920 = cardRect('连接与自动化');
      final audio1920 = cardRect('音频与传输');
      final tray1920 = cardRect('桌面与托盘');
      expect(audio1920.top, closeTo(auto1920.top, 0.5));
      expect(tray1920.top, closeTo(auto1920.top, 0.5));
      expect(audio1920.left, greaterThan(auto1920.right));
      expect(tray1920.left, greaterThan(audio1920.right));
      expect(tray1920.right, greaterThanOrEqualTo(1920 * 0.85));

      // 2560: 3 columns spanning full width
      await pumpAt(const Size(2560, 1440));
      expect(cardRect('桌面与托盘').right, greaterThanOrEqualTo(2560 * 0.85));

      // 3840 (4K): 3 columns spanning full width (>= 85% of viewport)
      await pumpAt(const Size(3840, 2160));
      final auto3840 = cardRect('连接与自动化');
      final audio3840 = cardRect('音频与传输');
      final tray3840 = cardRect('桌面与托盘');
      expect(audio3840.left, greaterThan(auto3840.right));
      expect(tray3840.left, greaterThan(audio3840.right));
      expect(tray3840.right, greaterThanOrEqualTo(3840 * 0.85));
    },
  );

  testWidgets(
    'Sub-pages (Appearance, Diagnostics, About) adapt to wide screens without left-hugging dead area',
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

      // AppearanceView: 2 columns at 1920 & 3840, centered inside content area
      for (final size in const [Size(1920, 1080), Size(3840, 2160)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          _buildAppShell(
            size: size,
            title: '外观与主题',
            maxWidth: 1440.0,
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
        expect(glassCard.top, closeTo(themeCard.top, 0.5));
        expect(glassCard.left, greaterThan(themeCard.right));

        final scaffoldRect = tester.getRect(find.byType(PrismScaffold));
        final leftMargin = themeCard.left - scaffoldRect.left;
        final rightMargin = scaffoldRect.right - glassCard.right;
        expect(leftMargin, closeTo(rightMargin, 1.5));
      }

      // DiagnosticsView: 2 columns at 1920 (fills >=85% viewport) & centered at 3840
      for (final size in const [Size(1920, 1080), Size(3840, 2160)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          _buildAppShell(
            size: size,
            title: '网络与硬件诊断',
            maxWidth: 1840.0,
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

        final latencyCard = tester.getRect(
          find
              .ancestor(
                of: find.text('延迟构成'),
                matching: find.byType(SectionCard),
              )
              .first,
        );
        final engineCard = tester.getRect(
          find
              .ancestor(
                of: find.text('引擎与网络'),
                matching: find.byType(SectionCard),
              )
              .first,
        );
        expect(engineCard.top, closeTo(latencyCard.top, 0.5));
        expect(engineCard.left, greaterThan(latencyCard.right));

        final scaffoldRect = tester.getRect(find.byType(PrismScaffold));
        final leftMargin = latencyCard.left - scaffoldRect.left;
        final rightMargin = scaffoldRect.right - engineCard.right;
        expect(leftMargin, closeTo(rightMargin, 1.5));
        if (size.width == 1920) {
          expect(engineCard.right, greaterThanOrEqualTo(1920 * 0.85));
        }
      }

      // AboutView: centered moderate column at 1920 & 3840 (not stuck left)
      for (final size in const [Size(1920, 1080), Size(3840, 2160)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          _buildAppShell(
            size: size,
            title: '关于',
            maxWidth: 880.0,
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
        expect(leftMargin, closeTo(rightMargin, 1.5));
      }
    },
  );

  testWidgets(
    'All views render cleanly at 1.35x text scale across 390, 900, 1280, 1920, 3840',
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
        Size(1280, 800),
        Size(1920, 1080),
        Size(3840, 2160),
      ];

      for (final size in sizes) {
        await tester.binding.setSurfaceSize(size);

        final pages = <(String, double?, Widget)>[
          ('仪表盘', null, _buildDashboard(portCtrl)),
          ('设置', null, _buildSettings(nameCtrl, portCtrl)),
          (
            '外观与主题',
            1440.0,
            AppearanceView(
              settings: const AppearanceSettings(useDynamicColor: false),
              onChanged: (_) {},
            ),
          ),
          (
            '网络与硬件诊断',
            1840.0,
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
          ('关于', 880.0, AboutView(updates: updates, onInstallStarted: () {})),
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
