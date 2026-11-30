import 'package:driftless/src/rust/api.dart';
import 'package:driftless/src/ui/appearance_state.dart';
import 'package:driftless/src/ui/appearance_view.dart';
import 'package:driftless/src/ui/diagnostics_view.dart';
import 'package:driftless/src/ui/l10n.dart';
import 'package:driftless/src/ui/settings_view.dart';
import 'package:driftless/src/ui/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

FfiEngineSnapshot _snapshot({
  String state = 'Idle',
  String platform = 'windows',
  String localDeviceName = 'MIKU',
  String localFingerprint = 'AB12-CD34',
  bool encrypted = false,
  String? sasCode,
  String? audioRouteName,
  bool isBluetoothRoute = false,
  bool redundancyActive = false,
  String? lastProbeSummary,
  String? bindAddr,
  int packetsReceived = 0,
  int packetsLost = 0,
  int outOfOrder = 0,
  double jitterP50Ms = 0,
  double jitterP99Ms = 0,
  double jitterMaxMs = 0,
  double maxGapMs = 0,
  double? clockSkewPpm,
}) => FfiEngineSnapshot(
  instanceId: BigInt.from(42),
  state: state,
  platform: platform,
  packetsReceived: BigInt.from(packetsReceived),
  packetsLost: BigInt.from(packetsLost),
  outOfOrder: BigInt.from(outOfOrder),
  jitterP50Ms: jitterP50Ms,
  jitterP99Ms: jitterP99Ms,
  jitterMaxMs: jitterMaxMs,
  maxGapMs: maxGapMs,
  clockSkewPpm: clockSkewPpm,
  lastProbeSummary: lastProbeSummary,
  bindAddr: bindAddr,
  reconnectAttempt: 0,
  playbackMuted: false,
  role: platform == 'android' ? 'receiver' : 'sender',
  transportMode: 'udp',
  captureMode: 'process_loopback',
  srcSampleRate: 48000,
  dstSampleRate: 48000,
  channels: 2,
  wireFormat: 's24',
  formatGen: 1,
  targetBufferMs: 24,
  bufferLevelMs: 16,
  driftPpm: 0,
  rttMs: 2,
  outputLatencyMs: 8,
  estimatedE2ELatencyMs: 18,
  latWireMs: 0,
  latJitterBufferMs: 0,
  latSinkQueueMs: 0,
  latResamplerMs: 0,
  latOutputMs: 0,
  latSenderMs: 0,
  underruns: BigInt.zero,
  overruns: BigInt.zero,
  packetsSent: BigInt.from(1200),
  rmsDbfs: -24,
  peakDbfs: -6,
  aaudioBurstFrames: 0,
  encrypted: encrypted,
  sasCode: sasCode,
  localDeviceName: localDeviceName,
  localFingerprint: localFingerprint,
  adaptiveJitterEnabled: true,
  multiDevicePolicy: 'reject_busy',
  adaptiveTargetMs: 24,
  screenOff: false,
  redundancyMode: 'auto',
  redundancyActive: redundancyActive,
  redundancyRecovered: BigInt.zero,
  qosActive: false,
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
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: child,
      ),
    ),
  );
}

void main() {
  testWidgets(
    'SettingsView Windows idle and streaming-locked states remove verbose copy and Opacity while keeping controls',
    (tester) async {
      final nameCtrl = TextEditingController();
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(() {
        nameCtrl.dispose();
        portCtrl.dispose();
      });

      final peer = FfiTrustedPeer(
        pubkeyB64: 'pk-pad',
        fingerprint: '1122-3344',
        name: 'Xiaomi Pad',
        pairedAtEpochSecs: BigInt.zero,
        lastSeenEpochSecs: BigInt.zero,
      );
      const endpoint = FfiAudioEndpoint(
        deviceId: 'ep-1',
        name: 'Speakers (Realtek)',
        sampleRate: 48000,
        channels: 2,
        isDefault: true,
      );

      String? preferredToggled;
      String? revoked;
      String? captureChanged;
      bool? muteChanged;

      Widget buildSettings({
        required bool streaming,
        String captureMode = 'process_loopback',
      }) => _wrap(
        size: const Size(1280, 900),
        child: SettingsView(
          isAndroid: false,
          snapshot: _snapshot(
            state: streaming ? 'Sending' : 'Idle',
            redundancyActive: streaming,
          ),
          localIps: const ['192.168.31.10'],
          busy: false,
          isReceiverRunning: false,
          isSenderRunning: streaming,
          autoConnectTrusted: true,
          autoStartReceiverOnLaunch: false,
          autoReconnect: true,
          muteLocalOnStream: true,
          closeToTray: true,
          launchAtStartup: false,
          pauseOnNoisy: true,
          multiDevicePolicy: 'reject_busy',
          preferredPeerPubkey: null,
          deviceNameController: nameCtrl,
          trustedPeers: [peer],
          discoveredReceivers: const [],
          receiverPortController: portCtrl,
          targetBufferMs: 24,
          adaptiveJitterEnabled: true,
          receiverTryExclusive: false,
          captureMode: captureMode,
          sampleFormat: 's24',
          redundancyMode: 'auto',
          endpoints: const [endpoint],
          selectedDeviceId: 'ep-1',
          loadingEndpoints: false,
          appearanceSummary: '跟随系统 · 天蓝 · 标准玻璃',
          onAutoConnectTrustedChanged: (_) {},
          onAutoStartReceiverOnLaunchChanged: (_) {},
          onAutoReconnectChanged: (_) {},
          onMuteLocalOnStreamChanged: (v) => muteChanged = v,
          onCloseToTrayChanged: (_) {},
          onLaunchAtStartupChanged: (_) {},
          onPauseOnNoisyChanged: (_) {},
          onMultiDevicePolicyChanged: (_) {},
          onSaveDeviceName: () {},
          onTogglePreferredPeer: (p) => preferredToggled = p.pubkeyB64,
          onRevokeTrustedPeer: (p) => revoked = p.pubkeyB64,
          onReceiverPortChanged: (_) {},
          onBufferPresetChanged: (_) {},
          onAdaptiveJitterChanged: (_) {},
          onTryExclusiveChanged: (_) {},
          onRefreshIps: () {},
          onCaptureModeChanged: (m) => captureChanged = m,
          onDeviceChanged: (_) {},
          onRefreshEndpoints: () {},
          onSampleFormatChanged: (_) {},
          onRedundancyModeChanged: (_) {},
          onOpenAppearance: () {},
          onOpenDiagnostics: () {},
        ),
      );

      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Idle
      await tester.pumpWidget(buildSettings(streaming: false));
      await tester.pump(const Duration(milliseconds: 200));

      // Removed verbose copy & legacy locked tag
      expect(find.textContaining('留空将自动使用系统默认名称'), findsNothing);
      expect(find.textContaining('网络波动时自动交错重发保护帧'), findsNothing);
      expect(find.textContaining('推流时自动静音电脑扬声器'), findsNothing);
      expect(find.textContaining('关闭主窗口后隐藏至系统托盘'), findsNothing);
      expect(find.text('推流中已锁定'), findsNothing);
      expect(find.text('仅系统内录生效'), findsNothing);

      // Trusted peer controls work and meet desktop >= 36 touch target
      final defaultChip = find.text('设为默认');
      final revokeChip = find.text('移除');
      expect(defaultChip, findsOneWidget);
      expect(revokeChip, findsOneWidget);
      final defaultPress = find
          .ancestor(of: defaultChip, matching: find.byType(PressSurface))
          .first;
      expect(tester.getSize(defaultPress).height, greaterThanOrEqualTo(36));

      await tester.tap(defaultChip);
      await tester.tap(revokeChip);
      expect(preferredToggled, 'pk-pad');
      expect(revoked, 'pk-pad');

      // Capture mode switching works while idle
      await tester.tap(find.text('声卡端点'));
      expect(captureChanged, 'endpoint_loopback');

      // Non-process_loopback shows short non-obvious hint
      await tester.pumpWidget(
        buildSettings(streaming: false, captureMode: 'endpoint_loopback'),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('仅系统内录生效'), findsOneWidget);

      // Streaming-locked state: no Opacity wrapper, calm muted hint, segmented controls locked
      captureChanged = null;
      await tester.pumpWidget(
        buildSettings(streaming: true, captureMode: 'endpoint_loopback'),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('推流中已锁定'), findsNothing);
      expect(find.text('推流中不可修改'), findsOneWidget);
      expect(find.text('生效中'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SettingsView),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );

      // Tapping locked capture mode does not trigger callback
      await tester.tap(find.text('系统内录'));
      expect(captureChanged, isNull);

      // Non-locked mute toggle still works while streaming
      await tester.ensureVisible(find.text('推流时自动静音本机'));
      await tester.tap(
        find.bySemanticsLabel('推流时自动静音本机'),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(muteChanged, isFalse);
    },
  );

  testWidgets(
    'SettingsView Android narrow layout with 1.35x text scale meets 44dp touch targets and no overflow',
    (tester) async {
      final nameCtrl = TextEditingController();
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(() {
        nameCtrl.dispose();
        portCtrl.dispose();
      });

      final peer = FfiTrustedPeer(
        pubkeyB64: 'pk-pc',
        fingerprint: 'AA11-BB22',
        name: 'Desktop PC',
        pairedAtEpochSecs: BigInt.zero,
        lastSeenEpochSecs: BigInt.zero,
      );

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrap(
          size: const Size(412, 915),
          textScale: 1.35,
          child: SettingsView(
            isAndroid: true,
            snapshot: _snapshot(
              state: 'ReceivingStreaming',
              platform: 'android',
              localDeviceName: 'Xiaomi Pad',
            ),
            localIps: const ['192.168.31.168', '10.0.0.5'],
            busy: false,
            isReceiverRunning: true,
            isSenderRunning: false,
            autoConnectTrusted: true,
            autoStartReceiverOnLaunch: true,
            autoReconnect: true,
            muteLocalOnStream: false,
            closeToTray: true,
            launchAtStartup: false,
            pauseOnNoisy: true,
            multiDevicePolicy: 'reject_busy',
            preferredPeerPubkey: null,
            deviceNameController: nameCtrl,
            trustedPeers: [peer],
            discoveredReceivers: const [],
            receiverPortController: portCtrl,
            targetBufferMs: 24,
            adaptiveJitterEnabled: true,
            receiverTryExclusive: true,
            captureMode: 'process_loopback',
            sampleFormat: 's24',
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
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('接收中不可修改'), findsNWidgets(2));
      expect(find.text('接收运行中'), findsNothing);
      expect(find.text('实时生效'), findsNothing);

      final revokePress = find
          .ancestor(of: find.text('移除'), matching: find.byType(PressSurface))
          .first;
      expect(tester.getSize(revokePress).height, greaterThanOrEqualTo(44));
      expect(tester.getSize(revokePress).width, greaterThanOrEqualTo(44));
    },
  );

  testWidgets('AppearanceView removes intro paragraphs and updates settings', (
    tester,
  ) async {
    AppearanceSettings current = const AppearanceSettings(
      themeMode: ThemeMode.dark,
      colorStyle: ColorStyle.tinted,
      liquidGlass: LiquidGlassQuality.standard,
      useDynamicColor: false,
    );

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _wrap(
        size: const Size(1280, 800),
        child: AppearanceView(
          settings: current,
          onChanged: (next) => current = next,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.textContaining('Material You HCT'), findsNothing);
    expect(find.textContaining('控制底部悬浮导航栏'), findsNothing);
    expect(find.textContaining('背景与卡片融入柔和主题色晕'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AppearanceView),
        matching: find.byType(Opacity),
      ),
      findsNothing,
    );

    await tester.tap(find.text('浅色'));
    expect(current.themeMode, ThemeMode.light);

    await tester.tap(find.text('生动'));
    expect(current.colorStyle, ColorStyle.vivid);

    await tester.tap(find.text('关闭'));
    expect(current.liquidGlass, isNull);
  });

  testWidgets(
    'DiagnosticsView uses MetricTile and KeyValueRow and hides empty probe placeholder',
    (tester) async {
      final udpPort = TextEditingController(text: '19480');
      addTearDown(udpPort.dispose);

      Widget buildDiag({String? probeSummary, bool active = false}) => _wrap(
        size: const Size(1280, 900),
        child: DiagnosticsView(
          snapshot: _snapshot(
            state: active ? 'UdpProbeReceiving' : 'Idle',
            encrypted: true,
            sasCode: '123-456',
            lastProbeSummary: probeSummary,
            bindAddr: active ? '0.0.0.0:19480' : null,
            packetsReceived: 4200,
            packetsLost: 2,
            outOfOrder: 1,
            jitterP50Ms: 0.35,
            jitterP99Ms: 1.25,
            jitterMaxMs: 2.1,
            maxGapMs: 4.5,
            clockSkewPpm: -3.25,
          ),
          instanceId: BigInt.from(42),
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
        ),
      );

      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildDiag());
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('尚未运行硬件探测'), findsNothing);
      expect(find.textContaining('在 AAudio / WASAPI 探测时'), findsNothing);
      expect(find.byType(MetricTile), findsNWidgets(4));
      expect(find.byType(KeyValueRow), findsWidgets);

      await tester.pumpWidget(
        buildDiag(probeSummary: '{"sample_rate":48000}', active: true),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('"sample_rate": 48000'), findsOneWidget);
      expect(find.text('监听中'), findsOneWidget);
      expect(find.text('停止探针'), findsOneWidget);
    },
  );
}
