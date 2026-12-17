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
  String? role,
  List<String> usbReverseReady = const [],
  String? usbReverseError,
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
  usbReverseReady: usbReverseReady,
  usbReverseError: usbReverseError,
  packetsReceived: BigInt.from(100),
  packetsLost: BigInt.zero,
  outOfOrder: BigInt.zero,
  jitterP50Ms: 0.4,
  jitterP99Ms: 0.8,
  jitterMaxMs: 1.5,
  maxGapMs: 2.0,
  reconnectAttempt: 0,
  playbackMuted: false,
  role: role ?? (platform == 'android' ? 'receiver' : 'sender'),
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
        bool waiting = false,
      }) => _wrap(
        size: const Size(1280, 800),
        child: DashboardView(
          role: 'send',
          isAndroid: false,
          snapshot: snapshot,
          waitingForReceiver: waiting,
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

      // Target receiver not started yet: calm waiting state, not an error.
      await tester.pumpWidget(
        buildDashboard(
          snapshot: _snapshot(state: 'Error'),
          isSenderRunning: false,
          waiting: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('等待对方开启'), findsOneWidget);
      expect(find.text('连接异常'), findsNothing);
      await tester.pumpWidget(
        buildDashboard(snapshot: _snapshot(), isSenderRunning: false),
      );
      await tester.pump(const Duration(milliseconds: 300));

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
      // Hero headline displays target device name, and subtitle omits default :19480 port.
      final heroFinder = find.byType(HeroStatusBackdrop);
      expect(
        find.descendant(of: heroFinder, matching: find.text('Xiaomi Pad')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: heroFinder, matching: find.text('192.168.31.168')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: heroFinder,
          matching: find.text('192.168.31.168:19480'),
        ),
        findsNothing,
      );
      expect(find.text('发送中'), findsOneWidget);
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
            role: 'receive',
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
            onSelectDevice: (_, _) {},
            onRefreshDiscovery: () {},
            onToggleSender: () {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('接收中'), findsOneWidget);
      expect(find.text('蓝牙输出（AirPods）延迟较高'), findsOneWidget);
      // Trusted devices live in Settings -> 已信任设备管理, keeping Receive Dashboard focused.
      expect(find.text('已信任设备'), findsNothing);
      // Verify touch target of copy address button >= 44
      final copyBtn = find.byTooltip('复制地址');
      expect(copyBtn, findsOneWidget);
      final copySize = tester.getSize(copyBtn);
      expect(copySize.height, greaterThanOrEqualTo(44));
      expect(copySize.width, greaterThanOrEqualTo(44));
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
                role: 'send',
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
                                    role: 'send',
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
            role: 'send',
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

  testWidgets(
    'Windows dashboard does not list a trusted peer again as offline when its cabled USB row carries the same name',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(portCtrl.dispose);

      // Receiver is not advertising on the LAN, so only the adb device is present.
      const usb = FfiUsbDevice(
        serial: 'SER-PAD',
        model: 'M2105K81AC',
        state: 'device',
        lanIps: [],
      );
      final trusted = FfiTrustedPeer(
        pubkeyB64: 'pk-pad',
        fingerprint: 'CAF7-0936',
        name: '小米平板5Pro',
        pairedAtEpochSecs: BigInt.zero,
        lastSeenEpochSecs: BigInt.zero,
      );

      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      Future<void> pump(List<FfiTrustedPeer> peers) async {
        await tester.pumpWidget(
          _wrap(
            size: const Size(1280, 800),
            child: DashboardView(
              role: 'send',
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
              usbDevices: const [usb],
              activeUsbSerial: null,
              usbDeviceNames: const {'SER-PAD': '小米平板5Pro'},
              trustedPeers: peers,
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
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }

      await pump([trusted]);
      expect(find.text('小米平板5Pro'), findsOneWidget);
      expect(find.text('离线'), findsNothing);

      // A differently named trusted peer is still shown as an offline entry.
      await pump([
        trusted,
        FfiTrustedPeer(
          pubkeyB64: 'pk-other',
          fingerprint: 'AAAA-BBBB',
          name: '客厅音箱',
          pairedAtEpochSecs: BigInt.zero,
          lastSeenEpochSecs: BigInt.zero,
        ),
      ]);
      expect(find.text('小米平板5Pro'), findsOneWidget);
      expect(find.text('客厅音箱'), findsOneWidget);
      expect(find.text('离线'), findsOneWidget);
    },
  );

  testWidgets(
    'Same role renders identical structure, card titles, status words, and telemetry across Windows and Android',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(portCtrl.dispose);

      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const receiver = FfiDiscoveredReceiver(
        fullname: 'Peer._driftless._tcp.local.',
        name: 'Studio Peer',
        host: '192.168.31.168',
        port: 19480,
        fingerprint: '1122-3344',
        pubkeyB64: 'pk-peer',
        trusted: true,
      );
      final trusted = FfiTrustedPeer(
        pubkeyB64: 'pk-peer',
        fingerprint: '1122-3344',
        name: 'Studio Peer',
        pairedAtEpochSecs: BigInt.zero,
        lastSeenEpochSecs: BigInt.zero,
      );

      Widget buildRole({
        required String role,
        required bool isAndroid,
        required FfiEngineSnapshot snapshot,
        required bool isSenderRunning,
        required bool isReceiverRunning,
        List<FfiDiscoveredReceiver> discoveredReceivers = const [],
        List<FfiTrustedPeer> trustedPeers = const [],
      }) => _wrap(
        size: const Size(1280, 900),
        child: DashboardView(
          role: role,
          isAndroid: isAndroid,
          snapshot: snapshot,
          localIps: const ['192.168.31.10'],
          latencyHistory: List<double>.filled(36, 18),
          latencyRevision: 1,
          levelHistory: List<double>.filled(36, 40),
          levelRevision: 1,
          receiverPortController: portCtrl,
          targetBufferMs: 24,
          adaptiveJitterEnabled: true,
          isReceiverRunning: isReceiverRunning,
          lastTarget: null,
          discoveryOrder: const {},
          lastTrustedHosts: const {},
          captureMode: isAndroid ? 'android_playback' : 'process_loopback',
          redundancyMode: 'auto',
          isSenderRunning: isSenderRunning,
          discoveredReceivers: discoveredReceivers,
          usbDevices: const [],
          activeUsbSerial: null,
          usbDeviceNames: const {},
          trustedPeers: trustedPeers,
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
      );

      // 1) Send role: Windows vs Android (idle empty state + streaming state)
      final idleSendSnap = _snapshot(state: 'Idle');
      final activeSendSnap = _snapshot(
        state: 'Sending',
        peerAddr: '192.168.31.168:19480',
        peerName: 'Studio Peer',
        srcSampleRate: 48000,
        dstSampleRate: 48000,
        wireFormat: 'f32',
        outputLatencyMs: 9.2,
        estimatedE2ELatencyMs: 20,
        rttMs: 2.0,
        rmsDbfs: -16.0,
        bufferLevelMs: 16.0,
        encrypted: true,
        sasCode: '111-222',
      );
      for (final isAndroid in const [false, true]) {
        await tester.pumpWidget(
          buildRole(
            role: 'send',
            isAndroid: isAndroid,
            snapshot: idleSendSnap,
            isSenderRunning: false,
            isReceiverRunning: false,
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('待机'), findsOneWidget);
        expect(find.bySemanticsLabel('开始发送'), findsOneWidget);
        expect(find.text('端到端延迟'), findsOneWidget);
        expect(find.text('实时电平'), findsOneWidget);
        expect(find.text('附近设备'), findsOneWidget);
        expect(find.text('未发现附近设备，请在对方开启接收'), findsOneWidget);
        expect(find.text('链路遥测'), findsOneWidget);
        expect(find.text('缓冲'), findsNothing);
        expect(find.text('已信任设备'), findsNothing);

        await tester.pumpWidget(
          buildRole(
            role: 'send',
            isAndroid: isAndroid,
            snapshot: activeSendSnap,
            isSenderRunning: true,
            isReceiverRunning: false,
            discoveredReceivers: const [receiver],
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        // Hero headline displays target device name, and subtitle omits default :19480 port.
        final heroFinder = find.byType(HeroStatusBackdrop);
        expect(
          find.descendant(of: heroFinder, matching: find.text('Studio Peer')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: heroFinder, matching: find.text('192.168.31.168')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: heroFinder,
            matching: find.text('192.168.31.168:19480'),
          ),
          findsNothing,
        );
        expect(find.text('发送中'), findsOneWidget);
        expect(find.bySemanticsLabel('停止发送'), findsOneWidget);
        expect(find.text('输出延迟'), findsOneWidget);
        expect(find.text('已发包'), findsOneWidget);
        expect(find.text('丢包'), findsOneWidget);
        expect(find.text('断音'), findsOneWidget);

        await tester.tap(find.text('详情'));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('采样率'), findsOneWidget);
        expect(find.text('格式'), findsOneWidget);
        expect(find.text('采集音源'), findsOneWidget);
        expect(find.text('加密'), findsOneWidget);
        expect(find.text('保护'), findsOneWidget);
        // Collapse again before next iteration
        await tester.tap(find.text('详情'));
        await tester.pump(const Duration(milliseconds: 250));
      }

      // 2) Receive role: Windows vs Android
      final activeReceiveSnap = _snapshot(
        state: 'ReceivingStreaming',
        peerAddr: '192.168.31.168:50000',
        peerName: 'Studio Peer',
        srcSampleRate: 48000,
        dstSampleRate: 48000,
        outputLatencyMs: 8.0,
        estimatedE2ELatencyMs: 21,
        rttMs: 1.8,
        rmsDbfs: -18.0,
        bufferLevelMs: 16.0,
        encrypted: true,
        sasCode: '333-444',
      );
      for (final isAndroid in const [false, true]) {
        await tester.pumpWidget(
          buildRole(
            role: 'receive',
            isAndroid: isAndroid,
            snapshot: activeReceiveSnap,
            isSenderRunning: false,
            isReceiverRunning: true,
            trustedPeers: [trusted],
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('接收中'), findsOneWidget);
        expect(find.bySemanticsLabel('停止接收'), findsOneWidget);
        expect(find.text('端到端延迟'), findsOneWidget);
        expect(find.text('实时电平'), findsOneWidget);
        expect(find.text('缓冲'), findsOneWidget);
        expect(find.text('自适应抗抖动'), findsOneWidget);
        expect(find.text('已信任设备'), findsNothing);
        expect(find.text('链路遥测'), findsOneWidget);
        expect(find.text('输出延迟'), findsOneWidget);
        expect(find.text('已收包'), findsOneWidget);
        expect(find.text('丢包'), findsOneWidget);
        expect(find.text('断音'), findsOneWidget);
        expect(find.text('附近设备'), findsNothing);

        await tester.tap(find.text('详情'));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('采样率'), findsOneWidget);
        expect(find.text('加密'), findsOneWidget);
        expect(find.text('本机指纹'), findsOneWidget);
        // No AAudio row when aaudioSharingMode is null.
        expect(find.text('AAudio'), findsNothing);
        await tester.tap(find.text('详情'));
        await tester.pump(const Duration(milliseconds: 250));
      }
    },
  );

  testWidgets(
    'Android send surfaces USB reverse loopback in merged device row and Windows receive shows firewall & USB hints',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(portCtrl.dispose);

      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const pc = FfiDiscoveredReceiver(
        fullname: 'Studio._driftless._tcp.local.',
        name: 'Studio PC',
        host: '192.168.31.10',
        port: 19480,
        fingerprint: 'AB12-CD34',
        pubkeyB64: 'pk-studio',
        trusted: true,
      );
      final selected = <(MergedDevice, DeviceTransportMode)>[];

      await tester.pumpWidget(
        _wrap(
          size: const Size(1280, 900),
          child: DashboardView(
            role: 'send',
            isAndroid: true,
            snapshot: _snapshot(state: 'Idle', platform: 'android'),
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
            trustedPeers: const [],
            preferredPeerPubkey: null,
            busy: false,
            busyStarting: false,
            cancellingPair: false,
            probeUsbReverse: () async => true,
            onBufferPresetChanged: (_) {},
            onAdaptiveJitterChanged: (_) {},
            onToggleReceiver: () {},
            onSelectDevice: (entry, mode) => selected.add((entry, mode)),
            onRefreshDiscovery: () {},
            onToggleSender: () {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(TransportModeSwitch), findsOneWidget);
      await tester.tap(find.text('有线'));
      expect(selected, hasLength(1));
      expect(selected.single.$2, DeviceTransportMode.usb);
      expect(
        selected.single.$1.targetFor(DeviceTransportMode.usb, const {}),
        isA<UsbLoopback>(),
      );

      // Windows receive: firewall hint after delay + USB hint row
      var openedDiagnostics = false;
      await tester.pumpWidget(
        _wrap(
          size: const Size(1280, 900),
          child: DashboardView(
            role: 'receive',
            isAndroid: false,
            snapshot: _snapshot(
              state: 'ReceivingWaiting',
              platform: 'windows',
            ),
            localIps: const ['192.168.31.10'],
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
            firewallHintDelay: const Duration(seconds: 20),
            onOpenDiagnostics: () => openedDiagnostics = true,
            onBufferPresetChanged: (_) {},
            onAdaptiveJitterChanged: (_) {},
            onToggleReceiver: () {},
            onSelectDevice: (_, _) {},
            onRefreshDiscovery: () {},
            onToggleSender: () {},
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 19));
      expect(find.text('去诊断'), findsNothing);
      expect(find.text('用数据线连接设备并开启 USB 调试，即可走 USB'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      expect(find.text('去诊断'), findsOneWidget);
      await tester.tap(find.text('去诊断'));
      expect(openedDiagnostics, isTrue);
    },
  );

  testWidgets(
    'DashboardView Android send handles USB available/unavailable/untrusted/offline trusted devices and stops probing while sending, busy, or hidden',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(portCtrl.dispose);

      const trustedPeer = FfiDiscoveredReceiver(
        fullname: 'Studio-PC._driftless._tcp.local.',
        name: 'Studio PC',
        host: '192.168.31.10',
        port: 19480,
        fingerprint: 'AB12-CD34',
        pubkeyB64: 'pk-studio',
        trusted: true,
      );
      const untrustedPeer = FfiDiscoveredReceiver(
        fullname: 'Guest-PC._driftless._tcp.local.',
        name: 'Guest PC',
        host: '192.168.31.11',
        port: 19480,
        fingerprint: 'EF56-7890',
        pubkeyB64: 'pk-guest',
        trusted: false,
      );
      final offlineTrusted = FfiTrustedPeer(
        pubkeyB64: 'pk-offline',
        fingerprint: '9988-7766',
        name: 'Desk PC',
        pairedAtEpochSecs: BigInt.zero,
        lastSeenEpochSecs: BigInt.zero,
      );

      var usbReady = false;
      var probeCalls = 0;
      var ensureDiscoveryCalls = 0;
      final selected = <(MergedDevice, DeviceTransportMode)>[];

      Future<bool> probe() async {
        probeCalls++;
        return usbReady;
      }

      Widget buildPanel({
        required FfiEngineSnapshot snap,
        bool isSenderRunning = false,
        bool busy = false,
      }) => _wrap(
        size: const Size(412, 915),
        child: DashboardView(
          role: 'send',
          isAndroid: true,
          snapshot: snap,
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
          isSenderRunning: isSenderRunning,
          discoveredReceivers: const [trustedPeer, untrustedPeer],
          usbDevices: const [],
          activeUsbSerial: null,
          usbDeviceNames: const {},
          trustedPeers: [offlineTrusted],
          preferredPeerPubkey: null,
          busy: busy,
          busyStarting: false,
          cancellingPair: false,
          probeUsbReverse: probe,
          onEnsureDiscovery: () => ensureDiscoveryCalls++,
          onBufferPresetChanged: (_) {},
          onAdaptiveJitterChanged: (_) {},
          onToggleReceiver: () {},
          onSelectDevice: (entry, mode) => selected.add((entry, mode)),
          onRefreshDiscovery: () {},
          onToggleSender: () {},
        ),
      );

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 1) USB unavailable: triggers discovery, no USB switch, offline trusted peer has no USB switch
      await tester.pumpWidget(
        buildPanel(snap: _snapshot(state: 'Idle', platform: 'android')),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(ensureDiscoveryCalls, 1);
      expect(probeCalls, 1);
      expect(find.byType(TransportModeSwitch), findsNothing);
      expect(find.text('Studio PC'), findsOneWidget);
      expect(find.text('Guest PC'), findsOneWidget);

      // 2) Probe turns true at next 2 s tick: trusted discovered gets TransportModeSwitch,
      //    offline trusted gets USB-only row, untrusted stays LAN-only
      usbReady = true;
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 50));

      expect(probeCalls, greaterThanOrEqualTo(2));
      expect(find.text('Desk PC'), findsOneWidget);
      expect(find.text('USB 连接 · 9988-7766'), findsOneWidget);
      expect(find.byType(TransportModeSwitch), findsOneWidget);
      expect(find.text('有线'), findsNWidgets(2));

      await tester.ensureVisible(find.text('Desk PC'));
      await tester.tap(find.text('Desk PC'));
      await tester.pump();
      expect(selected, hasLength(1));
      expect(selected.single.$2, DeviceTransportMode.usb);
      expect(
        selected.single.$1.targetFor(DeviceTransportMode.usb, const {}),
        isA<UsbLoopback>(),
      );

      // 3) While sending: probe stops completely
      await tester.pumpWidget(
        buildPanel(
          snap: _snapshot(
            state: 'Sending',
            platform: 'android',
            role: 'sender',
            transportMode: 'usb_tcp',
            captureMode: 'AndroidPlayback',
            peerName: 'Studio PC',
          ),
          isSenderRunning: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      final countWhileSending = probeCalls;
      expect(
        find.descendant(
          of: find.byType(HeroStatusBackdrop),
          matching: find.text('有线'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(HeroStatusBackdrop),
          matching: find.text('USB 连接'),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 6));
      expect(probeCalls, countWhileSending);

      // 4) Busy state also keeps probe stopped
      await tester.pumpWidget(
        buildPanel(
          snap: _snapshot(state: 'Idle', platform: 'android'),
          busy: true,
        ),
      );
      await tester.pump(const Duration(seconds: 6));
      expect(probeCalls, countWhileSending);

      // 5) Returning to Idle resumes probing, and unmounting stops probing
      await tester.pumpWidget(
        buildPanel(snap: _snapshot(state: 'Idle', platform: 'android')),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(probeCalls, greaterThan(countWhileSending));

      final countBeforeHide = probeCalls;
      await tester.pumpWidget(
        _wrap(size: const Size(412, 915), child: const SizedBox.shrink()),
      );
      await tester.pump(const Duration(seconds: 6));
      expect(probeCalls, countBeforeHide);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DashboardView Windows receive displays USB ready/error/hint rows and USB vs LAN active badges without selector',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(portCtrl.dispose);

      Widget buildWin(
        FfiEngineSnapshot snap, {
        required bool isReceiverRunning,
      }) => _wrap(
        size: const Size(1280, 900),
        child: DashboardView(
          role: 'receive',
          isAndroid: false,
          snapshot: snap,
          localIps: const ['192.168.31.10'],
          latencyHistory: List<double>.filled(36, 0),
          latencyRevision: 0,
          levelHistory: List<double>.filled(36, 0),
          levelRevision: 0,
          receiverPortController: portCtrl,
          targetBufferMs: 24,
          adaptiveJitterEnabled: true,
          isReceiverRunning: isReceiverRunning,
          lastTarget: null,
          discoveryOrder: const {},
          lastTrustedHosts: const {},
          captureMode: 'process_loopback',
          redundancyMode: 'auto',
          isSenderRunning: false,
          discoveredReceivers: const [],
          usbDevices: const [
            FfiUsbDevice(
              serial: 'SER-1',
              model: '23046RP50C',
              state: 'device',
              knownName: '设备 A',
              lanIps: [],
            ),
            FfiUsbDevice(
              serial: 'SER-2',
              model: 'Pixel Tablet',
              state: 'device',
              lanIps: [],
            ),
          ],
          activeUsbSerial: null,
          usbDeviceNames: const {'SER-1': '客厅设备'},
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
      );

      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 1) Idle: no USB hint row, no TransportModeSwitch
      await tester.pumpWidget(
        buildWin(_snapshot(state: 'Idle'), isReceiverRunning: false),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('用数据线连接设备并开启 USB 调试，即可走 USB'), findsNothing);
      expect(find.byType(TransportModeSwitch), findsNothing);

      // 2) ReceivingWaiting without USB device or error: shows one-line hint
      await tester.pumpWidget(
        buildWin(
          _snapshot(state: 'ReceivingWaiting', role: 'receiver'),
          isReceiverRunning: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('USB 连接'), findsOneWidget);
      expect(find.text('用数据线连接设备并开启 USB 调试，即可走 USB'), findsOneWidget);
      expect(find.byType(TransportModeSwitch), findsNothing);

      // 3) ReceivingWaiting with usbReverseError: shows quiet warning
      await tester.pumpWidget(
        buildWin(
          _snapshot(
            state: 'ReceivingWaiting',
            role: 'receiver',
            usbReverseError: '未找到 adb 服务',
          ),
          isReceiverRunning: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('USB 通道暂不可用：未找到 adb 服务'), findsOneWidget);

      // 4) ReceivingWaiting with usbReverseReady: resolves serials via usbDeviceNames -> knownName -> model -> serial
      await tester.pumpWidget(
        buildWin(
          _snapshot(
            state: 'ReceivingWaiting',
            role: 'receiver',
            usbReverseReady: const ['SER-1', 'SER-2', 'SER-3'],
          ),
          isReceiverRunning: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        find.text('USB 已就绪 · 客厅设备、Pixel Tablet、SER-3'),
        findsOneWidget,
      );

      // 5) ReceivingStreaming over USB: hero shows 有线 chip, no 无线 chip, no transport selector
      //    and USB status sits outside the 链路遥测 card.
      await tester.pumpWidget(
        buildWin(
          _snapshot(
            state: 'ReceivingStreaming',
            role: 'receiver',
            transportMode: 'usb_tcp',
            peerName: '客厅设备',
            usbReverseReady: const ['SER-1'],
          ),
          isReceiverRunning: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('有线'), findsOneWidget);
      expect(find.text('无线'), findsNothing);
      expect(find.text('USB 已就绪 · 客厅设备'), findsOneWidget);
      final telemetryCardFinder = find
          .ancestor(of: find.text('链路遥测'), matching: find.byType(SectionCard))
          .first;
      expect(
        find.descendant(
          of: telemetryCardFinder,
          matching: find.text('USB 已就绪 · 客厅设备'),
        ),
        findsNothing,
      );
      expect(find.byType(TransportModeSwitch), findsNothing);

      // 6) ReceivingStreaming over LAN: hero shows 无线 chip, no 有线 chip
      await tester.pumpWidget(
        buildWin(
          _snapshot(
            state: 'ReceivingStreaming',
            role: 'receiver',
            transportMode: 'udp',
            peerName: '客厅设备',
          ),
          isReceiverRunning: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('无线'), findsOneWidget);
      expect(find.text('有线'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DashboardView Windows receive shows firewall waiting hint above telemetry only after delay and only for blocking verdicts',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(portCtrl.dispose);

      const hintCopy =
          '还没有设备连接，可能被 Windows 防火墙拦截，可去「诊断」一键放行或改用 USB 连接';

      var diagNavigations = 0;

      Widget buildWinReceive({
        required FfiEngineSnapshot snap,
        required bool isReceiverRunning,
        String? firewallVerdict,
      }) => _wrap(
        size: const Size(1280, 900),
        child: DashboardView(
          role: 'receive',
          isAndroid: false,
          snapshot: snap,
          localIps: const ['192.168.31.10'],
          latencyHistory: List<double>.filled(36, 0),
          latencyRevision: 0,
          levelHistory: List<double>.filled(36, 0),
          levelRevision: 0,
          receiverPortController: portCtrl,
          targetBufferMs: 24,
          adaptiveJitterEnabled: true,
          isReceiverRunning: isReceiverRunning,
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
          firewallVerdict: firewallVerdict,
          onOpenDiagnostics: () => diagNavigations++,
          onBufferPresetChanged: (_) {},
          onAdaptiveJitterChanged: (_) {},
          onToggleReceiver: () {},
          onSelectDevice: (_, _) {},
          onRefreshDiscovery: () {},
          onToggleSender: () {},
        ),
      );

      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 1) ReceivingWaiting + blocking verdict: hidden before 20 s, visible at 20 s above telemetry
      await tester.pumpWidget(
        buildWinReceive(
          snap: _snapshot(state: 'ReceivingWaiting', role: 'receiver'),
          isReceiverRunning: true,
          firewallVerdict: 'no_allow_for_profile',
        ),
      );
      await tester.pump(const Duration(seconds: 19));
      expect(find.text(hintCopy), findsNothing);
      expect(find.text('去诊断'), findsNothing);

      await tester.pump(const Duration(seconds: 1));
      expect(find.text(hintCopy), findsOneWidget);
      expect(find.text('去诊断'), findsOneWidget);

      final hintRect = tester.getRect(find.text(hintCopy));
      final telemetryRect = tester.getRect(find.text('链路遥测'));
      expect(hintRect.bottom, lessThanOrEqualTo(telemetryRect.top));

      final goDiagBtn = find
          .ancestor(of: find.text('去诊断'), matching: find.byType(FilledButton))
          .first;
      expect(tester.getSize(goDiagBtn).height, greaterThanOrEqualTo(36));
      await tester.tap(goDiagBtn);
      await tester.pump();
      expect(diagNavigations, 1);

      // 2) Blocking verdicts keep the hint visible; non-blocking verdicts hide it
      for (final blocking in ['blocked', 'policy_managed', 'unknown']) {
        await tester.pumpWidget(
          buildWinReceive(
            snap: _snapshot(state: 'ReceivingWaiting', role: 'receiver'),
            isReceiverRunning: true,
            firewallVerdict: blocking,
          ),
        );
        await tester.pump();
        expect(find.text(hintCopy), findsOneWidget, reason: 'verdict=$blocking');
      }

      for (final safe in ['ok', 'off', 'unsupported', null]) {
        await tester.pumpWidget(
          buildWinReceive(
            snap: _snapshot(state: 'ReceivingWaiting', role: 'receiver'),
            isReceiverRunning: true,
            firewallVerdict: safe,
          ),
        );
        await tester.pump();
        expect(find.text(hintCopy), findsNothing, reason: 'verdict=$safe');
      }

      // 3) Peer connects (ReceivingStreaming) -> hint disappears immediately and timer resets
      await tester.pumpWidget(
        buildWinReceive(
          snap: _snapshot(state: 'ReceivingWaiting', role: 'receiver'),
          isReceiverRunning: true,
          firewallVerdict: 'blocked',
        ),
      );
      await tester.pump();
      expect(find.text(hintCopy), findsOneWidget);

      await tester.pumpWidget(
        buildWinReceive(
          snap: _snapshot(
            state: 'ReceivingStreaming',
            role: 'receiver',
            peerName: 'Xiaomi Pad',
          ),
          isReceiverRunning: true,
          firewallVerdict: 'blocked',
        ),
      );
      await tester.pump();
      expect(find.text(hintCopy), findsNothing);

      // Returning to ReceivingWaiting requires a fresh 20 s wait
      await tester.pumpWidget(
        buildWinReceive(
          snap: _snapshot(state: 'ReceivingWaiting', role: 'receiver'),
          isReceiverRunning: true,
          firewallVerdict: 'blocked',
        ),
      );
      await tester.pump(const Duration(seconds: 10));
      expect(find.text(hintCopy), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      expect(find.text(hintCopy), findsOneWidget);

      // Stopping receiver (Idle) clears hint immediately
      await tester.pumpWidget(
        buildWinReceive(
          snap: _snapshot(state: 'Idle', role: 'receiver'),
          isReceiverRunning: false,
          firewallVerdict: 'blocked',
        ),
      );
      await tester.pump();
      expect(find.text(hintCopy), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
