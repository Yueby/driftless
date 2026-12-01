import 'dart:async';

import 'package:driftless/src/rust/api.dart';
import 'package:driftless/src/ui/appearance_state.dart';
import 'package:driftless/src/ui/appearance_view.dart';
import 'package:driftless/src/ui/diagnostics_view.dart';
import 'package:driftless/src/ui/glyphs.dart';
import 'package:driftless/src/ui/l10n.dart';
import 'package:driftless/src/ui/settings_view.dart';
import 'package:driftless/src/ui/widgets.dart';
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
  role: role ?? (platform == 'android' ? 'receiver' : 'sender'),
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
  estimatedE2ELatencyMs: estimatedE2ELatencyMs,
  latWireMs: latWireMs,
  latJitterBufferMs: latJitterBufferMs,
  latSinkQueueMs: latSinkQueueMs,
  latResamplerMs: latResamplerMs,
  latOutputMs: latOutputMs,
  latSenderMs: latSenderMs,
  underruns: BigInt.zero,
  overruns: BigInt.zero,
  packetsSent: BigInt.from(1200),
  rmsDbfs: -24,
  peakDbfs: -6,
  aaudioSharingMode: aaudioSharingMode,
  aaudioBurstFrames: aaudioBurstFrames,
  audioPriorityDenied: audioPriorityDenied,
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
}
