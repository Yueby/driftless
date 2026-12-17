import 'package:driftless/src/rust/api.dart';
import 'package:driftless/src/ui/audio_device_auto_stop_view.dart';
import 'package:driftless/src/ui/dashboard_view.dart';
import 'package:driftless/src/ui/device_merge.dart';
import 'package:driftless/src/ui/l10n.dart';
import 'package:driftless/src/ui/settings_view.dart';
import 'package:driftless/src/ui/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

FfiEngineSnapshot _snapshot({
  String state = 'Idle',
  String platform = 'windows',
  bool stopOnAudioDeviceEnabled = false,
}) => FfiEngineSnapshot(
  stopOnAudioDeviceEnabled: stopOnAudioDeviceEnabled,
  instanceId: BigInt.one,
  state: state,
  platform: platform,
  usbReverseReady: const [],
  packetsReceived: BigInt.zero,
  packetsLost: BigInt.zero,
  outOfOrder: BigInt.zero,
  jitterP50Ms: 0.4,
  jitterP99Ms: 0.8,
  jitterMaxMs: 1.5,
  maxGapMs: 2.0,
  reconnectAttempt: 0,
  playbackMuted: false,
  role: platform == 'android' ? 'receiver' : 'sender',
  transportMode: 'udp',
  captureMode: 'process_loopback',
  srcSampleRate: 48000,
  dstSampleRate: 48000,
  channels: 2,
  wireFormat: 'f32',
  formatGen: 1,
  targetBufferMs: 24,
  bufferLevelMs: 16,
  driftPpm: 0,
  rttMs: 2.0,
  outputLatencyMs: 8.0,
  estimatedE2ELatencyMs: 18.0,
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
  audioPriorityDenied: false,
  encrypted: true,
  localDeviceName: 'Studio PC',
  localFingerprint: 'AB12-CD34',
  adaptiveJitterEnabled: true,
  multiDevicePolicy: 'reject_busy',
  adaptiveTargetMs: 24,
  screenOff: false,
  redundancyMode: 'auto',
  redundancyActive: false,
  redundancyRecovered: BigInt.zero,
  qosActive: false,
  isBluetoothRoute: false,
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
    'Windows SettingsView renders compact auto-stop DriftlessNavRow with dynamic summaries, status chips, and hides on Android',
    (tester) async {
      final nameCtrl = TextEditingController();
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(() {
        nameCtrl.dispose();
        portCtrl.dispose();
      });

      const headphoneA = FfiStoredAudioDevice(
        deviceId: 'ep-simgot',
        name: '耳机 (SIMGOT EH500)',
      );
      const headphoneB = FfiStoredAudioDevice(
        deviceId: 'ep-sony',
        name: 'Sony WH-1000XM5 Stereo Headphones',
      );

      var openCount = 0;

      Widget buildSettings({
        required Size size,
        required bool enabled,
        String mode = 'any',
        List<FfiStoredAudioDevice> savedDevices = const [],
        bool streaming = false,
        bool isAndroid = false,
        bool muteLocalOnStream = true,
        double textScale = 1.0,
      }) => _wrap(
        size: size,
        textScale: textScale,
        child: SettingsView(
          isAndroid: isAndroid,
          snapshot: _snapshot(
            state: streaming ? 'Sending' : 'Idle',
            platform: isAndroid ? 'android' : 'windows',
            stopOnAudioDeviceEnabled: enabled,
          ),
          busy: false,
          isReceiverRunning: false,
          isSenderRunning: streaming,
          autoEnterRole: true,
          autoReconnect: true,
          muteLocalOnStream: muteLocalOnStream,
          closeToTray: true,
          launchAtStartup: false,
          pauseOnNoisy: true,
          multiDevicePolicy: 'reject_busy',
          deviceNameController: nameCtrl,
          trustedPeers: const [],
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
          stopOnAudioDeviceEnabled: enabled,
          stopOnAudioDeviceMode: mode,
          stopOnAudioDevices: savedDevices,
          appearanceSummary: '跟随系统 · 天蓝 · 标准玻璃',
          onAutoEnterRoleChanged: (_) {},
          onAutoReconnectChanged: (_) {},
          onMuteLocalOnStreamChanged: (_) {},
          onOpenAutoStopSettings: () => openCount++,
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
          aboutSummary: 'v0.1.0',
          onOpenAbout: () {},
        ),
      );

      await tester.binding.setSurfaceSize(const Size(720, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // State 1: disabled & no devices -> unconfigured summary, no inline controls, no chip.
      await tester.pumpWidget(
        buildSettings(
          size: const Size(720, 900),
          enabled: false,
          savedDevices: const [],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('连入耳机时自动断开'), findsOneWidget);
      expect(find.text('未配置 · 点击选择耳机或播放设备'), findsOneWidget);
      expect(find.text('已开启'), findsNothing);
      expect(find.text('待选设备'), findsNothing);
      expect(find.text('触发方式'), findsNothing);
      expect(find.text('目标耳机 / 播放设备'), findsNothing);

      // State 2a: disabled with saved devices & muteLocalOnStream ON -> reflects local mute accurately.
      await tester.pumpWidget(
        buildSettings(
          size: const Size(720, 900),
          enabled: false,
          muteLocalOnStream: true,
          savedDevices: const [headphoneA, headphoneB],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已暂停 · 已选 2 台（本机已静音）'), findsOneWidget);
      expect(find.text('已开启'), findsNothing);
      expect(find.text('待选设备'), findsNothing);

      // State 2b: disabled with saved devices & muteLocalOnStream OFF -> simultaneous output summary.
      await tester.pumpWidget(
        buildSettings(
          size: const Size(720, 900),
          enabled: false,
          muteLocalOnStream: false,
          savedDevices: const [headphoneA, headphoneB],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已暂停 · 可同时出声 · 已选 2 台'), findsOneWidget);

      // State 3: enabled with 0 devices -> warning「待选设备」chip.
      await tester.pumpWidget(
        buildSettings(
          size: const Size(720, 900),
          enabled: true,
          savedDevices: const [],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已开启 · 尚未选择目标设备'), findsOneWidget);
      expect(find.text('待选设备'), findsOneWidget);

      // State 4: enabled with 1 device (mode = any) while streaming -> remains clickable!
      await tester.pumpWidget(
        buildSettings(
          size: const Size(720, 900),
          enabled: true,
          streaming: true,
          mode: 'any',
          savedDevices: const [headphoneA],
          textScale: 1.25,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已开启 · 耳机 (SIMGOT EH500) · 上线或切换默认'), findsOneWidget);
      expect(find.text('已开启'), findsOneWidget);

      await tester.ensureVisible(find.text('连入耳机时自动断开'));
      await tester.tap(find.text('连入耳机时自动断开'));
      await tester.pump();
      expect(openCount, 1);

      // State 5: enabled with multiple devices (mode = default_only).
      await tester.pumpWidget(
        buildSettings(
          size: const Size(720, 900),
          enabled: true,
          mode: 'default_only',
          savedDevices: const [headphoneA, headphoneB],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已开启 · 耳机 (SIMGOT EH500) 等 2 台 · 仅切为默认'), findsOneWidget);
      expect(find.text('已开启'), findsOneWidget);

      // Android hides the Windows-only auto-stop nav row.
      await tester.pumpWidget(
        buildSettings(
          size: const Size(412, 915),
          enabled: true,
          isAndroid: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('连入耳机时自动断开'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AudioDeviceAutoStopView dedicated page renders rules & device cards, works before enabling, supports historical devices and zero overflow at 390px–1920px @ 1.35x',
    (tester) async {
      const watchable = <FfiWatchableAudioEndpoint>[
        FfiWatchableAudioEndpoint(
          deviceId: 'ep-hp',
          name: 'Sony WH-1000XM5 Stereo Headphones (Long Device Name Test)',
          state: 'active',
          isDefault: true,
          isHeadphoneHint: true,
        ),
        FfiWatchableAudioEndpoint(
          deviceId: 'ep-jack',
          name: 'Realtek 3.5mm 耳机插孔',
          state: 'unplugged',
          isDefault: false,
          isHeadphoneHint: true,
        ),
        FfiWatchableAudioEndpoint(
          deviceId: 'ep-dongle',
          name: '2.4G Wireless Headset Receiver',
          state: 'not_present',
          isDefault: false,
          isHeadphoneHint: false,
        ),
      ];
      const historical = FfiStoredAudioDevice(
        deviceId: 'ep-old',
        name: '已移除的旧蓝牙耳机',
      );

      bool? enabledCallback;
      String? modeCallback;
      FfiStoredAudioDevice? toggledDevice;
      var refreshCount = 0;

      Widget buildSubPage({
        required Size size,
        required bool enabled,
        String mode = 'any',
        List<FfiStoredAudioDevice> selectedDevices = const [],
        List<FfiWatchableAudioEndpoint> endpoints = watchable,
        bool loading = false,
        bool muteLocalOnStream = false,
        String captureMode = 'process_loopback',
        double textScale = 1.0,
      }) => _wrap(
        size: size,
        textScale: textScale,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AdaptivePageScrollView.singleColumnMaxWidth,
            ),
            child: AudioDeviceAutoStopView(
              enabled: enabled,
              mode: mode,
              selectedDevices: selectedDevices,
              watchableEndpoints: endpoints,
              loadingWatchableEndpoints: loading,
              muteLocalOnStream: muteLocalOnStream,
              captureMode: captureMode,
              onEnabledChanged: (v) => enabledCallback = v,
              onModeChanged: (m) => modeCallback = m,
              onToggleDevice: (d) => toggledDevice = d,
              onRefreshWatchableEndpoints: () => refreshCount++,
            ),
          ),
        ),
      );

      await tester.binding.setSurfaceSize(const Size(720, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Disabled state: BOTH cards visible & interactive so users can pre-configure before flipping switch ON!
      // Only active (connected) endpoints appear by default (without redundant「已连接」subtitle);
      // unselected unplugged / not_present endpoints stay hidden.
      await tester.pumpWidget(
        buildSubPage(
          size: const Size(720, 900),
          enabled: false,
          selectedDevices: const [],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('自动断开规则'), findsOneWidget);
      expect(find.text('连入耳机时自动断开'), findsOneWidget);
      expect(find.text('已暂停 · 接入耳机不会断开，可同时出声'), findsOneWidget);
      expect(find.text('自动断开已暂停，可预先勾选目标设备，开启上方开关后立即生效'), findsOneWidget);
      expect(find.text('触发方式'), findsOneWidget);
      expect(find.text('目标耳机 / 播放设备'), findsOneWidget);
      expect(find.text('请至少勾选一个耳机或播放设备，自动断开才会生效'), findsNothing);
      expect(
        find.text('Sony WH-1000XM5 Stereo Headphones (Long Device Name Test)'),
        findsOneWidget,
      );
      expect(find.text('当前默认'), findsOneWidget);
      expect(find.text('已连接'), findsNothing);
      expect(find.text('Realtek 3.5mm 耳机插孔'), findsNothing);
      expect(find.text('2.4G Wireless Headset Receiver'), findsNothing);
      expect(find.text('未插入'), findsNothing);
      expect(find.text('未插电'), findsNothing);
      expect(find.text('未连接'), findsNothing);

      // Disabled with muteLocalOnStream ON reports accurate mute hint.
      await tester.pumpWidget(
        buildSubPage(
          size: const Size(720, 900),
          enabled: false,
          muteLocalOnStream: true,
          captureMode: 'process_loopback',
          selectedDevices: const [],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已暂停 · 已开启本机静音，关闭后可与本机同时出声'), findsOneWidget);

      await tester.tap(find.text('仅切为默认'));
      await tester.pump();
      expect(modeCallback, 'default_only');

      await tester.tap(
        find.text('Sony WH-1000XM5 Stereo Headphones (Long Device Name Test)'),
      );
      await tester.pump();
      expect(
        toggledDevice,
        const FfiStoredAudioDevice(
          deviceId: 'ep-hp',
          name: 'Sony WH-1000XM5 Stereo Headphones (Long Device Name Test)',
        ),
      );

      await tester.tap(find.byTooltip('刷新播放设备'));
      await tester.pump();
      expect(refreshCount, 1);

      // Enabled with empty selection -> calm notice box appears.
      await tester.pumpWidget(
        buildSubPage(
          size: const Size(720, 900),
          enabled: true,
          selectedDevices: const [],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('请至少勾选一个耳机或播放设备，自动断开才会生效'), findsOneWidget);

      // Master switch works (can turn off).
      final masterSwitch = find.byType(Switch);
      expect(masterSwitch, findsOneWidget);
      expect(
        tester.widget<Switch>(masterSwitch).semanticLabel,
        '连入耳机时自动断开',
      );
      await tester.tap(masterSwitch);
      await tester.pump();
      expect(enabledCallback, isFalse);

      // Enabled with connected + selected offline (unplugged & not_present) + historical saved devices.
      // Already-selected offline / missing devices stay visible and uncheckable.
      const savedJack = FfiStoredAudioDevice(
        deviceId: 'ep-jack',
        name: 'Realtek 3.5mm 耳机插孔',
      );
      const savedDongle = FfiStoredAudioDevice(
        deviceId: 'ep-dongle',
        name: '2.4G Wireless Headset Receiver',
      );
      await tester.pumpWidget(
        buildSubPage(
          size: const Size(720, 900),
          enabled: true,
          selectedDevices: const [
            FfiStoredAudioDevice(
              deviceId: 'ep-hp',
              name: 'Sony WH-1000XM5 Stereo Headphones (Long Device Name Test)',
            ),
            savedJack,
            savedDongle,
            historical,
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('请至少勾选一个耳机或播放设备，自动断开才会生效'), findsNothing);
      expect(find.text('已选 4 台'), findsOneWidget);
      expect(find.text('Realtek 3.5mm 耳机插孔'), findsOneWidget);
      expect(find.text('未插入'), findsOneWidget);
      expect(find.text('未插电'), findsNothing);
      expect(find.text('2.4G Wireless Headset Receiver'), findsOneWidget);
      expect(find.text('未连接'), findsOneWidget);
      expect(find.text('已移除的旧蓝牙耳机'), findsOneWidget);
      expect(find.text('历史设备'), findsOneWidget);

      await tester.ensureVisible(find.text('Realtek 3.5mm 耳机插孔'));
      await tester.tap(find.text('Realtek 3.5mm 耳机插孔'));
      await tester.pump();
      expect(toggledDevice, savedJack);

      await tester.ensureVisible(find.text('2.4G Wireless Headset Receiver'));
      await tester.tap(find.text('2.4G Wireless Headset Receiver'));
      await tester.pump();
      expect(toggledDevice, savedDongle);

      await tester.ensureVisible(find.text('已移除的旧蓝牙耳机'));
      await tester.tap(find.text('已移除的旧蓝牙耳机'));
      await tester.pump();
      expect(toggledDevice, historical);

      // Empty & loading states (including when only unselected offline endpoints exist).
      await tester.pumpWidget(
        buildSubPage(
          size: const Size(720, 900),
          enabled: false,
          endpoints: const [],
          loading: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('正在查找播放设备…'), findsOneWidget);

      await tester.pumpWidget(
        buildSubPage(
          size: const Size(720, 900),
          enabled: false,
          endpoints: const [],
          loading: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('未检测到已连接的播放设备'), findsOneWidget);
      expect(find.text('请先连接耳机或播放设备，再点击右上角刷新'), findsOneWidget);

      await tester.pumpWidget(
        buildSubPage(
          size: const Size(720, 900),
          enabled: false,
          endpoints: watchable.where((ep) => ep.state != 'active').toList(),
          selectedDevices: const [],
          loading: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('未检测到已连接的播放设备'), findsOneWidget);
      expect(find.text('Realtek 3.5mm 耳机插孔'), findsNothing);
      expect(find.text('2.4G Wireless Headset Receiver'), findsNothing);

      // Responsive layout & zero overflow across narrow 390px and wide 1280px/1920px at 1.35x text scale.
      for (final size in const [
        Size(390, 844),
        Size(720, 900),
        Size(1280, 900),
        Size(1920, 1080),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          buildSubPage(
            size: size,
            enabled: true,
            mode: 'default_only',
            selectedDevices: const [
              FfiStoredAudioDevice(
                deviceId: 'ep-hp',
                name: 'Sony WH-1000XM5 Stereo Headphones (Long Device Name Test)',
              ),
              savedJack,
              historical,
            ],
            textScale: 1.35,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('自动断开规则'), findsOneWidget);
        expect(find.text('目标耳机 / 播放设备'), findsOneWidget);
        expect(find.text('已选 3 台'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'Windows DashboardView renders quick-control auto-stop bar with Switch, device summary, settings link, role/platform hiding, Hero height invariance, and zero overflow',
    (tester) async {
      final portCtrl = TextEditingController(text: '19480');
      addTearDown(portCtrl.dispose);

      const target = Lan(
        host: '192.168.31.168',
        port: 19480,
        pubkeyB64: 'pk-pad',
        name: 'Xiaomi Pad',
      );
      const headphoneA = FfiStoredAudioDevice(
        deviceId: 'ep-simgot',
        name: '耳机 (SIMGOT EH500)',
      );
      const headphoneB = FfiStoredAudioDevice(
        deviceId: 'ep-sony',
        name: 'Sony WH-1000XM5 Stereo Headphones',
      );

      bool? lastToggle;
      bool? lastMuteToggle;
      var openSettingsCount = 0;

      Widget buildDashboard({
        required Size size,
        String role = 'send',
        bool isAndroid = false,
        bool enabled = false,
        String mode = 'any',
        bool muteLocalOnStream = false,
        String captureMode = 'process_loopback',
        int deviceCount = 0,
        List<FfiStoredAudioDevice> devices = const [],
        String state = 'Idle',
        bool busyStarting = false,
        double textScale = 1.0,
        bool wireCallbacks = true,
      }) => _wrap(
        size: size,
        textScale: textScale,
        child: DashboardView(
          role: role,
          isAndroid: isAndroid,
          snapshot: _snapshot(
            state: state,
            platform: isAndroid ? 'android' : 'windows',
            stopOnAudioDeviceEnabled: enabled,
          ),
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
          captureMode: captureMode,
          redundancyMode: 'auto',
          isSenderRunning: state == 'Sending',
          discoveredReceivers: const [],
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
          muteLocalOnStream: muteLocalOnStream,
          onToggleMuteLocalOnStream: wireCallbacks
              ? (next) => lastMuteToggle = next
              : null,
          stopOnAudioDeviceEnabled: enabled,
          stopOnAudioDeviceMode: mode,
          stopOnAudioDeviceCount: deviceCount,
          stopOnAudioDevices: devices,
          onToggleStopOnAudioDevice: wireCallbacks
              ? (next) => lastToggle = next
              : null,
          onOpenAutoStopSettings: wireCallbacks
              ? () => openSettingsCount++
              : null,
        ),
      );

      // Narrow desktop width (720px).
      await tester.binding.setSurfaceSize(const Size(720, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // State 1: unconfigured & disabled -> renders BOTH「本机静音」and「耳机自动断」,
      // 「去选择」opens settings, Switches toggle cleanly.
      await tester.pumpWidget(
        buildDashboard(
          size: const Size(720, 800),
          enabled: false,
          muteLocalOnStream: false,
          devices: const [],
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('本机静音'), findsOneWidget);
      expect(find.text('本机与接收端同时出声'), findsOneWidget);
      expect(find.text('耳机自动断'), findsOneWidget);
      expect(find.text('尚未选择目标耳机 · 点击右侧选择设备'), findsOneWidget);
      expect(find.text('去选择'), findsOneWidget);
      final muteSwitchFinder = find.byWidgetPredicate(
        (w) => w is Switch && w.semanticLabel == '本机静音',
      );
      final autoStopSwitchFinder = find.byWidgetPredicate(
        (w) => w is Switch && w.semanticLabel == '耳机自动断',
      );
      expect(muteSwitchFinder, findsOneWidget);
      expect(autoStopSwitchFinder, findsOneWidget);
      expect(tester.widget<Switch>(muteSwitchFinder).value, isFalse);
      expect(tester.widget<Switch>(autoStopSwitchFinder).value, isFalse);

      // Verify quick-control bar is outside HeroStatusBackdrop (Hero stays clean).
      expect(
        find.descendant(
          of: find.byType(HeroStatusBackdrop),
          matching: find.text('耳机自动断'),
        ),
        findsNothing,
      );
      final state1HeroHeight = tester
          .getSize(find.byType(HeroStatusBackdrop))
          .height;

      await tester.tap(muteSwitchFinder);
      await tester.pump();
      expect(lastMuteToggle, isTrue);

      await tester.tap(find.text('去选择'));
      await tester.pump();
      expect(openSettingsCount, 1);
      expect(lastToggle, isNull);

      await tester.tap(autoStopSwitchFinder);
      await tester.pump();
      expect(lastToggle, isTrue);

      // Non-process_loopback hides「本机静音」quick switch while keeping「耳机自动断」.
      await tester.pumpWidget(
        buildDashboard(
          size: const Size(720, 800),
          captureMode: 'endpoint_loopback',
          enabled: true,
          devices: const [],
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('本机静音'), findsNothing);
      expect(find.text('耳机自动断'), findsOneWidget);

      // State 2: unconfigured & enabled -> Switch is ON,「去选择」still opens settings.
      lastToggle = null;
      await tester.pumpWidget(
        buildDashboard(
          size: const Size(720, 800),
          enabled: true,
          devices: const [],
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('尚未选择目标耳机 · 点击右侧选择设备'), findsOneWidget);
      expect(find.text('去选择'), findsOneWidget);
      expect(tester.widget<Switch>(autoStopSwitchFinder).value, isTrue);
      expect(
        tester.getSize(find.byType(HeroStatusBackdrop)).height,
        closeTo(state1HeroHeight, 0.5),
      );
      await tester.tap(find.text('去选择'));
      await tester.pump();
      expect(openSettingsCount, 2);
      await tester.tap(autoStopSwitchFinder);
      await tester.pump();
      expect(lastToggle, isFalse);

      // State 3a: single device & enabled (mode=any) -> shows exact device name +「选择设备」.
      lastToggle = null;
      await tester.pumpWidget(
        buildDashboard(
          size: const Size(720, 800),
          enabled: true,
          mode: 'any',
          devices: const [headphoneA],
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        find.text('已选 耳机 (SIMGOT EH500) · 接入时自动停止并拦截发送'),
        findsOneWidget,
      );
      expect(find.text('选择设备'), findsOneWidget);
      expect(find.text('去选择'), findsNothing);
      await tester.tap(find.text('选择设备'));
      await tester.pump();
      expect(openSettingsCount, 3);
      await tester.tap(autoStopSwitchFinder);
      await tester.pump();
      expect(lastToggle, isFalse);

      // State 3b: multiple devices & enabled (mode=default_only) -> shows default_only copy.
      await tester.binding.setSurfaceSize(const Size(900, 800));
      await tester.pumpWidget(
        buildDashboard(
          size: const Size(900, 800),
          enabled: true,
          mode: 'default_only',
          devices: const [headphoneA, headphoneB],
          state: 'Idle',
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      final idleHeroHeight = tester
          .getSize(find.byType(HeroStatusBackdrop))
          .height;
      expect(
        find.text('已选 耳机 (SIMGOT EH500) 等 2 台 · 切为默认输出时自动停止并拦截发送'),
        findsOneWidget,
      );
      expect(find.text('选择设备'), findsOneWidget);

      // State 4a: configured & disabled with muteLocalOnStream OFF -> simultaneous output subtitle.
      lastToggle = null;
      await tester.pumpWidget(
        buildDashboard(
          size: const Size(900, 800),
          enabled: false,
          muteLocalOnStream: false,
          devices: const [headphoneA, headphoneB],
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('已暂停 · 接入耳机不会断开，可同时出声'), findsOneWidget);
      expect(find.text('选择设备'), findsOneWidget);
      expect(tester.widget<Switch>(autoStopSwitchFinder).value, isFalse);
      await tester.tap(autoStopSwitchFinder);
      await tester.pump();
      expect(lastToggle, isTrue);

      // State 4b: configured & disabled with muteLocalOnStream ON -> accurate mute notice.
      await tester.pumpWidget(
        buildDashboard(
          size: const Size(900, 800),
          enabled: false,
          muteLocalOnStream: true,
          devices: const [headphoneA, headphoneB],
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('已暂停 · 已开启本机静音，关闭后可与本机同时出声'), findsOneWidget);

      // Hero height stays invariant across idle, switching, and streaming.
      await tester.pumpWidget(
        buildDashboard(
          size: const Size(900, 800),
          enabled: true,
          devices: const [headphoneA, headphoneB],
          state: 'Idle',
          busyStarting: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      final switchingHeroHeight = tester
          .getSize(find.byType(HeroStatusBackdrop))
          .height;
      expect(switchingHeroHeight, closeTo(idleHeroHeight, 0.5));

      await tester.pumpWidget(
        buildDashboard(
          size: const Size(900, 800),
          enabled: true,
          devices: const [headphoneA, headphoneB],
          state: 'Sending',
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      final streamingHeroHeight = tester
          .getSize(find.byType(HeroStatusBackdrop))
          .height;
      expect(streamingHeroHeight, closeTo(idleHeroHeight, 0.5));

      // Zero overflow & Hero height invariance across 390px–1920px at 1.35x text scale.
      for (final size in const [
        Size(390, 844),
        Size(720, 800),
        Size(900, 800),
        Size(1280, 900),
        Size(1920, 1080),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          buildDashboard(
            size: size,
            enabled: true,
            devices: const [],
            state: 'Idle',
            textScale: 1.35,
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        final hIdle = tester.getSize(find.byType(HeroStatusBackdrop)).height;
        expect(find.text('本机静音'), findsOneWidget);
        expect(find.text('耳机自动断'), findsOneWidget);
        expect(find.text('去选择'), findsOneWidget);

        await tester.pumpWidget(
          buildDashboard(
            size: size,
            enabled: true,
            devices: const [headphoneA, headphoneB],
            state: 'Sending',
            textScale: 1.35,
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        final hStreaming = tester
            .getSize(find.byType(HeroStatusBackdrop))
            .height;
        expect(hStreaming, closeTo(hIdle, 0.5));
        expect(find.text('选择设备'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      // Hidden when callbacks are omitted (backwards compatibility), in receive role, and on Android.
      await tester.binding.setSurfaceSize(const Size(900, 800));
      await tester.pumpWidget(
        buildDashboard(
          size: const Size(900, 800),
          enabled: false,
          devices: const [],
          wireCallbacks: false,
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('耳机自动断'), findsNothing);
      expect(find.text('本机静音'), findsNothing);

      await tester.pumpWidget(
        buildDashboard(
          size: const Size(900, 800),
          role: 'receive',
          enabled: true,
          devices: const [headphoneA],
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('耳机自动断'), findsNothing);
      expect(find.text('本机静音'), findsNothing);

      await tester.pumpWidget(
        buildDashboard(
          size: const Size(412, 915),
          role: 'send',
          isAndroid: true,
          enabled: false,
          devices: const [headphoneA],
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('耳机自动断'), findsNothing);
      expect(find.text('本机静音'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
