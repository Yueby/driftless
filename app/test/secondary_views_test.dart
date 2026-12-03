import 'dart:async';

import 'package:driftless/src/rust/api.dart';
import 'package:driftless/src/ui/appearance_state.dart';
import 'package:driftless/src/ui/appearance_view.dart';
import 'package:driftless/src/ui/device_merge.dart';
import 'package:driftless/src/ui/diagnostics_view.dart';
import 'package:driftless/src/ui/firewall_card.dart';
import 'package:driftless/src/ui/glyphs.dart';
import 'package:driftless/src/ui/l10n.dart';
import 'package:driftless/src/ui/reverse_transfer_card.dart';
import 'package:driftless/src/ui/role_switch_bar.dart';
import 'package:driftless/src/ui/settings_view.dart';
import 'package:driftless/src/ui/transport_mode_switch.dart';
import 'package:driftless/src/ui/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/icons/icons.dart';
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
  String? role,
  double estimatedE2ELatencyMs = 18,
  double latSenderMs = 0,
  double latWireMs = 0,
  double latJitterBufferMs = 0,
  double latSinkQueueMs = 0,
  double latResamplerMs = 0,
  double latOutputMs = 0,
  String? aaudioSharingMode,
  int aaudioBurstFrames = 0,
  bool audioPriorityDenied = false,
  int underruns = 0,
  double outputLatencyMs = 8,
  String? captureMode = 'process_loopback',
  int srcSampleRate = 48000,
  int packetsSent = 1200,
  double rttMs = 2,
  String? peerName,
  String? peerAddr,
  String transportMode = 'udp',
  List<String> usbReverseReady = const [],
  String? usbReverseError,
  FfiAwaitingPair? awaitingPairConfirmation,
}) => FfiEngineSnapshot(
  instanceId: BigInt.from(42),
  state: state,
  platform: platform,
  usbReverseReady: usbReverseReady,
  usbReverseError: usbReverseError,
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
  role: role ?? (platform == 'android' ? 'receiver' : 'sender'),
  transportMode: transportMode,
  captureMode: captureMode,
  srcSampleRate: srcSampleRate,
  dstSampleRate: 48000,
  channels: 2,
  wireFormat: 's24',
  formatGen: 1,
  targetBufferMs: 24,
  bufferLevelMs: 16,
  driftPpm: 0,
  rttMs: rttMs,
  outputLatencyMs: outputLatencyMs,
  estimatedE2ELatencyMs: estimatedE2ELatencyMs,
  latWireMs: latWireMs,
  latJitterBufferMs: latJitterBufferMs,
  latSinkQueueMs: latSinkQueueMs,
  latResamplerMs: latResamplerMs,
  latOutputMs: latOutputMs,
  latSenderMs: latSenderMs,
  underruns: BigInt.from(underruns),
  overruns: BigInt.zero,
  packetsSent: BigInt.from(packetsSent),
  rmsDbfs: -24,
  peakDbfs: -6,
  aaudioSharingMode: aaudioSharingMode,
  aaudioBurstFrames: aaudioBurstFrames,
  audioPriorityDenied: audioPriorityDenied,
  encrypted: encrypted,
  sasCode: sasCode,
  peerName: peerName,
  peerAddr: peerAddr,
  awaitingPairConfirmation: awaitingPairConfirmation,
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
  Brightness brightness = Brightness.dark,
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
        brightness: brightness,
      ),
    ),
    builder: (context, inner) =>
        ViewScope(size: size, isMobile: size.width < 680, child: inner!),
    home: Surface(
      color: brightness == Brightness.dark
          ? const Color(0xFF101218)
          : const Color(0xFFF6F7FB),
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
      String? defaultRoleChanged;
      bool? autoEnterChanged;

      Widget buildSettings({
        required bool streaming,
        String defaultRole = '',
        bool autoEnterRole = true,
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
          defaultRole: defaultRole,
          autoEnterRole: autoEnterRole,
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
          onDefaultRoleChanged: (r) => defaultRoleChanged = r,
          onAutoEnterRoleChanged: (v) => autoEnterChanged = v,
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
          aboutSummary: 'v0.0.0-dev',
          onOpenAbout: () {},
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

      // Default role 3-way control + unified 启动时自动进入 toggle
      expect(find.text('默认角色'), findsOneWidget);
      expect(find.text('跟随设备'), findsOneWidget);
      expect(find.text('发送'), findsOneWidget);
      expect(find.text('接收'), findsOneWidget);
      expect(find.text('启动时自动进入'), findsOneWidget);
      expect(find.text('启动后自动连接已信任设备'), findsOneWidget);

      await tester.tap(find.text('接收'));
      await tester.pump();
      expect(defaultRoleChanged, 'receive');

      await tester.tap(
        find.bySemanticsLabel('启动时自动进入'),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(autoEnterChanged, isFalse);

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
            autoEnterRole: true,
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
            onAutoEnterRoleChanged: (_) {},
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
          aboutSummary: 'v0.0.0-dev',
          onOpenAbout: () {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('接收中不可修改'), findsNWidgets(2));
      expect(find.text('接收运行中'), findsNothing);
      expect(find.text('实时生效'), findsNothing);
      expect(find.text('关于'), findsOneWidget);
      expect(find.text('v0.0.0-dev'), findsOneWidget);

      final revokePress = find
          .ancestor(of: find.text('移除'), matching: find.byType(PressSurface))
          .first;
      expect(tester.getSize(revokePress).height, greaterThanOrEqualTo(44));
      expect(tester.getSize(revokePress).width, greaterThanOrEqualTo(44));

      final aboutCard = find
          .ancestor(of: find.text('关于'), matching: find.byType(SectionCard))
          .first;
      expect(tester.getSize(aboutCard).height, greaterThanOrEqualTo(48));
      final aboutNavRow = find.descendant(
        of: aboutCard,
        matching: find.byType(DriftlessNavRow),
      );
      expect(aboutNavRow, findsOneWidget);

      final cs = tester.element(find.byType(SettingsView)).colorScheme;
      final aboutInfoIcon = tester.widget<GlyphIcon>(
        find.descendant(
          of: aboutNavRow,
          matching: find.byWidgetPredicate(
            (w) => w is GlyphIcon && w.glyph == DriftlessGlyphs.info,
          ),
        ),
      );
      expect(aboutInfoIcon.color, cs.onSurfaceVariant);

      // Grouped "外观与工具" nav rows omit leading badges (header already has one);
      // standalone "关于" keeps its neutral info badge.
      final allNavIcons = tester
          .widgetList<GlyphIcon>(
            find.descendant(
              of: find.byType(DriftlessNavRow),
              matching: find.byType(GlyphIcon),
            ),
          )
          .toList();
      expect(allNavIcons, hasLength(4)); // 3 chevrons + 1 standalone info badge
      for (final icon in allNavIcons) {
        expect(icon.color, cs.onSurfaceVariant);
      }

      // Switching Android defaultRole to 'send' disables 启动时自动进入 with helper text.
      bool? androidAutoEnterChanged;
      await tester.pumpWidget(
        _wrap(
          size: const Size(412, 915),
          textScale: 1.35,
          child: SettingsView(
            isAndroid: true,
            snapshot: _snapshot(state: 'Idle', platform: 'android'),
            localIps: const ['192.168.31.168'],
            busy: false,
            isReceiverRunning: false,
            isSenderRunning: false,
            defaultRole: 'send',
            autoEnterRole: true,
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
            receiverTryExclusive: false,
            captureMode: 'process_loopback',
            sampleFormat: 's24',
            redundancyMode: 'auto',
            endpoints: const [],
            selectedDeviceId: null,
            loadingEndpoints: false,
            appearanceSummary: '深色 · 天蓝 · 标准玻璃',
            onDefaultRoleChanged: (_) {},
            onAutoEnterRoleChanged: (v) => androidAutoEnterChanged = v,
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
            aboutSummary: 'v0.0.0-dev',
            onOpenAbout: () {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('默认角色'), findsOneWidget);
      expect(find.text('启动时自动进入'), findsOneWidget);
      expect(find.text('Android 发送每次需要系统授权，不会自动开始'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SettingsView),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );
      await tester.tap(
        find.bySemanticsLabel('启动时自动进入'),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(androidAutoEnterChanged, isNull);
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
          onExportLatencyTrace: () async => '',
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
      expect(find.text('延迟构成'), findsOneWidget);
      expect(find.text('导出延迟记录'), findsNothing);
      expect(find.byType(ReverseTransferCard), findsNothing);
      expect(find.text('实验功能：反向传输'), findsNothing);

      await tester.pumpWidget(
        buildDiag(probeSummary: '{"sample_rate":48000}', active: true),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('"sample_rate": 48000'), findsOneWidget);
      expect(find.text('监听中'), findsOneWidget);
      expect(find.text('停止探针'), findsOneWidget);
    },
  );

  testWidgets('DiagnosticsView warns only when thread priority was denied', (
    tester,
  ) async {
    final udpPort = TextEditingController(text: '19480');
    addTearDown(udpPort.dispose);
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    Future<void> pumpWith(bool denied) async {
      await tester.pumpWidget(
        _wrap(
          size: const Size(412, 915),
          child: DiagnosticsView(
            snapshot: _snapshot(
              state: 'ReceivingStreaming',
              platform: 'android',
              audioPriorityDenied: denied,
            ),
            instanceId: BigInt.from(42),
            localIps: const [],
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
            onExportLatencyTrace: () async => 'traces/latency-1.csv',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }

    await pumpWith(false);
    expect(find.text('音频线程优先级'), findsNothing);
    await pumpWith(true);
    expect(find.text('音频线程优先级'), findsOneWidget);
    expect(find.text('系统拒绝提升，可能增加断音'), findsOneWidget);
  });

  testWidgets(
    'DiagnosticsView renders 6-stage latency breakdown in path order, highlights largest stage, and handles zero/missing stages',
    (tester) async {
      final udpPort = TextEditingController(text: '19480');
      addTearDown(udpPort.dispose);

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Active Android receiver with all 6 stages populated (1.35x text scale for narrow layout check)
      await tester.pumpWidget(
        _wrap(
          size: const Size(412, 915),
          textScale: 1.35,
          child: DiagnosticsView(
            snapshot: _snapshot(
              state: 'ReceivingStreaming',
              platform: 'android',
              estimatedE2ELatencyMs: 42.5,
              latSenderMs: 3.2,
              latWireMs: 1.8,
              latJitterBufferMs: 18.5,
              latSinkQueueMs: 6.0,
              latResamplerMs: 2.0,
              latOutputMs: 11.0,
              aaudioSharingMode: 'Exclusive',
              aaudioBurstFrames: 96,
            ),
            instanceId: BigInt.from(42),
            localIps: const ['192.168.31.168'],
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
            onExportLatencyTrace: () async => 'traces/latency-1.csv',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('预估端到端'), findsOneWidget);
      expect(find.text('42.5'), findsOneWidget);
      expect(find.text('AAudio · Exclusive · 96f'), findsOneWidget);
      expect(find.text('最大'), findsOneWidget);
      expect(find.text('导出延迟记录'), findsOneWidget);

      const orderedStages = ['采集端', '网络', '抖动缓冲', '输出队列', '重采样', '输出设备'];
      double previousY = -1;
      for (final stage in orderedStages) {
        final finder = find.text(stage);
        expect(finder, findsOneWidget);
        final y = tester.getTopLeft(finder).dy;
        expect(y, greaterThan(previousY));
        previousY = y;
      }

      expect(find.text('3.2 ms'), findsOneWidget);
      expect(find.text('1.8 ms'), findsOneWidget);
      expect(find.text('18.5 ms'), findsOneWidget);
      expect(find.text('6.0 ms'), findsOneWidget);
      expect(find.text('2.0 ms'), findsOneWidget);
      expect(find.text('11.0 ms'), findsOneWidget);

      // Windows sender with partial stages (receiver-side stages 0 / unavailable)
      await tester.pumpWidget(
        _wrap(
          size: const Size(412, 915),
          child: DiagnosticsView(
            snapshot: _snapshot(
              state: 'Sending',
              platform: 'windows',
              estimatedE2ELatencyMs: 20.0,
              latSenderMs: 4.5,
              latWireMs: 0,
              latJitterBufferMs: 0,
              latSinkQueueMs: 0,
              latResamplerMs: 0,
              latOutputMs: 9.5,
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
            onExportLatencyTrace: () async => '',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('20.0'), findsOneWidget);
      expect(find.text('4.5 ms'), findsOneWidget);
      expect(find.text('9.5 ms'), findsOneWidget);
      expect(find.text('最大'), findsOneWidget);
      // Export button hidden on Windows sender
      expect(find.text('导出延迟记录'), findsNothing);
      // Missing stages show '—'
      expect(find.text('—'), findsAtLeastNWidgets(4));

      // Idle receiver: total and all 6 stages show '—', no '最大' highlight
      await tester.pumpWidget(
        _wrap(
          size: const Size(412, 915),
          child: DiagnosticsView(
            snapshot: _snapshot(
              state: 'Idle',
              platform: 'android',
              estimatedE2ELatencyMs: 18.0,
              latSenderMs: 3.0,
            ),
            instanceId: BigInt.from(42),
            localIps: const ['192.168.31.168'],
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
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('18.0'), findsNothing);
      expect(find.text('3.0 ms'), findsNothing);
      expect(find.text('最大'), findsNothing);
      expect(find.text('导出延迟记录'), findsOneWidget);
    },
  );

  testWidgets(
    'DiagnosticsView latency trace export prevents double-tap and displays success path and friendly errors',
    (tester) async {
      final udpPort = TextEditingController(text: '19480');
      addTearDown(udpPort.dispose);

      var exportCalls = 0;
      late Future<String> Function() exportHandler;

      Widget buildReceiverDiag() => _wrap(
        size: const Size(412, 915),
        child: DiagnosticsView(
          snapshot: _snapshot(
            state: 'ReceivingStreaming',
            platform: 'android',
            estimatedE2ELatencyMs: 30.0,
            latJitterBufferMs: 20.0,
            latOutputMs: 10.0,
          ),
          instanceId: BigInt.from(42),
          localIps: const ['192.168.31.168'],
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
          onExportLatencyTrace: () {
            exportCalls++;
            return exportHandler();
          },
        ),
      );

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 1) In-flight export prevents double-taps, then shows written CSV path
      final completer = Completer<String>();
      exportHandler = () => completer.future;

      await tester.pumpWidget(buildReceiverDiag());
      await tester.pump(const Duration(milliseconds: 200));

      final exportBtn = find.text('导出延迟记录');
      expect(exportBtn, findsOneWidget);
      await tester.tap(exportBtn);
      await tester.pump();

      expect(exportCalls, 1);
      expect(find.text('导出中…'), findsOneWidget);

      // Tapping again while exporting must not trigger a second call
      await tester.tap(find.text('导出中…'), warnIfMissed: false);
      await tester.pump();
      expect(exportCalls, 1);

      const expectedPath =
          '/data/user/0/com.example.driftless/files/traces/latency-1700000000.csv';
      completer.complete(expectedPath);
      await tester.pumpAndSettle();

      expect(find.text('已导出 CSV'), findsOneWidget);
      expect(find.text(expectedPath), findsOneWidget);
      expect(find.text('导出延迟记录'), findsOneWidget);

      // 2) Missing trace error renders friendly Chinese message
      exportHandler = () async =>
          throw 'no receiver latency trace is available';
      await tester.tap(find.text('导出延迟记录'));
      await tester.pumpAndSettle();

      expect(exportCalls, 2);
      expect(find.text('暂无可导出的延迟记录，请先接收音频。'), findsOneWidget);

      // 3) Unexpected error renders formatted error message
      exportHandler = () async => throw '磁盘空间不足';
      await tester.tap(find.text('导出延迟记录'));
      await tester.pumpAndSettle();

      expect(exportCalls, 3);
      expect(find.text('导出失败：磁盘空间不足'), findsOneWidget);
    },
  );

  testWidgets(
    'ReverseTransferCard Windows receive dashboard handles receiver states, metrics, and sender conflict without experimental copy',
    (tester) async {
      final receiverPort = TextEditingController(text: '19480');
      addTearDown(receiverPort.dispose);

      var toggleCount = 0;

      Widget buildWinReceive(FfiEngineSnapshot snap) => _wrap(
        size: const Size(1280, 960),
        child: ReverseTransferCard(
          isAndroid: false,
          snapshot: snap,
          localIps: const ['192.168.31.10', '10.0.0.8'],
          receiverPortController: receiverPort,
          onToggleReceiver: () => toggleCount++,
        ),
      );

      await tester.binding.setSurfaceSize(const Size(1280, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 1) Idle: no experimental label, shows hero IP:port, port field, local IPs, and enabled 开启接收
      await tester.pumpWidget(buildWinReceive(_snapshot(state: 'Idle')));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('实验功能'), findsNothing);
      expect(find.text('声源'), findsNothing);
      expect(find.text('已停止'), findsAtLeastNWidgets(1));
      expect(find.text('192.168.31.10'), findsAtLeastNWidgets(1));
      expect(find.byType(HeroStatusBackdrop), findsOneWidget);
      expect(find.byType(MetricTile), findsNWidgets(4));

      final startBtn = find.bySemanticsLabel('开启接收');
      expect(startBtn, findsOneWidget);
      await tester.ensureVisible(startBtn);
      await tester.tap(startBtn);
      await tester.pump();
      expect(toggleCount, 1);

      // 2) Blocked while Windows sender is running: disabled + hint 请先停止推流
      await tester.pumpWidget(buildWinReceive(_snapshot(state: 'Sending')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('请先停止推流'), findsOneWidget);
      await tester.ensureVisible(find.bySemanticsLabel('开启接收'));
      await tester.tap(find.bySemanticsLabel('开启接收'), warnIfMissed: false);
      await tester.pump();
      expect(toggleCount, 1);

      // 3) ReceivingWaiting: shows 等待设备连接 and 停止接收
      await tester.pumpWidget(
        buildWinReceive(_snapshot(state: 'ReceivingWaiting', role: 'receiver')),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('等待设备连接'), findsOneWidget);
      expect(find.bySemanticsLabel('停止接收'), findsOneWidget);
      expect(find.text('接收中不可修改'), findsOneWidget);

      // 4) ReceivingStreaming: shows 正在播放, peer, underruns, output, jitter & E2E latency
      await tester.pumpWidget(
        buildWinReceive(
          _snapshot(
            state: 'ReceivingStreaming',
            role: 'receiver',
            peerName: 'Xiaomi Pad',
            underruns: 3,
            outputLatencyMs: 9.4,
            latJitterBufferMs: 14.2,
            estimatedE2ELatencyMs: 26.8,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      final winCard = find.byType(ReverseTransferCard);
      expect(
        find.descendant(of: winCard, matching: find.text('正在播放')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: winCard, matching: find.text('Xiaomi Pad')),
        findsAtLeastNWidgets(1),
      );
      expect(
        find.descendant(of: winCard, matching: find.text('欠载')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: winCard, matching: find.text('3')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: winCard, matching: find.text('输出延迟')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: winCard, matching: find.text('9.4 ms')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: winCard, matching: find.text('抖动缓冲')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: winCard, matching: find.text('14.2 ms')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: winCard, matching: find.text('预估端到端')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: winCard, matching: find.text('26.8 ms')),
        findsOneWidget,
      );

      await tester.ensureVisible(find.bySemanticsLabel('停止接收'));
      await tester.tap(find.bySemanticsLabel('停止接收'));
      await tester.pump();
      expect(toggleCount, 2);
    },
  );

  testWidgets(
    'ReverseTransferCard Android send dashboard handles source selection, sender-only metrics, receiver conflict, and 360px light/dark layouts',
    (tester) async {
      const pc = FfiDiscoveredReceiver(
        fullname: 'Studio-PC._driftless._tcp.local.',
        name: 'Studio PC',
        host: '192.168.31.10',
        port: 19480,
        fingerprint: 'AB12-CD34',
        pubkeyB64: 'pk-win',
        trusted: true,
      );

      var ensureDiscoveryCalls = 0;
      (FfiDiscoveredReceiver, ReverseAudioSource)? startedArgs;
      var stopCalls = 0;

      Widget buildAndroidSend({
        required FfiEngineSnapshot snap,
        List<FfiDiscoveredReceiver> receivers = const [],
        String? activePubkey,
        ReverseAudioSource? selectedSource,
        ValueChanged<ReverseAudioSource>? onSourceChanged,
        Size size = const Size(360, 800),
        double textScale = 1.0,
        Brightness brightness = Brightness.dark,
      }) => _wrap(
        size: size,
        textScale: textScale,
        brightness: brightness,
        child: ReverseTransferCard(
          isAndroid: true,
          snapshot: snap,
          localIps: const ['192.168.31.168'],
          discoveredReceivers: receivers,
          activeTargetPubkey: activePubkey,
          selectedSource: selectedSource,
          onSourceChanged: onSourceChanged,
          onStartSender: (r, s) => startedArgs = (r, s),
          onStopSender: () => stopCalls++,
          onRefreshDiscovery: () {},
          onEnsureDiscovery: () => ensureDiscoveryCalls++,
        ),
      );

      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final cardFinder = find.byType(ReverseTransferCard);
      const playbackHint =
          '会请求屏幕录制授权，只用于采集本机播放的声音，不会录屏。部分应用或受版权保护的内容无法被采集。';

      // 1) Empty discovered list on 360px phone triggers discovery, defaults to 平板声音 with hint
      await tester.pumpWidget(
        buildAndroidSend(
          snap: _snapshot(state: 'Idle', platform: 'android'),
          receivers: const [],
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(ensureDiscoveryCalls, 1);
      expect(find.textContaining('实验功能'), findsNothing);
      expect(
        find.descendant(of: cardFinder, matching: find.text('声源')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('测试音')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('平板声音')),
        findsAtLeastNWidgets(1),
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text(playbackHint)),
        findsOneWidget,
      );
      expect(
        find.text('没有发现可接收的电脑，请在电脑端打开 Driftless 并切换至「接收」开启接收'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // 2) Receiver running on Android: disables send and shows 请先停止接收
      await tester.pumpWidget(
        buildAndroidSend(
          snap: _snapshot(state: 'ReceivingWaiting', platform: 'android'),
          receivers: const [pc],
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('请先停止接收'), findsOneWidget);
      expect(find.text('Studio PC'), findsOneWidget);
      expect(find.text('192.168.31.10:19480'), findsOneWidget);
      await tester.ensureVisible(find.text('发送声音'));
      await tester.tap(find.text('发送声音'), warnIfMissed: false);
      await tester.pump();
      expect(startedArgs, isNull);

      // 3) Idle with discovered PC: default source is 平板声音, switching to 测试音 hides hint
      await tester.pumpWidget(
        buildAndroidSend(
          snap: _snapshot(state: 'Idle', platform: 'android'),
          receivers: const [pc],
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      await tester.ensureVisible(find.text('发送声音'));
      await tester.tap(find.text('发送声音'));
      await tester.pump();
      expect(startedArgs, (pc, ReverseAudioSource.androidPlayback));

      startedArgs = null;
      await tester.ensureVisible(find.text('测试音'));
      await tester.tap(find.text('测试音'));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text(playbackHint), findsNothing);
      expect(find.text('发送测试音'), findsOneWidget);
      await tester.ensureVisible(find.text('发送测试音'));
      await tester.tap(find.text('发送测试音'));
      await tester.pump();
      expect(startedArgs, (pc, ReverseAudioSource.testTone));

      // 4) Sending android_playback: status shows 正在发送平板声音, hides receiver-only rows;
      //    light mode + 1.35x scale at 360px
      await tester.pumpWidget(
        buildAndroidSend(
          snap: _snapshot(
            state: 'Sending',
            platform: 'android',
            role: 'sender',
            captureMode: 'AndroidPlayback',
            peerName: 'Studio PC',
            peerAddr: '192.168.31.10:19480',
            srcSampleRate: 48000,
            packetsSent: 3450,
            rttMs: 4.2,
            underruns: 5,
            outputLatencyMs: 7.5,
            latJitterBufferMs: 12.0,
            estimatedE2ELatencyMs: 21.5,
          ),
          receivers: const [pc],
          activePubkey: pc.pubkeyB64,
          textScale: 1.35,
          brightness: Brightness.light,
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.descendant(of: cardFinder, matching: find.text('正在发送平板声音')),
        findsAtLeastNWidgets(1),
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('停止')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('目标电脑')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('采集采样率')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('48 kHz')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('已发包')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('3450')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('网络往返')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('4.2 ms')),
        findsOneWidget,
      );
      // Receiver-only rows must not appear in sender card
      expect(
        find.descendant(of: cardFinder, matching: find.text('欠载')),
        findsNothing,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('输出延迟')),
        findsNothing,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('抖动缓冲')),
        findsNothing,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('预估端到端')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('停止'));
      await tester.tap(find.text('停止'));
      await tester.pump();
      expect(stopCalls, 1);

      // 5) Sending test_tone & Reconnecting: status shows 正在发送测试音 / 正在重连, no receiver rows
      await tester.pumpWidget(
        buildAndroidSend(
          snap: _snapshot(
            state: 'Sending',
            platform: 'android',
            role: 'sender',
            captureMode: 'TestTone',
            peerName: 'Studio PC',
            peerAddr: '192.168.31.10:19480',
            underruns: 2,
            outputLatencyMs: 8.5,
            latJitterBufferMs: 11.0,
            estimatedE2ELatencyMs: 24.0,
          ),
          receivers: const [pc],
          activePubkey: pc.pubkeyB64,
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.descendant(of: cardFinder, matching: find.text('正在发送测试音')),
        findsAtLeastNWidgets(1),
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('欠载')),
        findsNothing,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('输出延迟')),
        findsNothing,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('抖动缓冲')),
        findsNothing,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('预估端到端')),
        findsNothing,
      );

      await tester.pumpWidget(
        buildAndroidSend(
          snap: _snapshot(
            state: 'Reconnecting',
            platform: 'android',
            role: 'sender',
            captureMode: 'AndroidPlayback',
            peerName: 'Studio PC',
            underruns: 2,
            outputLatencyMs: 8.5,
            latJitterBufferMs: 11.0,
            estimatedE2ELatencyMs: 24.0,
          ),
          receivers: const [pc],
          activePubkey: pc.pubkeyB64,
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.descendant(of: cardFinder, matching: find.text('正在重连')),
        findsAtLeastNWidgets(1),
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('欠载')),
        findsNothing,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('输出延迟')),
        findsNothing,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('抖动缓冲')),
        findsNothing,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.text('预估端到端')),
        findsNothing,
      );

      // 6) Awaiting pairing on PC shows SAS code and allows stopping
      await tester.pumpWidget(
        buildAndroidSend(
          snap: _snapshot(
            state: 'Idle',
            platform: 'android',
            awaitingPairConfirmation: const FfiAwaitingPair(
              name: 'Studio PC',
              sasCode: '482-915',
            ),
          ),
          receivers: const [pc],
          activePubkey: pc.pubkeyB64,
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('482-915'), findsAtLeastNWidgets(1));
      expect(find.text('等待电脑确认'), findsOneWidget);
      expect(find.text('停止'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DashboardRoleBar switches when idle, locks while running on both platforms, and respects touch targets',
    (tester) async {
      String? switchedTo;

      Widget buildBar({
        required bool isAndroid,
        required String role,
        required FfiEngineSnapshot snapshot,
        required Size size,
        bool busy = false,
      }) => _wrap(
        size: size,
        textScale: 1.35,
        child: DashboardRoleBar(
          role: role,
          isAndroid: isAndroid,
          snapshot: snapshot,
          busy: busy,
          onRoleChanged: (next) => switchedTo = next,
        ),
      );

      // Windows desktop idle: 36px touch target, switches to receive
      await tester.binding.setSurfaceSize(const Size(900, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        buildBar(
          isAndroid: false,
          role: 'send',
          snapshot: _snapshot(state: 'Idle', platform: 'windows'),
          size: const Size(900, 600),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));

      final receivePressDesktop = find
          .ancestor(of: find.text('接收'), matching: find.byType(PressSurface))
          .first;
      expect(
        tester.getSize(receivePressDesktop).height,
        greaterThanOrEqualTo(36),
      );
      await tester.tap(find.text('接收'));
      await tester.pump();
      expect(switchedTo, 'receive');

      // Windows sending active: locked with hint, tap does not fire
      switchedTo = null;
      await tester.pumpWidget(
        buildBar(
          isAndroid: false,
          role: 'send',
          snapshot: _snapshot(state: 'Sending', platform: 'windows'),
          size: const Size(900, 600),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('发送运行中 · 请先停止当前连接再切换'), findsOneWidget);
      await tester.tap(find.text('接收'));
      await tester.pump();
      expect(switchedTo, isNull);

      // Android mobile idle: 44dp touch target, switches to send
      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpWidget(
        buildBar(
          isAndroid: true,
          role: 'receive',
          snapshot: _snapshot(state: 'Idle', platform: 'android'),
          size: const Size(390, 844),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      final sendPressMobile = find
          .ancestor(of: find.text('发送'), matching: find.byType(PressSurface))
          .first;
      expect(tester.getSize(sendPressMobile).height, greaterThanOrEqualTo(44));
      await tester.tap(find.text('发送'));
      await tester.pump();
      expect(switchedTo, 'send');

      // Android receiving active & UDP probe active: locked with clear hints
      switchedTo = null;
      await tester.pumpWidget(
        buildBar(
          isAndroid: true,
          role: 'receive',
          snapshot: _snapshot(state: 'ReceivingStreaming', platform: 'android'),
          size: const Size(390, 844),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('接收运行中 · 请先停止当前连接再切换'), findsOneWidget);
      await tester.tap(find.text('发送'));
      await tester.pump();
      expect(switchedTo, isNull);

      await tester.pumpWidget(
        buildBar(
          isAndroid: true,
          role: 'receive',
          snapshot: _snapshot(state: 'UdpProbeReceiving', platform: 'android'),
          size: const Size(390, 844),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('UDP 探针运行中 · 请先停止探针再切换'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ReverseTransferCard + ReverseSenderController enforces playback capture call order, rollback, error banners, and revocation cleanup',
    (tester) async {
      const pc = FfiDiscoveredReceiver(
        fullname: 'Studio-PC._driftless._tcp.local.',
        name: 'Studio PC',
        host: '192.168.31.10',
        port: 19480,
        fingerprint: 'AB12-CD34',
        pubkeyB64: 'pk-win',
        trusted: true,
      );

      final calls = <String>[];
      final banners = <({String message, BannerLevel level})>[];
      Object? captureError;
      Object? senderError;

      final controller = ReverseSenderController(
        startPlaybackCapture: () async {
          calls.add('startPlaybackCapture');
          if (captureError != null) throw captureError;
          return 48000;
        },
        stopPlaybackCapture: () async {
          calls.add('stopPlaybackCapture');
        },
        startAudioSender:
            ({
              required targetHost,
              required port,
              required captureMode,
              required sampleFormat,
              expectedPeerPubkeyB64,
              required redundancyMode,
            }) async {
              calls.add(
                'startAudioSender($captureMode,$sampleFormat,$redundancyMode)',
              );
              if (senderError != null) throw senderError;
            },
        stopEngine: () async {
          calls.add('stopEngine');
        },
        onBanner: (message, {required level}) =>
            banners.add((message: message, level: level)),
      );

      var selectedSource = ReverseAudioSource.androidPlayback;
      var snap = _snapshot(state: 'Idle', platform: 'android');
      String? activePubkey;
      late StateSetter hostSetState;

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrap(
          size: const Size(412, 915),
          child: StatefulBuilder(
            builder: (context, setState) {
              hostSetState = setState;
              return ReverseTransferCard(
                isAndroid: true,
                snapshot: snap,
                localIps: const ['192.168.31.168'],
                discoveredReceivers: const [pc],
                activeTargetPubkey: activePubkey,
                selectedSource: selectedSource,
                onSourceChanged: (next) =>
                    setState(() => selectedSource = next),
                onStartSender: (receiver, source) {
                  unawaited(() async {
                    final ok = await controller.start(
                      receiver: receiver,
                      source: source,
                      switching: false,
                    );
                    if (ok) {
                      hostSetState(() {
                        activePubkey = receiver.pubkeyB64;
                        snap = _snapshot(
                          state: 'Sending',
                          platform: 'android',
                          role: 'sender',
                          captureMode: source == ReverseAudioSource.androidPlayback
                              ? 'AndroidPlayback'
                              : 'TestTone',
                          peerName: receiver.name,
                        );
                      });
                    }
                  }());
                },
                onStopSender: () {
                  unawaited(() async {
                    await controller.stop(
                      cancellingPair: false,
                      snapshotCaptureMode: snap.captureMode,
                    );
                    hostSetState(() {
                      activePubkey = null;
                      snap = _snapshot(state: 'Idle', platform: 'android');
                    });
                  }());
                },
              );
            },
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      // 1) Default 平板声音: startPlaybackCapture -> startAudioSender(android_playback), then stop: stopEngine -> stopPlaybackCapture
      await tester.tap(find.text('发送声音'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(calls, [
        'startPlaybackCapture',
        'startAudioSender(android_playback,f32,off)',
      ]);
      expect(banners.last.level, BannerLevel.success);
      expect(find.text('正在发送平板声音'), findsAtLeastNWidgets(1));

      calls.clear();
      await tester.tap(find.text('停止'));
      await tester.pumpAndSettle();

      expect(calls, ['stopEngine', 'stopPlaybackCapture']);

      // 2) startAudioSender fails after startPlaybackCapture -> must call stopPlaybackCapture
      calls.clear();
      banners.clear();
      senderError = StateError('connection refused');
      await tester.tap(find.text('发送声音'));
      await tester.pumpAndSettle();

      expect(calls, [
        'startPlaybackCapture',
        'startAudioSender(android_playback,f32,off)',
        'stopPlaybackCapture',
      ]);
      expect(banners.last.level, BannerLevel.warning);
      senderError = null;

      // 3) startPlaybackCapture errors: PROJECTION_DENIED / CAPTURE_CANCELLED -> warning; others -> error
      for (final code in ['PROJECTION_DENIED', 'CAPTURE_CANCELLED']) {
        calls.clear();
        banners.clear();
        captureError = PlatformException(code: code, message: '用户未同意屏幕采集 ($code)');
        await tester.tap(find.text('发送声音'));
        await tester.pumpAndSettle();

        expect(calls, ['startPlaybackCapture']);
        expect(banners, hasLength(1));
        expect(banners.single.message, '用户未同意屏幕采集 ($code)');
        expect(banners.single.level, BannerLevel.warning);
      }

      for (final code in [
        'RECORD_AUDIO_DENIED',
        'CAPTURE_BUSY',
        'CAPTURE_START_FAILED',
        'SERVICE_ERROR',
      ]) {
        calls.clear();
        banners.clear();
        captureError = PlatformException(code: code, message: '采集错误 ($code)');
        await tester.tap(find.text('发送声音'));
        await tester.pumpAndSettle();

        expect(calls, ['startPlaybackCapture']);
        expect(banners, hasLength(1));
        expect(banners.single.message, '采集错误 ($code)');
        expect(banners.single.level, BannerLevel.error);
      }
      captureError = null;

      // 4) Switch to 测试音: skips startPlaybackCapture and stopPlaybackCapture
      calls.clear();
      banners.clear();
      await tester.tap(find.text('测试音'));
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('发送测试音'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(calls, ['startAudioSender(test_tone,f32,off)']);
      expect(find.text('正在发送测试音'), findsAtLeastNWidgets(1));

      calls.clear();
      await tester.tap(find.text('停止'));
      await tester.pumpAndSettle();

      expect(calls, ['stopEngine']);

      // 5) Unexpected mid-stream revocation releases playback capture and surfaces lastError banner
      calls.clear();
      banners.clear();
      await tester.tap(find.text('平板声音').last);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('发送声音'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      calls.clear();
      banners.clear();
      await controller.handleUnexpectedStop(
        lastError: '屏幕录制授权已被系统收回',
        previousCaptureMode: 'AndroidPlayback',
      );
      expect(calls, ['stopPlaybackCapture']);
      expect(banners, hasLength(1));
      expect(banners.single.message, '屏幕录制授权已被系统收回');
      expect(banners.single.level, BannerLevel.warning);
    },
  );

  testWidgets(
    'TransportModeSwitch handles immediate, pre-selected, unavailable, active, and locked states with touch targets',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var usbTaps = 0;
      var lanTaps = 0;
      DeviceTransportMode? changedTo;

      // 1) Immediate mode (dashboard): idle both available
      await tester.pumpWidget(
        _wrap(
          size: const Size(600, 400),
          child: Center(
            child: TransportModeSwitch(
              usbAvailable: true,
              lanAvailable: true,
              onUsb: () => usbTaps++,
              onLan: () => lanTaps++,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        tester.getSize(
          find.ancestor(of: find.text('有线'), matching: find.byType(PressSurface)).first,
        ).height,
        greaterThanOrEqualTo(36),
      );
      await tester.tap(find.text('有线'));
      await tester.tap(find.text('无线'));
      expect(usbTaps, 1);
      expect(lanTaps, 1);

      // 2) Active USB mode: tapping 有线 is a no-op, tapping 无线 triggers onLan
      usbTaps = 0;
      lanTaps = 0;
      await tester.pumpWidget(
        _wrap(
          size: const Size(600, 400),
          child: Center(
            child: TransportModeSwitch(
              usbAvailable: true,
              lanAvailable: true,
              active: DeviceTransportMode.usb,
              isReconnecting: true,
              onUsb: () => usbTaps++,
              onLan: () => lanTaps++,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('有线'));
      await tester.tap(find.text('无线'));
      expect(usbTaps, 0);
      expect(lanTaps, 1);

      // 3) Pre-start selection mode (Android 44dp touch target): selected USB -> tap LAN calls onChanged
      await tester.pumpWidget(
        _wrap(
          size: const Size(600, 400),
          child: Center(
            child: TransportModeSwitch(
              usbAvailable: true,
              lanAvailable: true,
              selected: DeviceTransportMode.usb,
              minHeight: 44,
              onChanged: (mode) => changedTo = mode,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        tester.getSize(
          find.ancestor(of: find.text('无线'), matching: find.byType(PressSurface)).first,
        ).height,
        greaterThanOrEqualTo(44),
      );
      await tester.tap(find.text('有线'));
      expect(changedTo, isNull);
      await tester.tap(find.text('无线'));
      expect(changedTo, DeviceTransportMode.lan);

      // 4) Locked (`enabled: false`) or unavailable segment blocks taps
      changedTo = null;
      await tester.pumpWidget(
        _wrap(
          size: const Size(600, 400),
          child: Center(
            child: TransportModeSwitch(
              usbAvailable: true,
              lanAvailable: true,
              selected: DeviceTransportMode.usb,
              enabled: false,
              onChanged: (mode) => changedTo = mode,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('无线'));
      expect(changedTo, isNull);

      await tester.pumpWidget(
        _wrap(
          size: const Size(600, 400),
          child: Center(
            child: TransportModeSwitch(
              usbAvailable: false,
              lanAvailable: true,
              selected: DeviceTransportMode.lan,
              onChanged: (mode) => changedTo = mode,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('有线'));
      expect(changedTo, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ReverseTransferCard Android send handles USB available/unavailable/untrusted/offline trusted PCs and stops probing while sending or hidden',
    (tester) async {
      const trustedPc = FfiDiscoveredReceiver(
        fullname: 'Studio-PC._driftless._tcp.local.',
        name: 'Studio PC',
        host: '192.168.31.10',
        port: 19480,
        fingerprint: 'AB12-CD34',
        pubkeyB64: 'pk-studio',
        trusted: true,
      );
      const untrustedPc = FfiDiscoveredReceiver(
        fullname: 'Guest-PC._driftless._tcp.local.',
        name: 'Guest PC',
        host: '192.168.31.11',
        port: 19480,
        fingerprint: 'EF56-7890',
        pubkeyB64: 'pk-guest',
        trusted: false,
      );
      final offlineTrustedPeer = FfiTrustedPeer(
        pubkeyB64: 'pk-offline',
        fingerprint: '9988-7766',
        name: 'Desk PC',
        pairedAtEpochSecs: BigInt.zero,
        lastSeenEpochSecs: BigInt.zero,
      );

      var usbReady = false;
      var probeCalls = 0;
      (ReverseSendTarget, ReverseAudioSource)? started;

      Future<bool> probe() async {
        probeCalls++;
        return usbReady;
      }

      Widget buildPanel({
        required FfiEngineSnapshot snap,
        bool busy = false,
        String? activePubkey,
      }) => _wrap(
        size: const Size(412, 915),
        child: ReverseTransferCard(
          isAndroid: true,
          snapshot: snap,
          localIps: const ['192.168.31.168'],
          discoveredReceivers: const [trustedPc, untrustedPc],
          trustedPeers: [offlineTrustedPeer],
          probeUsbReverse: probe,
          busy: busy,
          activeTargetPubkey: activePubkey,
          onStartTarget: (target, source) => started = (target, source),
          onStopSender: () {},
          onRefreshDiscovery: () {},
        ),
      );

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 1) USB unavailable: no USB switch, offline trusted PC hidden, tap sends over LAN
      await tester.pumpWidget(
        buildPanel(snap: _snapshot(state: 'Idle', platform: 'android')),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(probeCalls, 1);
      expect(find.byType(TransportModeSwitch), findsNothing);
      expect(find.text('Desk PC'), findsNothing);
      expect(find.text('Studio PC'), findsOneWidget);
      expect(find.text('Guest PC'), findsOneWidget);

      await tester.ensureVisible(find.text('发送声音').first);
      await tester.tap(find.text('发送声音').first);
      await tester.pump();
      expect(
        started,
        (const ReverseLanTarget(trustedPc), ReverseAudioSource.androidPlayback),
      );

      // 2) Probe turns true at next 0.5 Hz tick: trusted discovered PC + offline trusted PC get USB switch; untrusted PC does not
      usbReady = true;
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 50));

      expect(probeCalls, greaterThanOrEqualTo(2));
      expect(find.text('Desk PC'), findsOneWidget);
      expect(find.text('USB 直连 · 9988-7766'), findsOneWidget);
      expect(find.byType(TransportModeSwitch), findsNWidgets(2));

      // Default mode on Studio PC is USB -> tapping 发送声音 starts ReverseUsbLoopbackTarget
      started = null;
      await tester.ensureVisible(find.text('发送声音').first);
      await tester.tap(find.text('发送声音').first);
      await tester.pump();
      expect(
        started,
        (
          const ReverseUsbLoopbackTarget(
            pubkeyB64: 'pk-studio',
            name: 'Studio PC',
          ),
          ReverseAudioSource.androidPlayback,
        ),
      );

      // Switch Studio PC to 无线 -> tapping 发送声音 starts ReverseLanTarget
      started = null;
      await tester.ensureVisible(find.text('无线').first);
      await tester.tap(find.text('无线').first);
      await tester.pump();
      await tester.tap(find.text('发送声音').first);
      await tester.pump();
      expect(
        started,
        (const ReverseLanTarget(trustedPc), ReverseAudioSource.androidPlayback),
      );

      // Offline trusted Desk PC only allows USB -> tapping its 发送声音 starts USB loopback
      started = null;
      await tester.ensureVisible(find.text('Desk PC'));
      await tester.tap(find.text('发送声音').last);
      await tester.pump();
      expect(
        started,
        (
          const ReverseUsbLoopbackTarget(
            pubkeyB64: 'pk-offline',
            name: 'Desk PC',
          ),
          ReverseAudioSource.androidPlayback,
        ),
      );

      // 3) While sending over USB: hero & telemetry show USB, switch is locked, probe stops completely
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
          activePubkey: 'pk-studio',
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      final countWhileSending = probeCalls;
      expect(find.text('USB'), findsAtLeastNWidgets(1));
      expect(find.text('正在发送平板声音 · USB'), findsOneWidget);
      expect(find.text('连接方式'), findsOneWidget);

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

      // 5) Returning to Idle resumes probing, and removing panel stops probing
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
    'ReverseSenderController starts USB loopback with trusted pubkey and rolls back capture on identity mismatch',
    (tester) async {
      final calls = <String>[];
      final banners = <({String message, BannerLevel level})>[];
      Object? loopbackError;

      final controller = ReverseSenderController(
        startPlaybackCapture: () async {
          calls.add('startPlaybackCapture');
          return 48000;
        },
        stopPlaybackCapture: () async {
          calls.add('stopPlaybackCapture');
        },
        startAudioSender:
            ({
              required targetHost,
              required port,
              required captureMode,
              required sampleFormat,
              expectedPeerPubkeyB64,
              required redundancyMode,
            }) async {
              calls.add('startAudioSender');
            },
        startLoopbackAudioSender:
            ({
              required captureMode,
              required sampleFormat,
              required expectedPeerPubkeyB64,
            }) async {
              calls.add(
                'startLoopbackAudioSender($captureMode,$sampleFormat,$expectedPeerPubkeyB64)',
              );
              if (loopbackError != null) throw loopbackError;
            },
        stopEngine: () async => calls.add('stopEngine'),
        onBanner: (message, {required level}) =>
            banners.add((message: message, level: level)),
      );

      const usbTarget = ReverseUsbLoopbackTarget(
        pubkeyB64: 'pk-studio',
        name: 'Studio PC',
      );

      // 1) Success with android_playback over USB
      final ok = await controller.start(
        target: usbTarget,
        source: ReverseAudioSource.androidPlayback,
        switching: false,
      );
      expect(ok, isTrue);
      expect(calls, [
        'startPlaybackCapture',
        'startLoopbackAudioSender(android_playback,f32,pk-studio)',
      ]);
      expect(banners.last.level, BannerLevel.success);
      expect(banners.last.message, contains('USB'));

      // 2) Mismatched-identity error rolls back playback capture and shows engine message
      calls.clear();
      banners.clear();
      loopbackError = '接收端身份公钥不匹配，已中止连接';
      final mismatchOk = await controller.start(
        target: usbTarget,
        source: ReverseAudioSource.androidPlayback,
        switching: false,
      );
      expect(mismatchOk, isFalse);
      expect(calls, [
        'startPlaybackCapture',
        'startLoopbackAudioSender(android_playback,f32,pk-studio)',
        'stopPlaybackCapture',
      ]);
      expect(banners.last.level, BannerLevel.warning);
      expect(banners.last.message, contains('接收端身份公钥不匹配，已中止连接'));

      // 3) testTone over USB skips playback capture
      calls.clear();
      banners.clear();
      loopbackError = null;
      final toneOk = await controller.start(
        target: usbTarget,
        source: ReverseAudioSource.testTone,
        switching: false,
      );
      expect(toneOk, isTrue);
      expect(calls, ['startLoopbackAudioSender(test_tone,f32,pk-studio)']);
    },
  );

  testWidgets(
    'ReverseTransferCard Windows receive displays USB ready/error/hint rows, USB active tag without selector, and rejects port 19482',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(portCtrl.dispose);

      var toggles = 0;

      Widget buildWin(FfiEngineSnapshot snap) => _wrap(
        size: const Size(1280, 900),
        child: ReverseTransferCard(
          isAndroid: false,
          snapshot: snap,
          localIps: const ['192.168.31.10'],
          receiverPortController: portCtrl,
          usbDevices: const [
            FfiUsbDevice(
              serial: 'SER-1',
              model: '23046RP50C',
              state: 'device',
              knownName: '平板 A',
              lanIps: [],
            ),
            FfiUsbDevice(
              serial: 'SER-2',
              model: 'Pixel Tablet',
              state: 'device',
              lanIps: [],
            ),
          ],
          usbDeviceNames: const {'SER-1': '客厅平板'},
          onToggleReceiver: () => toggles++,
        ),
      );

      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 1) Idle: no USB hint row; entering reserved port 19482 shows warning and disables start
      await tester.pumpWidget(buildWin(_snapshot(state: 'Idle')));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('用数据线连接平板并开启 USB 调试，即可走 USB'), findsNothing);
      expect(find.byType(TransportModeSwitch), findsNothing);

      portCtrl.text = '19482';
      await tester.pump();
      expect(find.text('19482 被 USB 通道保留，请换一个端口'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('开启接收'), warnIfMissed: false);
      await tester.pump();
      expect(toggles, 0);

      portCtrl.text = '19480';
      await tester.pump();
      expect(find.text('19482 被 USB 通道保留，请换一个端口'), findsNothing);

      // 2) ReceivingWaiting without USB device or error: shows one-line hint
      await tester.pumpWidget(
        buildWin(_snapshot(state: 'ReceivingWaiting', role: 'receiver')),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('USB 连接'), findsOneWidget);
      expect(find.text('用数据线连接平板并开启 USB 调试，即可走 USB'), findsOneWidget);
      expect(find.byType(TransportModeSwitch), findsNothing);

      // 3) ReceivingWaiting with usbReverseError: shows quiet warning with plain prefix
      await tester.pumpWidget(
        buildWin(
          _snapshot(
            state: 'ReceivingWaiting',
            role: 'receiver',
            usbReverseError: '未找到 adb 服务',
          ),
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
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        find.text('USB 已就绪 · 客厅平板、Pixel Tablet、SER-3'),
        findsOneWidget,
      );

      // 5) ReceivingStreaming over USB: hero & metrics show USB tag instead of 局域网, still no transport selector
      await tester.pumpWidget(
        buildWin(
          _snapshot(
            state: 'ReceivingStreaming',
            role: 'receiver',
            transportMode: 'usb_tcp',
            peerName: '客厅平板',
            usbReverseReady: const ['SER-1'],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('USB'), findsNWidgets(2));
      expect(find.text('局域网'), findsNothing);
      expect(find.text('USB 已就绪 · 客厅平板'), findsOneWidget);
      expect(find.byType(TransportModeSwitch), findsNothing);

      // 6) ReceivingStreaming over LAN: hero & metrics show 局域网 instead of USB tag
      await tester.pumpWidget(
        buildWin(
          _snapshot(
            state: 'ReceivingStreaming',
            role: 'receiver',
            transportMode: 'udp',
            peerName: '客厅平板',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('局域网'), findsNWidgets(2));
      expect(find.text('USB'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DiagnosticsView firewall card renders all verdicts, profile chips, placement before UDP probe, checks once without polling, and hides on Android',
    (tester) async {
      final udpPort = TextEditingController(text: '19480');
      addTearDown(udpPort.dispose);

      await tester.binding.setSurfaceSize(const Size(1280, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 1) Android hides the card completely and never invokes checkFirewall
      var androidCheckCalls = 0;
      await tester.pumpWidget(
        _wrap(
          size: const Size(1280, 960),
          child: DiagnosticsView(
            snapshot: _snapshot(platform: 'android'),
            instanceId: BigInt.from(42),
            localIps: const ['192.168.31.168'],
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
            onCheckFirewall: () async {
              androidCheckCalls++;
              return const FfiFirewallStatus(
                verdict: 'unsupported',
                exePath: '',
                profiles: [],
              );
            },
            onFixFirewall: () async =>
                const FfiFirewallFixResult(outcome: 'failed'),
            onRemoveFirewallRule: () async =>
                const FfiFirewallFixResult(outcome: 'failed'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('入站防火墙'), findsNothing);
      expect(androidCheckCalls, 0);

      // 2) Windows: verify placement before UDP probe, single check on open (no polling),
      //    and each verdict's copy/pill/chips/actions
      final cases = <({
        String verdict,
        List<String> profiles,
        String expectedPill,
        String expectedCopy,
        List<String> expectedChips,
        bool showsFix,
        bool showsRemove,
      })>[
        (
          verdict: 'ok',
          profiles: const ['Private', 'Public'],
          expectedPill: '已放行',
          expectedCopy: '已放行，平板可以连接到这台电脑',
          expectedChips: const ['专用', '公用'],
          showsFix: false,
          showsRemove: true,
        ),
        (
          verdict: 'no_allow_for_profile',
          profiles: const ['Public'],
          expectedPill: '未放行',
          expectedCopy: '当前网络（公用）没有放行 Driftless，平板可能连不上',
          expectedChips: const ['公用'],
          showsFix: true,
          showsRemove: false,
        ),
        (
          verdict: 'blocked',
          profiles: const ['Private'],
          expectedPill: '已拦截',
          expectedCopy: 'Driftless 被防火墙明确拦截，平板无法通过 Wi-Fi 连接',
          expectedChips: const ['专用'],
          showsFix: true,
          showsRemove: false,
        ),
        (
          verdict: 'policy_managed',
          profiles: const ['Domain'],
          expectedPill: '策略管理',
          expectedCopy: '防火墙由组织策略管理，无法在这里修改',
          expectedChips: const ['域'],
          showsFix: false,
          showsRemove: false,
        ),
        (
          verdict: 'off',
          profiles: const ['Private'],
          expectedPill: '已关闭',
          expectedCopy: '防火墙已关闭，不会拦截',
          expectedChips: const ['专用'],
          showsFix: false,
          showsRemove: false,
        ),
        (
          verdict: 'unknown',
          profiles: const [],
          expectedPill: '未知',
          expectedCopy: '无法判断（可能使用第三方防火墙），连接不上时请手动放行 Driftless',
          expectedChips: const [],
          showsFix: true,
          showsRemove: false,
        ),
        (
          verdict: 'unsupported',
          profiles: const [],
          expectedPill: '不支持',
          expectedCopy: '当前系统不支持 Windows 防火墙检查',
          expectedChips: const [],
          showsFix: false,
          showsRemove: false,
        ),
      ];

      for (final testCase in cases) {
        var checkCalls = 0;
        var fixCalls = 0;
        var removeCalls = 0;
        final controller = FirewallController(
          checkFirewall: () async {
            checkCalls++;
            return FfiFirewallStatus(
              verdict: testCase.verdict,
              exePath: r'C:\Driftless\driftless.exe',
              profiles: testCase.profiles,
            );
          },
          fixFirewall: () async {
            fixCalls++;
            return const FfiFirewallFixResult(outcome: 'cancelled');
          },
          removeFirewallRule: () async {
            removeCalls++;
            return const FfiFirewallFixResult(outcome: 'cancelled');
          },
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _wrap(
            size: const Size(1280, 960),
            child: DiagnosticsView(
              key: ValueKey('diag_${testCase.verdict}'),
              snapshot: _snapshot(platform: 'windows'),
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
              onExportLatencyTrace: () async => '',
              firewallController: controller,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Checked exactly once on open, and does not poll over time
        expect(checkCalls, 1, reason: 'verdict=${testCase.verdict}');
        await tester.pump(const Duration(seconds: 30));
        expect(checkCalls, 1, reason: 'no polling for ${testCase.verdict}');

        final fwCard = find
            .ancestor(of: find.text('入站防火墙'), matching: find.byType(SectionCard))
            .first;
        final hwCard = find
            .ancestor(of: find.text('音频硬件探测'), matching: find.byType(SectionCard))
            .first;
        final udpCard = find
            .ancestor(of: find.text('UDP 抖动探针'), matching: find.byType(SectionCard))
            .first;
        expect(
          tester.getRect(fwCard).top,
          greaterThanOrEqualTo(tester.getRect(hwCard).bottom),
        );
        expect(
          tester.getRect(udpCard).top,
          greaterThanOrEqualTo(tester.getRect(fwCard).bottom),
        );

        expect(
          find.descendant(of: fwCard, matching: find.text(testCase.expectedPill)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: fwCard, matching: find.text(testCase.expectedCopy)),
          findsOneWidget,
        );
        for (final chip in testCase.expectedChips) {
          expect(
            find.descendant(of: fwCard, matching: find.text(chip)),
            findsOneWidget,
          );
        }
        expect(
          find.descendant(of: fwCard, matching: find.text('一键放行')),
          testCase.showsFix ? findsOneWidget : findsNothing,
        );
        expect(
          find.descendant(of: fwCard, matching: find.text('移除放行规则')),
          testCase.showsRemove ? findsOneWidget : findsNothing,
        );
        if (testCase.showsFix) {
          expect(
            find.descendant(
              of: fwCard,
              matching: find.textContaining('系统权限确认'),
            ),
            findsOneWidget,
          );
        }

        // Controller guards fix/remove on disabled verdicts
        if (!testCase.showsFix && !testCase.showsRemove) {
          await controller.fix();
          await controller.remove();
          expect(fixCalls, 0);
          expect(removeCalls, 0);
        }

        // Manual refresh icon button re-checks once and meets Windows >= 36px touch target
        final refreshBtn = find.descendant(
          of: fwCard,
          matching: find.byTooltip('重新检查'),
        );
        expect(refreshBtn, findsOneWidget);
        expect(tester.getSize(refreshBtn).height, greaterThanOrEqualTo(36));
        expect(tester.getSize(refreshBtn).width, greaterThanOrEqualTo(36));
        await tester.ensureVisible(refreshBtn);
        await tester.tap(refreshBtn);
        await tester.pump();
        expect(checkCalls, 2);
      }
    },
  );

  testWidgets(
    'FirewallCard handles busy progress state and applied, cancelled, failed, and removed outcomes via fake callbacks',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var checkCalls = 0;
      var fixCalls = 0;
      var removeCalls = 0;
      late Future<FfiFirewallFixResult> Function() fixHandler;
      late Future<FfiFirewallFixResult> Function() removeHandler;

      final controller = FirewallController(
        checkFirewall: () async {
          checkCalls++;
          return const FfiFirewallStatus(
            verdict: 'no_allow_for_profile',
            exePath: r'C:\Driftless\driftless.exe',
            profiles: ['Public'],
          );
        },
        fixFirewall: () {
          fixCalls++;
          return fixHandler();
        },
        removeFirewallRule: () {
          removeCalls++;
          return removeHandler();
        },
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrap(
          size: const Size(1000, 800),
          child: FirewallCard(controller: controller),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(checkCalls, 1);
      expect(find.text('未放行'), findsOneWidget);
      expect(find.text('一键放行'), findsOneWidget);

      // 1) In-flight fix shows progress, disables buttons, then handles `cancelled`
      final cancelCompleter = Completer<FfiFirewallFixResult>();
      fixHandler = () => cancelCompleter.future;

      await tester.tap(find.text('一键放行'));
      await tester.pump();

      expect(fixCalls, 1);
      expect(find.text('正在放行…'), findsOneWidget);
      expect(find.byType(ActivityIndicator), findsOneWidget);

      // Double-tap and refresh tap while busy are ignored
      await tester.tap(find.text('正在放行…'), warnIfMissed: false);
      await tester.tap(find.byTooltip('重新检查'), warnIfMissed: false);
      await tester.pump();
      expect(fixCalls, 1);
      expect(checkCalls, 1);

      cancelCompleter.complete(const FfiFirewallFixResult(outcome: 'cancelled'));
      await tester.pumpAndSettle();

      expect(find.text('已取消，没有做任何改动'), findsOneWidget);
      expect(find.text('未放行'), findsOneWidget);
      expect(find.text('一键放行'), findsOneWidget);

      // 2) `failed` surfaces warning notice with returned message
      fixHandler = () async => const FfiFirewallFixResult(
        outcome: 'failed',
        message: 'Elevated firewall command failed (exit code 1)',
      );
      await tester.tap(find.text('一键放行'));
      await tester.pumpAndSettle();

      expect(fixCalls, 2);
      expect(
        find.text('Elevated firewall command failed (exit code 1)'),
        findsOneWidget,
      );
      expect(find.text('未放行'), findsOneWidget);

      // 3) `applied` updates status from returned status and shows success note + remove action
      fixHandler = () async => const FfiFirewallFixResult(
        outcome: 'applied',
        status: FfiFirewallStatus(
          verdict: 'ok',
          exePath: r'C:\Driftless\driftless.exe',
          profiles: ['Private', 'Public'],
        ),
      );
      await tester.tap(find.text('一键放行'));
      await tester.pumpAndSettle();

      expect(fixCalls, 3);
      expect(find.text('已放行'), findsOneWidget);
      expect(find.text('已放行，平板可以连接到这台电脑'), findsOneWidget);
      expect(find.text('已添加入站放行规则'), findsOneWidget);
      expect(find.text('移除放行规则'), findsOneWidget);
      expect(find.text('一键放行'), findsNothing);

      // 4) `removed` updates status from returned status and shows success note + fix action
      final removeCompleter = Completer<FfiFirewallFixResult>();
      removeHandler = () => removeCompleter.future;

      await tester.tap(find.text('移除放行规则'));
      await tester.pump();

      expect(removeCalls, 1);
      expect(find.text('正在移除…'), findsOneWidget);

      removeCompleter.complete(
        const FfiFirewallFixResult(
          outcome: 'removed',
          status: FfiFirewallStatus(
            verdict: 'no_allow_for_profile',
            exePath: r'C:\Driftless\driftless.exe',
            profiles: ['Public'],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已移除 Driftless 放行规则'), findsOneWidget);
      expect(find.text('未放行'), findsOneWidget);
      expect(find.text('一键放行'), findsOneWidget);
      expect(find.text('移除放行规则'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ReverseTransferCard Windows receive shows firewall waiting hint above metrics only after delay and only for blocking verdicts',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(portCtrl.dispose);

      const hintCopy =
          '还没有设备连接。可能被 Windows 防火墙拦截，可以去「诊断」一键放行，或改用 USB 连接。';

      var diagNavigations = 0;

      Widget buildWinReceive({
        required FfiEngineSnapshot snap,
        String? firewallVerdict,
      }) => _wrap(
        size: const Size(1280, 900),
        child: ReverseTransferCard(
          isAndroid: false,
          snapshot: snap,
          localIps: const ['192.168.31.10'],
          receiverPortController: portCtrl,
          firewallVerdict: firewallVerdict,
          onOpenDiagnostics: () => diagNavigations++,
          onToggleReceiver: () {},
        ),
      );

      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 1) ReceivingWaiting + blocking verdict: hidden before 20 s, visible at 20 s above metrics
      await tester.pumpWidget(
        buildWinReceive(
          snap: _snapshot(state: 'ReceivingWaiting', role: 'receiver'),
          firewallVerdict: 'no_allow_for_profile',
        ),
      );
      await tester.pump(const Duration(seconds: 19));
      expect(find.text(hintCopy), findsNothing);
      expect(find.text('去诊断'), findsNothing);

      await tester.pump(const Duration(seconds: 1));
      expect(find.text(hintCopy), findsOneWidget);
      expect(find.text('去诊断'), findsOneWidget);

      // Positioned above the metrics grid
      final hintRect = tester.getRect(find.text(hintCopy));
      final metricsRect = tester.getRect(find.text('预估端到端'));
      expect(hintRect.bottom, lessThanOrEqualTo(metricsRect.top));

      // Action button meets >= 36px Windows touch target and navigates to Diagnostics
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
          firewallVerdict: 'blocked',
        ),
      );
      await tester.pump();
      expect(find.text(hintCopy), findsNothing);

      // Returning to ReceivingWaiting requires a fresh 20 s wait
      await tester.pumpWidget(
        buildWinReceive(
          snap: _snapshot(state: 'ReceivingWaiting', role: 'receiver'),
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
          firewallVerdict: 'blocked',
        ),
      );
      await tester.pump();
      expect(find.text(hintCopy), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
