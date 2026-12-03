import 'package:driftless/src/rust/api.dart';
import 'package:driftless/src/ui/dashboard_view.dart';
import 'package:driftless/src/ui/device_merge.dart';
import 'package:driftless/src/ui/glyphs.dart';
import 'package:driftless/src/ui/l10n.dart';
import 'package:driftless/src/ui/transport_mode_switch.dart';
import 'package:driftless/src/ui/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

FfiEngineSnapshot _snapshot({
  String state = 'Idle',
  String platform = 'windows',
  String? peerAddr,
  String transportMode = 'udp',
  String? captureMode = 'process_loopback',
  int srcSampleRate = 0,
  int dstSampleRate = 0,
  String wireFormat = '',
  double targetBufferMs = 24,
  double bufferLevelMs = 0,
  double driftPpm = 0,
  double rttMs = 0,
  double outputLatencyMs = 0,
  double estimatedE2ELatencyMs = 0,
  double rmsDbfs = -120,
  String? aaudioSharingMode,
  int aaudioBurstFrames = 0,
  bool audioPriorityDenied = false,
  bool encrypted = false,
  String? sasCode,
  String? peerName,
  String localDeviceName = '测试设备',
  String localFingerprint = 'AB12-CD34',
  FfiAwaitingPair? awaitingPairConfirmation,
  bool adaptiveJitterEnabled = true,
  double adaptiveTargetMs = 24,
  bool screenOff = false,
  String redundancyMode = 'auto',
  bool qosActive = false,
  bool isBluetoothRoute = false,
  String? audioRouteName,
}) => FfiEngineSnapshot(
  instanceId: BigInt.one,
  state: state,
  platform: platform,
  usbReverseReady: const [],
  packetsReceived: BigInt.from(100),
  packetsLost: BigInt.zero,
  outOfOrder: BigInt.zero,
  jitterP50Ms: 0.4,
  jitterP99Ms: 0.8,
  jitterMaxMs: 1.5,
  maxGapMs: 2.0,
  reconnectAttempt: 0,
  playbackMuted: false,
  role: platform == 'android' ? 'receiver' : 'sender',
  peerAddr: peerAddr,
  transportMode: transportMode,
  captureMode: captureMode,
  srcSampleRate: srcSampleRate,
  dstSampleRate: dstSampleRate,
  channels: 2,
  wireFormat: wireFormat,
  formatGen: 1,
  targetBufferMs: targetBufferMs,
  bufferLevelMs: bufferLevelMs,
  driftPpm: driftPpm,
  rttMs: rttMs,
  outputLatencyMs: outputLatencyMs,
  estimatedE2ELatencyMs: estimatedE2ELatencyMs,
  latWireMs: 0,
  latJitterBufferMs: 0,
  latSinkQueueMs: 0,
  latResamplerMs: 0,
  latOutputMs: 0,
  latSenderMs: 0,
  underruns: BigInt.zero,
  overruns: BigInt.zero,
  packetsSent: BigInt.from(1200),
  rmsDbfs: rmsDbfs,
  peakDbfs: -6.0,
  aaudioSharingMode: aaudioSharingMode,
  aaudioBurstFrames: aaudioBurstFrames,
  audioPriorityDenied: audioPriorityDenied,
  encrypted: encrypted,
  sasCode: sasCode,
  peerName: peerName,
  localDeviceName: localDeviceName,
  localFingerprint: localFingerprint,
  awaitingPairConfirmation: awaitingPairConfirmation,
  adaptiveJitterEnabled: adaptiveJitterEnabled,
  multiDevicePolicy: 'reject_busy',
  adaptiveTargetMs: adaptiveTargetMs,
  screenOff: screenOff,
  redundancyMode: redundancyMode,
  redundancyActive: false,
  redundancyRecovered: BigInt.zero,
  qosActive: qosActive,
  audioRouteName: audioRouteName,
  isBluetoothRoute: isBluetoothRoute,
);

Widget _wrap({
  required Size size,
  required Widget child,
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
        padding: const EdgeInsets.all(16),
        child: child,
      ),
    ),
  );
}

void main() {
  testWidgets(
    'Windows dashboard keeps hero height invariant across idle, switching, streaming and collapses details by default',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(portCtrl.dispose);

      const receiver = FfiDiscoveredReceiver(
        fullname: 'Pad._driftless._tcp.local.',
        name: 'Xiaomi Pad',
        host: '192.168.31.168',
        port: 19480,
        fingerprint: '1122-3344',
        pubkeyB64: 'pk-pad',
        trusted: true,
      );
      const target = Lan(
        host: '192.168.31.168',
        port: 19480,
        pubkeyB64: 'pk-pad',
        name: 'Xiaomi Pad',
      );

      Widget buildDashboard({
        required FfiEngineSnapshot snapshot,
        required bool isSenderRunning,
        bool busyStarting = false,
      }) => _wrap(
        size: const Size(1280, 800),
        child: DashboardView(
          isAndroid: false,
          snapshot: snapshot,
          localIps: const ['192.168.31.10'],
          latencyHistory: List<double>.filled(36, 0),
          latencyRevision: 0,
          levelHistory: List<double>.filled(36, 0),
          levelRevision: 0,
          receiverPortController: portCtrl,
          targetBufferMs: 24,
          adaptiveJitterEnabled: true,
          isReceiverRunning: false,
          lastTarget: target,
          discoveryOrder: const {},
          lastTrustedHosts: const {},
          captureMode: 'process_loopback',
          redundancyMode: 'auto',
          isSenderRunning: isSenderRunning,
          discoveredReceivers: const [receiver],
          usbDevices: const [],
          activeUsbSerial: null,
          usbDeviceNames: const {},
          trustedPeers: const [],
          preferredPeerPubkey: null,
          busy: busyStarting,
          busyStarting: busyStarting,
          cancellingPair: false,
          onBufferPresetChanged: (_) {},
          onAdaptiveJitterChanged: (_) {},
          onToggleReceiver: () {},
          onRevokeTrustedPeer: (_) {},
          onSelectDevice: (_, _) {},
          onRefreshDiscovery: () {},
          onToggleSender: () {},
        ),
      );

      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Idle
      await tester.pumpWidget(
        buildDashboard(snapshot: _snapshot(), isSenderRunning: false),
      );
      await tester.pump(const Duration(milliseconds: 300));
      final idleHeroHeight = tester
          .getSize(find.byType(HeroStatusBackdrop))
          .height;
      expect(find.text('待机'), findsOneWidget);
      // Secondary details are collapsed by default.
      expect(find.text('采样率'), findsNothing);

      // Sparkline card header icons stay neutral rather than following theme accent.
      final cs = tester.element(find.byType(DashboardView)).colorScheme;
      for (final icon in tester.widgetList<GlyphIcon>(
        find.descendant(
          of: find.byType(SparklineCard),
          matching: find.byType(GlyphIcon),
        ),
      )) {
        expect(icon.color, cs.onSurfaceVariant);
      }

      // Switching (skeletons)
      await tester.pumpWidget(
        buildDashboard(
          snapshot: _snapshot(),
          isSenderRunning: false,
          busyStarting: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      final switchingHeroHeight = tester
          .getSize(find.byType(HeroStatusBackdrop))
          .height;
      expect(switchingHeroHeight, closeTo(idleHeroHeight, 0.5));

      // Streaming
      await tester.pumpWidget(
        buildDashboard(
          snapshot: _snapshot(
            state: 'Sending',
            peerAddr: '192.168.31.168:19480',
            peerName: 'Xiaomi Pad',
            srcSampleRate: 48000,
            dstSampleRate: 48000,
            wireFormat: 's24',
            estimatedE2ELatencyMs: 18,
            rttMs: 2.1,
            outputLatencyMs: 8.5,
            rmsDbfs: -18.2,
            bufferLevelMs: 16,
            encrypted: true,
            sasCode: '123-456',
            qosActive: true,
          ),
          isSenderRunning: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      final streamingHeroHeight = tester
          .getSize(find.byType(HeroStatusBackdrop))
          .height;
      expect(streamingHeroHeight, closeTo(idleHeroHeight, 0.5));
      expect(find.text('推流中'), findsOneWidget);
      // No duplicate secondary diagnostic chips in hero while details are collapsed.
      expect(find.text('48 kHz'), findsNothing);
      expect(find.text('24-bit'), findsNothing);
      expect(find.text('已加密 · 123-456'), findsNothing);

      // Expand details
      await tester.tap(find.text('详情'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('采样率'), findsOneWidget);
      expect(find.text('48 kHz'), findsOneWidget);
      expect(find.text('24-bit'), findsOneWidget);
      expect(find.text('已加密 · 123-456'), findsOneWidget);
    },
  );

  testWidgets(
    'Android narrow layout renders cleanly with 1.35x text scaling and 44dp touch targets',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(portCtrl.dispose);

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final trusted = FfiTrustedPeer(
        pubkeyB64: 'pk-pc',
        fingerprint: 'AA11-BB22',
        name: 'Desktop PC',
        pairedAtEpochSecs: BigInt.zero,
        lastSeenEpochSecs: BigInt.zero,
      );

      await tester.pumpWidget(
        _wrap(
          size: const Size(412, 915),
          textScale: 1.35,
          child: DashboardView(
            isAndroid: true,
            snapshot: _snapshot(
              state: 'ReceivingStreaming',
              platform: 'android',
              peerName: 'Desktop PC',
              peerAddr: '192.168.31.10:50000',
              srcSampleRate: 48000,
              dstSampleRate: 48000,
              aaudioSharingMode: 'Shared',
              aaudioBurstFrames: 192,
              estimatedE2ELatencyMs: 22,
              rmsDbfs: -20,
              encrypted: true,
              sasCode: '789-012',
              isBluetoothRoute: true,
              audioRouteName: 'AirPods',
            ),
            localIps: const ['192.168.31.168'],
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
            trustedPeers: [trusted],
            preferredPeerPubkey: null,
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
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('接收中'), findsOneWidget);
      expect(find.text('蓝牙输出（AirPods）延迟较高'), findsOneWidget);
      // Verify touch target of 移除 chip >= 44
      final revokePress = find
          .ancestor(
            of: find.text('移除'),
            matching: find.byType(PressSurface),
          )
          .first;
      final revokeSize = tester.getSize(revokePress);
      expect(revokeSize.height, greaterThanOrEqualTo(44));
      expect(revokeSize.width, greaterThanOrEqualTo(44));
    },
  );

  testWidgets(
    'FloatingNoticeBanner overlay never shifts dashboard content position',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(portCtrl.dispose);

      Widget buildStack({required bool showError}) => _wrap(
        size: const Size(1280, 800),
        child: SizedBox(
          height: 760,
          child: Stack(
            fit: StackFit.expand,
            children: [
              DashboardView(
                isAndroid: false,
                snapshot: _snapshot(),
                localIps: const ['192.168.31.10'],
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
                onBufferPresetChanged: (_) {},
                onAdaptiveJitterChanged: (_) {},
                onToggleReceiver: () {},
                onRevokeTrustedPeer: (_) {},
                onSelectDevice: (_, _) {},
                onRefreshDiscovery: () {},
                onToggleSender: () {},
              ),
              if (showError)
                const Positioned(
                  top: 0,
                  left: 16,
                  right: 16,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: FloatingNoticeBanner(
                      message: '连接失败：超时',
                      warning: true,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );

      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildStack(showError: false));
      await tester.pump(const Duration(milliseconds: 200));
      final topBefore = tester.getTopLeft(find.byType(HeroStatusBackdrop)).dy;

      await tester.pumpWidget(buildStack(showError: true));
      await tester.pump(const Duration(milliseconds: 200));
      final topAfter = tester.getTopLeft(find.byType(HeroStatusBackdrop)).dy;

      expect(find.text('连接失败：超时'), findsOneWidget);
      expect(topAfter, equals(topBefore));
    },
  );

  testWidgets(
    'PrismScaffold + PageTransitionSwitcher keeps top gap consistent at 1280x720, 1712x960 and 1920x1080',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      final barNotifier = ValueNotifier<int>(0);
      final loadingNotifier = ValueNotifier<bool>(false);
      addTearDown(() {
        portCtrl.dispose();
        barNotifier.dispose();
        loadingNotifier.dispose();
      });

      Widget buildShell(Size size) {
        return PrismApp(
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
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NavigationSidebar(
                  destinations: const [
                    SidebarDestination(
                      glyph: DriftlessGlyphs.dashboard,
                      label: '仪表盘',
                    ),
                  ],
                  selectedIndex: 0,
                  expanded: true,
                  onSelected: (_) {},
                  onToggle: () {},
                ),
                Expanded(
                  child: PrismScaffold(
                    bar: ScaffoldBar(
                      isCompact: false,
                      listenable: barNotifier,
                      loading: loadingNotifier,
                      builder: (context) => const AppBar(
                        titleSpacing: 24,
                        title: Text('仪表盘'),
                      ),
                    ),
                    body: Builder(
                      builder: (bodyContext) => PageTransitionSwitcher(
                        duration: const Duration(milliseconds: 240),
                        layoutBuilder: (entries) => Stack(
                          fit: StackFit.expand,
                          alignment: Alignment.topLeft,
                          children: entries,
                        ),
                        transitionBuilder: (child, primary, secondary) =>
                            FadeThroughTransition(
                              animation: primary,
                              secondaryAnimation: secondary,
                              child: child,
                            ),
                        child: Stack(
                          key: const ValueKey('scroll_dashboard'),
                          fit: StackFit.expand,
                          children: [
                            SingleChildScrollView(
                              padding: EdgeInsets.fromLTRB(
                                AppSpacing.xl,
                                bodyContext.contentTopPadding,
                                AppSpacing.xl,
                                32,
                              ),
                              child: Align(
                                alignment: Alignment.topLeft,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 1120,
                                  ),
                                  child: DashboardView(
                                    isAndroid: false,
                                    snapshot: _snapshot(),
                                    localIps: const ['192.168.31.10'],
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
                                    onBufferPresetChanged: (_) {},
                                    onAdaptiveJitterChanged: (_) {},
                                    onToggleReceiver: () {},
                                    onRevokeTrustedPeer: (_) {},
                                    onSelectDevice: (_, _) {},
                                    onRefreshDiscovery: () {},
                                    onToggleSender: () {},
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }

      addTearDown(() => tester.binding.setSurfaceSize(null));

      final heroTops = <double>[];
      for (final size in const [
        Size(1280, 720),
        Size(1712, 960),
        Size(1920, 1080),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(buildShell(size));
        await tester.pump(const Duration(milliseconds: 300));
        heroTops.add(tester.getTopLeft(find.byType(HeroStatusBackdrop)).dy);
      }

      expect(heroTops[0], closeTo(84.0, 0.5));
      expect(heroTops[1], closeTo(heroTops[0], 0.5));
      expect(heroTops[2], closeTo(heroTops[0], 0.5));
    },
  );

  testWidgets(
    'Windows dashboard merged device row renders shared TransportModeSwitch and triggers USB/LAN selection',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(portCtrl.dispose);

      const usb = FfiUsbDevice(
        serial: 'SER-PAD',
        model: 'Xiaomi Pad',
        state: 'device',
        lanIps: ['192.168.31.168'],
      );
      const lan = FfiDiscoveredReceiver(
        fullname: 'Pad._driftless._tcp.local.',
        name: 'Xiaomi Pad',
        host: '192.168.31.168',
        port: 19480,
        fingerprint: '1122-3344',
        pubkeyB64: 'pk-pad',
        trusted: true,
      );

      final selectedModes = <DeviceTransportMode>[];

      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrap(
          size: const Size(1280, 800),
          child: DashboardView(
            isAndroid: false,
            snapshot: _snapshot(),
            localIps: const ['192.168.31.10'],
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
            captureMode: 'process_loopback',
            redundancyMode: 'auto',
            isSenderRunning: false,
            discoveredReceivers: const [lan],
            usbDevices: const [usb],
            activeUsbSerial: null,
            usbDeviceNames: const {},
            trustedPeers: const [],
            preferredPeerPubkey: null,
            busy: false,
            busyStarting: false,
            cancellingPair: false,
            onBufferPresetChanged: (_) {},
            onAdaptiveJitterChanged: (_) {},
            onToggleReceiver: () {},
            onRevokeTrustedPeer: (_) {},
            onSelectDevice: (_, mode) => selectedModes.add(mode),
            onRefreshDiscovery: () {},
            onToggleSender: () {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(TransportModeSwitch), findsOneWidget);
      await tester.tap(find.text('有线'));
      await tester.tap(find.text('无线'));
      expect(selectedModes, [DeviceTransportMode.usb, DeviceTransportMode.lan]);
    },
  );
}
