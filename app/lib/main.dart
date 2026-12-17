import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'src/bridge.dart';
import 'src/platform/playback_capture.dart';
import 'src/rust/api.dart';
import 'src/sender_controller.dart';
import 'src/settings_store.dart';
import 'src/update/platform_actions.dart';
import 'src/update/update_controller.dart';
import 'src/ui/about_view.dart';
import 'src/ui/appearance_state.dart';
import 'src/ui/appearance_view.dart';
import 'src/ui/audio_device_auto_stop_view.dart';
import 'src/ui/dashboard_view.dart';
import 'src/ui/device_merge.dart';
import 'src/ui/diagnostics_view.dart';
import 'src/ui/firewall_card.dart';
import 'src/ui/format.dart';
import 'src/ui/glyphs.dart';
import 'src/ui/l10n.dart';
import 'src/ui/role_switch_bar.dart';
import 'src/ui/settings_view.dart';
import 'src/ui/trusted_peers_view.dart';
import 'src/ui/update_dialog.dart';
import 'src/ui/widgets.dart';
import 'src/ui/window_title_bar.dart';
import 'src/window/window_controls.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DriftlessApp());
}

enum SettingsSubPage {
  appearance,
  diagnostics,
  about,
  audioDeviceAutoStop,
  trustedPeers,
}

enum _PageTransitionKind { tab, pushSubPage, popSubPage }

class DriftlessApp extends StatefulWidget {
  const DriftlessApp({super.key});

  @override
  State<DriftlessApp> createState() => _DriftlessAppState();
}

class _DriftlessAppState extends State<DriftlessApp>
    with WidgetsBindingObserver {
  bool _viewEmpty = false;
  bool _themeReady = false;
  late final Future<void> _initFuture = _initializeApp();
  AppearanceSettings _appearance = AppearanceSettings(
    useDynamicColor: Platform.isAndroid,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncViewMetrics());
    // The saved appearance and the system accent colour both arrive asynchronously. Each one
    // changes the theme, and prism_ui snapshots the app on a theme change, which throws on the
    // still-empty first frames and can leave a grey error widget. So PrismApp is only mounted
    // once both are in, and the theme stays put during startup.
    Future.wait<void>([
      _initFuture.then((_) {}, onError: (_) {}),
      _loadSystemAccentColor(),
    ]).whenComplete(() {
      if (mounted) setState(() => _themeReady = true);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _viewEmpty = _hasEmptyView;
  }

  bool get _hasEmptyView {
    final view = View.of(context);
    return view.physicalSize.shortestSide < view.devicePixelRatio ||
        view.physicalSize.shortestSide < 1;
  }

  void _syncViewMetrics() {
    if (!mounted) return;
    final empty = _hasEmptyView;
    if (empty != _viewEmpty) setState(() => _viewEmpty = empty);
  }

  @override
  void didChangeMetrics() => _syncViewMetrics();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncViewMetrics();
  }

  Future<void> _initializeApp() async {
    await initializeBridge();
    try {
      final saved = getSettings();
      if (mounted) {
        setState(() {
          _appearance = AppearanceSettings.fromFfi(
            saved,
            systemAccentColor: _appearance.systemAccentColor,
            supportsDynamicColor: Platform.isAndroid,
          );
        });
      }
    } catch (_) {}
  }

  Future<void> _loadSystemAccentColor() async {
    final argb = await systemAccentColorValue();
    if (argb == null || !mounted) return;
    setState(() {
      _appearance = _appearance.copyWith(systemAccentColor: Color(argb));
    });
  }

  void _onAppearanceChanged(AppearanceSettings next) {
    setState(() => _appearance = next);
  }

  // prism_ui snapshots the whole app (toImageSync) whenever the theme changes; with a zero-sized
  // view (Android resuming, startup) that throws "Invalid image dimensions". So while the view is
  // empty we keep serving the previous theme and apply the pending one once it has a size.
  ThemeData? _lightTheme;
  ThemeData? _darkTheme;
  ThemeMode? _themeMode;

  @override
  Widget build(BuildContext context) {
    if (!_themeReady) {
      final dark =
          View.of(context).platformDispatcher.platformBrightness ==
          Brightness.dark;
      return ColoredBox(
        color: dark ? const Color(0xFF0E1214) : const Color(0xFFF4F6F7),
      );
    }
    if (!_viewEmpty || _lightTheme == null) {
      final seed = _appearance.effectiveSeedColor;
      _lightTheme = ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.light,
          style: _appearance.colorStyle,
        ),
      );
      _darkTheme = ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
          style: _appearance.colorStyle,
        ),
      );
      _themeMode = _appearance.themeMode;
    }

    final bannerTitleBarOffset = WindowControls.isSupported
        ? DriftlessWindowFrame.barHeightOf(context)
        : 0.0;

    return PrismApp(
      title: 'Driftless',
      debugShowCheckedModeBanner: false,
      themeMode: _themeMode!,
      theme: _lightTheme,
      darkTheme: _darkTheme,
      liquidGlass: _viewEmpty ? null : _appearance.liquidGlass,
      bannerTopInset:
          pageToolbarHeight + AppSpacing.sm + bannerTitleBarOffset,
      localizationsDelegates: const [
        DriftlessUiLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      builder: (context, child) {
        final fullSize = MediaQuery.sizeOf(context);
        final barHeight = WindowControls.isSupported
            ? DriftlessWindowFrame.barHeightOf(context)
            : 0.0;
        final contentSize = Size(
          fullSize.width,
          math.max(0.0, fullSize.height - barHeight),
        );
        return DriftlessWindowFrame(
          child: ViewScope(
            size: contentSize,
            isMobile: contentSize.width < 680,
            child: child!,
          ),
        );
      },
      home: FutureBuilder<void>(
        future: _initFuture,
        builder: (context, status) {
          if (status.connectionState == ConnectionState.done &&
              !status.hasError) {
            return DriftlessHomeScreen(
              appearance: _appearance,
              onAppearanceChanged: _onAppearanceChanged,
            );
          }
          final cs = context.colorScheme;
          return Surface(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: status.hasError
                    ? ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: InlineErrorCard(
                          message: '无法初始化音频引擎：${status.error}',
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 14,
                        children: [
                          ActivityIndicator(size: 28, color: cs.primary),
                          Text(
                            '正在连接音频引擎…',
                            style: AppTextStyle.subheadline
                                .of(context)
                                .copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DestinationMeta {
  const _DestinationMeta({required this.label, required this.glyph});

  final String label;
  final Glyph glyph;
}

const _destinations = <_DestinationMeta>[
  _DestinationMeta(label: '仪表盘', glyph: DriftlessGlyphs.dashboard),
  _DestinationMeta(label: '设置', glyph: DriftlessGlyphs.settings),
];

class DriftlessHomeScreen extends StatefulWidget {
  const DriftlessHomeScreen({
    super.key,
    required this.appearance,
    required this.onAppearanceChanged,
    this.onCheckFirewall,
    this.onFixFirewall,
    this.onRemoveFirewallRule,
  });

  final AppearanceSettings appearance;
  final ValueChanged<AppearanceSettings> onAppearanceChanged;
  final FirewallCheckCallback? onCheckFirewall;
  final FirewallFixCallback? onFixFirewall;
  final FirewallRemoveCallback? onRemoveFirewallRule;

  @override
  State<DriftlessHomeScreen> createState() => _DriftlessHomeScreenState();
}

class _DriftlessHomeScreenState extends State<DriftlessHomeScreen> {
  static const int _sparklineCapacity = 36;
  static const int _sparklineTickStride = 5; // 5 * 50ms = 250ms per point

  final bool _isAndroid = Platform.isAndroid;

  // 2-tab top-level navigation: 0 = 仪表盘, 1 = 设置 (+ secondary sub-pages)
  final _bannerHostKey = GlobalKey<BannerHostState>();
  int _tabIndex = 0;
  SettingsSubPage? _settingsSubPage;
  bool _subPageReturnToDashboard = false;
  _PageTransitionKind _pageTransitionKind = _PageTransitionKind.tab;
  bool _sidebarExpanded = true;
  late String _role;
  final _updates = UpdateController(
    downloadDirectory: Platform.isAndroid
        ? PlatformActions.getUpdateDirectory
        : null,
  );
  bool _updateDialogShown = false;
  late final FirewallController? _firewall = _isAndroid
      ? null
      : FirewallController(
          checkFirewall: widget.onCheckFirewall ?? checkFirewall,
          fixFirewall: widget.onFixFirewall ?? fixFirewall,
          removeFirewallRule:
              widget.onRemoveFirewallRule ?? removeFirewallRule,
        );

  // ScaffoldBar notifiers
  final _barNotifier = ValueNotifier<int>(0);
  final _loadingNotifier = ValueNotifier<bool>(false);

  // Shared 20 Hz engine telemetry polling (no StreamSink)
  late final Timer _poller;
  late final BigInt _instanceId;
  late final ValueNotifier<FfiEngineSnapshot> _snapshotNotifier;
  FfiEngineSnapshot get _snapshot => _snapshotNotifier.value;
  // Bumped whenever the sparkline histories change.
  final _chartNotifier = ValueNotifier<int>(0);
  late final Listenable _telemetry = Listenable.merge([
    _snapshotNotifier,
    _chartNotifier,
    ?_firewall,
  ]);

  // Rolling 36-point sparkline histories
  int _pollTicks = 0;
  final List<double> _latencyHistory = List<double>.filled(
    _sparklineCapacity,
    0.0,
    growable: true,
  );
  int _latencyRevision = 0;
  final List<double> _levelHistory = List<double>.filled(
    _sparklineCapacity,
    0.0,
    growable: true,
  );
  int _levelRevision = 0;

  // Network & singleton metadata
  List<String> _localIps = [];
  String? _networkError;

  // Persisted preferences (automation, multi-device, receiver, sender)
  final _settings = SettingsStore();
  bool _autoConnectSuppressed = false;
  bool _multiTrustedHintShown = false;
  String? _autoConnectBlockedByAudioDevice;

  // A connect that failed only because the receiver was not listening yet is
  // retried quietly until the receiver comes up (or the wait times out).
  SenderTarget? _waitingTarget;
  DateTime _waitingUntil = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _waitingNextTry = DateTime.fromMillisecondsSinceEpoch(0);
  static const _waitingTimeout = Duration(minutes: 2);
  static const _waitingRetryEvery = Duration(seconds: 3);

  // Windows Sender state
  SenderTarget? _lastTarget;
  final _discoveryOrder = <({bool usb, String id}), int>{};
  final _lastTrustedHosts = <String, String>{};
  List<FfiAudioEndpoint> _endpoints = [];
  bool _loadingEndpoints = false;
  List<FfiWatchableAudioEndpoint> _watchableEndpoints = [];
  bool _loadingWatchableEndpoints = false;
  List<FfiDiscoveredReceiver> _discoveredReceivers = [];
  List<FfiUsbDevice> _usbDevices = [];
  String? _activeUsbSerial;
  // adb only knows the hardware model; the name the user configured on the
  // receiver arrives with the handshake, so remember it per adb serial.
  final Map<String, String> _usbDeviceNames = {};
  final Map<String, List<String>> _usbLanIps = {};

  // Shared pairing & trust state
  List<FfiTrustedPeer> _trustedPeers = [];
  String _lastObservedState = '';
  BigInt _lastPairedSeq = BigInt.zero;
  BigInt _lastAutoStopSeq = BigInt.zero;
  BigInt? _lastPendingPairSeq;
  _PairingRequestRoute? _pairingDialogRoute;

  // Streaming action state
  bool _streamBusy = false;
  bool _busyStarting = false;
  bool _cancellingPair = false;
  bool _cancelledSenderStart = false;
  ({String message, BannerLevel level})? _streamError;

  // Diagnostics state
  final _udpPort = TextEditingController(text: '19480');
  bool _probeTryExclusive = false;
  bool _audioProbeBusy = false;
  String? _audioProbeError;
  String? _udpMessage;
  bool _androidDiscoveryStarted = false;
  bool _reverseStopRequested = false;
  late final ReverseSenderController _reverseSender = ReverseSenderController(
    startPlaybackCapture: startPlaybackCapture,
    stopPlaybackCapture: stopPlaybackCapture,
    startAudioSender:
        ({
          required targetHost,
          required port,
          required captureMode,
          required sampleFormat,
          expectedPeerPubkeyB64,
          required redundancyMode,
        }) => startAudioSender(
          targetHost: targetHost,
          port: port,
          captureMode: captureMode,
          sampleFormat: sampleFormat,
          expectedPeerPubkeyB64: expectedPeerPubkeyB64,
          redundancyMode: redundancyMode,
        ),
    startLoopbackAudioSender:
        ({
          required captureMode,
          required sampleFormat,
          required expectedPeerPubkeyB64,
        }) => startLoopbackAudioSender(
          captureMode: captureMode,
          sampleFormat: sampleFormat,
          expectedPeerPubkeyB64: expectedPeerPubkeyB64,
        ),
    stopEngine: stopEngine,
    onBanner: (message, {required level}) => _showBanner(message, level: level),
  );

  bool get _isReceiverRunning =>
      _snapshot.state == 'ReceivingWaiting' ||
      _snapshot.state == 'ReceivingStreaming';

  bool get _isSenderReconnecting => _snapshot.state == 'Reconnecting';

  bool get _isSenderRunning =>
      _snapshot.state == 'Sending' || _snapshot.state == 'Reconnecting';

  ReverseAudioSource get _androidCaptureSource =>
      ReverseAudioSource.fromCaptureMode(_settings.captureMode) ??
      ReverseAudioSource.androidPlayback;

  String get _effectiveCaptureMode =>
      _isAndroid ? _androidCaptureSource.captureMode : _settings.captureMode;

  @override
  void initState() {
    super.initState();
    _instanceId = engineInstanceId();
    _settings.hydrate(isAndroid: _isAndroid);

    _snapshotNotifier = ValueNotifier<FfiEngineSnapshot>(getSnapshot());
    _lastObservedState = _snapshot.state;
    _lastPairedSeq = _snapshot.lastPairedPeer?.seq ?? BigInt.zero;
    _lastAutoStopSeq = _snapshot.lastAutoStop?.seq ?? BigInt.zero;
    if (_isReceiverRunning) {
      _role = 'receive';
    } else if (_isSenderRunning || _snapshot.awaitingPairConfirmation != null) {
      _role = 'send';
    } else {
      _role = _settings.effectiveRole(_isAndroid);
    }
    _syncLoadingBar();

    // Sync live controls when attaching to an already-running headless engine
    if (_isReceiverRunning) {
      if (_snapshot.targetBufferMs > 0) {
        _settings.targetBufferMs = _snapshot.targetBufferMs;
      }
      _settings.adaptiveJitter = _snapshot.adaptiveJitterEnabled;
    }
    if (_snapshot.bindAddr case final bind? when _isReceiverRunning) {
      final idx = bind.lastIndexOf(':');
      if (idx != -1 && idx + 1 < bind.length) {
        final parsed = int.tryParse(bind.substring(idx + 1));
        if (parsed != null && parsed > 0 && parsed <= 65535) {
          _settings.receiverPort.text = parsed.toString();
        }
      }
    }

    _refreshTrustedPeers(notify: false);

    if (!_isAndroid) {
      _settings.stopOnAudioDeviceEnabled = _snapshot.stopOnAudioDeviceEnabled;
      try {
        initWindowsTray();
      } catch (_) {}
      try {
        startDiscovery();
      } catch (_) {}
      _refreshDiscoveredReceivers(notify: false);
      _refreshUsbDevices(notify: false);
      _refreshWatchableEndpoints(notify: false);
    } else if (_role == 'send') {
      _ensureAndroidDiscoveryStarted(notify: false);
    }

    _poller = Timer.periodic(const Duration(milliseconds: 50), _onPollTick);

    unawaited(_loadNetworkDetails());
    if (!_isAndroid) {
      unawaited(_loadRenderEndpoints());
      if (_isReceiverRunning) {
        unawaited(_firewall?.check(clearNotice: false));
      }
    }

    final engineIdle =
        !_isReceiverRunning &&
        !_isSenderRunning &&
        _snapshot.state != 'UdpProbeReceiving' &&
        _snapshot.awaitingPairConfirmation == null;
    if (_settings.autoEnterRole && engineIdle && _role == 'receive') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _role == 'receive' &&
            !_isReceiverRunning &&
            !_isSenderRunning &&
            !_streamBusy) {
          unawaited(_toggleReceiver());
        }
      });
      // Android send requires manual system capture consent each time, so it
      // opens on the send role without auto-starting. Windows send auto-enters
      // via the 1 Hz discovery check below.
    }

    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(_checkForUpdateOnLaunch());
    }
  }

  /// One quiet check per launch. Failures stay silent (the About page shows them on demand),
  /// local development builds never nag, and an active audio session falls back to a passive
  /// banner so playback is never interrupted by a modal dialog.
  Future<void> _checkForUpdateOnLaunch() async {
    await _updates.check();
    if (mounted) setState(() {});
    if (!mounted ||
        _updates.stage != UpdateStage.available ||
        _updates.current.preRelease == 'dev') {
      return;
    }
    if (isAudioSessionActiveForUpdate(_snapshot.state)) {
      _showBanner(
        '发现新版本 v${_updates.release?.version}，可在「设置 → 关于与更新」中更新',
        level: BannerLevel.info,
      );
      return;
    }
    if (_updateDialogShown) return;
    _updateDialogShown = true;
    await showUpdateDialog(
      context: context,
      updates: _updates,
      onInstallStarted: _isAndroid ? () {} : _quitForInstall,
      closeOnInstallStarted: _isAndroid,
    );
    if (mounted) setState(() {});
  }

  Future<void> _quitForInstall() async {
    try {
      await stopEngine();
    } catch (_) {}
    exit(0);
  }

  void _persistSettings({AppearanceSettings? appearanceOverride}) {
    _settings.persist(appearanceOverride ?? widget.appearance);
  }

  @override
  void dispose() {
    _poller.cancel();
    _updates.dispose();
    _firewall?.dispose();
    _barNotifier.dispose();
    _loadingNotifier.dispose();
    _snapshotNotifier.dispose();
    _chartNotifier.dispose();
    _settings.dispose();
    _udpPort.dispose();
    super.dispose();
  }

  bool _refreshTrustedPeers({bool notify = true}) {
    try {
      final peers = listTrustedPeers();
      if (listEquals(_trustedPeers, peers)) return false;
      if (notify && mounted) {
        setState(() => _trustedPeers = peers);
      } else {
        _trustedPeers = peers;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  bool _refreshDiscoveredReceivers({bool notify = true}) {
    if (_isAndroid && !_androidDiscoveryStarted) return false;
    try {
      final receivers = listDiscoveredReceivers();
      for (final receiver in receivers) {
        _discoveryOrder.putIfAbsent((
          usb: false,
          id: receiver.pubkeyB64,
        ), () => _discoveryOrder.length);
        if (receiver.trusted) {
          _lastTrustedHosts[receiver.pubkeyB64] = receiver.host;
        }
      }
      if (listEquals(_discoveredReceivers, receivers)) return false;
      if (notify && mounted) {
        setState(() => _discoveredReceivers = receivers);
      } else {
        _discoveredReceivers = receivers;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The trusted LAN receiver that is the same physical device as [serial], using the Wi-Fi
  /// addresses adb reported while it was plugged in, then the name learned from the handshake.
  FfiDiscoveredReceiver? _lanReceiverForUsb(String serial) {
    final trusted = _discoveredReceivers.where((r) => r.trusted);
    final ips = _usbLanIps[serial] ?? const <String>[];
    for (final receiver in trusted) {
      if (ips.contains(receiver.host)) return receiver;
    }
    final name = _usbDeviceNames[serial];
    if (ips.isEmpty && name != null && name.isNotEmpty) {
      for (final receiver in trusted) {
        if (receiver.name == name) return receiver;
      }
    }
    return null;
  }

  /// The authorized USB device that is the same physical device as [target], matched by the
  /// Wi-Fi addresses adb reports, or by name when adb reports none.
  FfiUsbDevice? _usbDeviceForLan(Lan target) {
    final ready = _usbDevices.where((d) => d.state == 'device');
    for (final device in ready) {
      // The tablet may report no address while Wi-Fi is down, so also use the last known ones.
      final ips = {...device.lanIps, ...?_usbLanIps[device.serial]};
      if (ips.contains(target.host)) return device;
    }
    for (final device in ready) {
      if (device.lanIps.isEmpty &&
          !_usbLanIps.containsKey(device.serial) &&
          _usbDeviceNames[device.serial] == target.name) {
        return device;
      }
    }
    return null;
  }

  bool _refreshUsbDevices({bool notify = true}) {
    if (_isAndroid) return false;
    try {
      final devices = listUsbDevices();
      var namesChanged = false;
      for (final device in devices) {
        _discoveryOrder.putIfAbsent((
          usb: true,
          id: device.serial,
        ), () => _discoveryOrder.length);
        // Kept after unplugging so a dropped USB stream can find the same device on Wi-Fi.
        if (device.lanIps.isNotEmpty) _usbLanIps[device.serial] = device.lanIps;
        // Names the engine remembered from earlier USB sessions; a live name
        // learned from the current handshake always wins.
        final known = device.knownName?.trim();
        if (known != null &&
            known.isNotEmpty &&
            !_usbDeviceNames.containsKey(device.serial)) {
          _usbDeviceNames[device.serial] = known;
          namesChanged = true;
        }
      }
      if (devices.length == _usbDevices.length &&
          !namesChanged &&
          devices.indexed.every((item) {
            final (index, device) = item;
            final previous = _usbDevices[index];
            return previous.serial == device.serial &&
                previous.model == device.model &&
                previous.state == device.state &&
                listEquals(previous.lanIps, device.lanIps);
          })) {
        return false;
      }
      if (notify && mounted) {
        setState(() => _usbDevices = devices);
      } else {
        _usbDevices = devices;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  void _syncLoadingBar({String? stateOverride}) {
    final reconnecting = (stateOverride ?? _snapshot.state) == 'Reconnecting';
    _loadingNotifier.value =
        _streamBusy ||
        _cancellingPair ||
        _loadingEndpoints ||
        _loadingWatchableEndpoints ||
        _audioProbeBusy ||
        reconnecting;
  }

  void _onPollTick(Timer _) {
    final next = getSnapshot();
    _pollTicks++;
    _syncPairingDialog(next.pendingPair);

    var extraChanged = false;
    final paired = next.lastPairedPeer;
    if (paired != null && paired.seq > _lastPairedSeq) {
      _lastPairedSeq = paired.seq;
      extraChanged = _refreshTrustedPeers(notify: false);
      final name = paired.name.isNotEmpty ? paired.name : paired.host;
      _showBanner('已与「$name」配对', level: BannerLevel.success);
    }

    final nextSenderActive =
        next.state == 'Sending' || next.state == 'Reconnecting';
    final nextReceiverActive =
        next.state == 'ReceivingWaiting' || next.state == 'ReceivingStreaming';
    final wasAndroidSender =
        _isAndroid &&
        (_lastObservedState == 'Sending' ||
            _lastObservedState == 'Reconnecting');
    if (wasAndroidSender &&
        !nextSenderActive &&
        !_streamBusy &&
        !_cancellingPair &&
        next.awaitingPairConfirmation == null) {
      if (_reverseStopRequested) {
        _reverseStopRequested = false;
      } else {
        unawaited(
          _reverseSender.handleUnexpectedStop(
            lastError: next.lastError,
            previousCaptureMode: _snapshot.captureMode,
          ),
        );
      }
    } else if (!nextSenderActive && !_streamBusy && !_cancellingPair) {
      _reverseStopRequested = false;
    }

    if (!_isAndroid &&
        next.stopOnAudioDeviceEnabled != _settings.stopOnAudioDeviceEnabled) {
      _settings.stopOnAudioDeviceEnabled = next.stopOnAudioDeviceEnabled;
      if (!next.stopOnAudioDeviceEnabled) {
        _autoConnectBlockedByAudioDevice = null;
      }
      extraChanged = true;
    }

    final autoStop = next.lastAutoStop;
    if (autoStop != null && autoStop.seq > _lastAutoStopSeq) {
      _lastAutoStopSeq = autoStop.seq;
      _autoConnectSuppressed = true;
      if (_waitingTarget != null) {
        _waitingTarget = null;
        extraChanged = true;
      }
      if (_activeUsbSerial != null && !nextSenderActive) {
        _activeUsbSerial = null;
        extraChanged = true;
      }
      _showBanner(autoStop.reason, level: BannerLevel.info);
    }

    if (_activeUsbSerial != null &&
        (!nextSenderActive || next.transportMode == 'udp')) {
      final target = _lastTarget;
      _activeUsbSerial = null;
      extraChanged = true;
      if (!_streamBusy && target is Usb) {
        _autoConnectSuppressed = true;
        _reportStreamError(
          'USB 连接「${target.name}」已中断：${next.lastError ?? '请检查数据线与 USB 调试'}',
          level: BannerLevel.warning,
        );
      }
    }

    // The cable was pulled and USB did not come back within a couple of retries: continue over
    // Wi-Fi if the same, trusted device is on the LAN. Otherwise the engine keeps retrying USB.
    final droppedUsbSerial = _activeUsbSerial;
    if (droppedUsbSerial != null &&
        next.state == 'Reconnecting' &&
        next.reconnectAttempt >= 2 &&
        !_streamBusy) {
      final fallback = _lanReceiverForUsb(droppedUsbSerial);
      if (fallback != null) {
        _showBanner(
          'USB 已断开，已切换到局域网连接「${fallback.name}」',
          level: BannerLevel.info,
        );
        unawaited(_startSender(Lan.fromReceiver(fallback)));
      }
    }

    // The reverse: Wi-Fi dropped while the same device is plugged in over USB.
    final lastTarget = _lastTarget;
    if (lastTarget is Lan &&
        droppedUsbSerial == null &&
        next.state == 'Reconnecting' &&
        next.reconnectAttempt >= 1 &&
        !_streamBusy) {
      final cable = _usbDeviceForLan(lastTarget);
      if (cable != null) {
        _showBanner(
          '局域网连接已中断，已切换到 USB 连接「${lastTarget.name}」',
          level: BannerLevel.info,
        );
        unawaited(
          _startSender(
            Usb(
              serial: cable.serial,
              port: lastTarget.port,
              pubkeyB64: lastTarget.pubkeyB64,
              name: _usbDeviceNames[cable.serial] ?? lastTarget.name,
            ),
          ),
        );
      }
    }

    if (nextReceiverActive && _role != 'receive') {
      _role = 'receive';
      extraChanged = true;
      _barNotifier.value++;
    } else if (nextSenderActive && _role != 'send') {
      _role = 'send';
      extraChanged = true;
      _barNotifier.value++;
    }

    if (next.state != _lastObservedState) {
      _lastObservedState = next.state;
      _barNotifier.value++;
      _syncLoadingBar(stateOverride: next.state);
      if (_refreshTrustedPeers(notify: false)) {
        extraChanged = true;
      }
      if ((!_isAndroid || _androidDiscoveryStarted) &&
          _refreshDiscoveredReceivers(notify: false)) {
        extraChanged = true;
      }
    }

    // 1 Hz Windows mDNS discovery refresh & trusted auto-connect check
    if (!_isAndroid && _pollTicks % 20 == 0) {
      if (_refreshDiscoveredReceivers(notify: false)) {
        extraChanged = true;
      }
      final autoStopActiveConfig =
          _settings.stopOnAudioDeviceEnabled &&
          _settings.stopOnAudioDevices.isNotEmpty;
      if (!autoStopActiveConfig) {
        _autoConnectBlockedByAudioDevice = null;
      }
      var checkedAutoStopBlock = false;
      if (_settings.autoEnterRole &&
          _role == 'send' &&
          _settings.effectiveRole(_isAndroid) == 'send' &&
          !nextSenderActive &&
          !nextReceiverActive &&
          next.state != 'UdpProbeReceiving' &&
          !_streamBusy &&
          !_cancellingPair &&
          next.awaitingPairConfirmation == null) {
        final trustedOnline = _discoveredReceivers
            .where((r) => r.trusted)
            .toList();
        if (trustedOnline.isEmpty) {
          _multiTrustedHintShown = false;
        } else if (!_autoConnectSuppressed) {
          FfiDiscoveredReceiver? target;
          final preferred = _settings.preferredPeerPubkey;
          if (preferred != null) {
            target = trustedOnline
                .where((r) => r.pubkeyB64 == preferred)
                .firstOrNull;
          }
          target ??= trustedOnline.length == 1 ? trustedOnline.first : null;

          if (target != null) {
            checkedAutoStopBlock = autoStopActiveConfig;
            if (!autoStopActiveConfig || !_audioDeviceBlocksAutoConnect()) {
              unawaited(_startSender(Lan.fromReceiver(target)));
            }
          } else if (trustedOnline.length >= 2 && !_multiTrustedHintShown) {
            _multiTrustedHintShown = true;
            _showBanner(
              '发现 ${trustedOnline.length} 台已信任设备，请在仪表盘选择或在设置中设为优先',
              level: BannerLevel.info,
            );
          }
        }
      }
      if (!checkedAutoStopBlock &&
          _autoConnectBlockedByAudioDevice != null &&
          autoStopActiveConfig) {
        _audioDeviceBlocksAutoConnect(notify: false);
      }
    }

    // 1 Hz: keep retrying a target whose receiver was not listening yet.
    if (!_isAndroid && _pollTicks % 20 == 0) {
      final waiting = _waitingTarget;
      if (waiting != null) {
        final now = DateTime.now();
        if (_role != 'send' || nextSenderActive || nextReceiverActive) {
          _waitingTarget = null;
        } else if (now.isAfter(_waitingUntil)) {
          _waitingTarget = null;
          _showBanner(
            '「${waiting.name}」仍未开启接收，已停止自动重试',
            level: BannerLevel.warning,
          );
        } else if (!now.isBefore(_waitingNextTry) &&
            !_streamBusy &&
            !_cancellingPair &&
            next.awaitingPairConfirmation == null) {
          _waitingNextTry = now.add(_waitingRetryEvery);
          unawaited(_startSender(waiting, retry: true));
        }
      }
    }

    // 1 Hz Android discovery refresh while Dashboard send role is visible
    if (_isAndroid &&
        _androidDiscoveryStarted &&
        _tabIndex == 0 &&
        _role == 'send' &&
        _pollTicks % 20 == 0) {
      if (_refreshDiscoveredReceivers(notify: false)) {
        extraChanged = true;
      }
    }

    // 0.5 Hz Windows USB device scan
    if (!_isAndroid && _pollTicks % 40 == 0) {
      if (_refreshUsbDevices(notify: false)) {
        extraChanged = true;
      }
    }

    final usbSerial = _activeUsbSerial;
    final usbPeerName = next.peerName?.trim();
    if (usbSerial != null &&
        next.transportMode == 'usb_tcp' &&
        usbPeerName != null &&
        usbPeerName.isNotEmpty &&
        _usbDeviceNames[usbSerial] != usbPeerName) {
      _usbDeviceNames[usbSerial] = usbPeerName;
      extraChanged = true;
    } else if (!_isAndroid &&
        next.state == 'ReceivingStreaming' &&
        next.transportMode == 'usb_tcp' &&
        next.usbReverseReady.length == 1 &&
        usbPeerName != null &&
        usbPeerName.isNotEmpty) {
      final reverseSerial = next.usbReverseReady.first;
      if (_usbDeviceNames[reverseSerial] != usbPeerName) {
        _usbDeviceNames[reverseSerial] = usbPeerName;
        extraChanged = true;
      }
    }

    if (nextReceiverActive &&
        next.adaptiveJitterEnabled != _snapshot.adaptiveJitterEnabled) {
      _settings.adaptiveJitter = next.adaptiveJitterEnabled;
      extraChanged = true;
    }

    var chartUpdated = false;
    if (_pollTicks % _sparklineTickStride == 0) {
      final streaming =
          next.state == 'Sending' || next.state == 'ReceivingStreaming';
      final nextLatency = streaming
          ? (next.estimatedE2ELatencyMs.isFinite &&
                    next.estimatedE2ELatencyMs > 0
                ? next.estimatedE2ELatencyMs
                : 0.0)
          : _decay(_latencyHistory.last);
      final nextLevel = streaming
          ? DriftlessFormat.dbfsToChartHeight(next.rmsDbfs, active: true)
          : _decay(_levelHistory.last);

      // Avoid pointless repaints once both curves are completely settled at 0.
      if (streaming ||
          _latencyHistory.last > 0 ||
          _levelHistory.last > 0 ||
          nextLatency > 0 ||
          nextLevel > 0) {
        _pushSample(_latencyHistory, nextLatency);
        _latencyRevision++;
        _pushSample(_levelHistory, nextLevel);
        _levelRevision++;
        chartUpdated = true;
      }
    }

    if (!mounted) return;
    // Telemetry pages listen to these directly; only non-snapshot state needs
    // a full rebuild of the home screen.
    if (_snapshotNotifier.value != next) _snapshotNotifier.value = next;
    if (chartUpdated) _chartNotifier.value++;
    if (extraChanged) setState(() {});
  }

  double _decay(double last) {
    final next = last * 0.65;
    return next < 0.25 ? 0.0 : next;
  }

  void _pushSample(List<double> list, double value) {
    list.add(value);
    if (list.length > _sparklineCapacity) {
      list.removeAt(0);
    }
  }

  void _showBanner(String text, {BannerLevel level = BannerLevel.info}) {
    if (!mounted) return;
    (_bannerHostKey.currentState ?? BannerHost.maybeOf(context))?.show(
      text,
      level: level,
    );
  }

  /// Displays a stream/connection error inline on the Dashboard without
  /// stacking a duplicate floating banner over it; falls back to a banner when
  /// the user is viewing another tab.
  void _reportStreamError(
    String text, {
    BannerLevel level = BannerLevel.error,
  }) {
    if (!mounted) return;
    setState(() => _streamError = (message: text, level: level));
    if (_tabIndex != 0) {
      _showBanner(text, level: level);
    }
  }

  Future<void> _loadNetworkDetails() async {
    try {
      final ips = await localIps();
      if (!mounted) return;
      setState(() {
        _localIps = ips;
        _networkError = null;
      });
    } catch (error) {
      if (mounted) setState(() => _networkError = error.toString());
    }
  }

  Future<void> _loadRenderEndpoints() async {
    if (_isAndroid) return;
    setState(() => _loadingEndpoints = true);
    _syncLoadingBar();
    try {
      final list = await listRenderEndpoints();
      if (!mounted) return;
      String? nextSelection = _settings.selectedDeviceId;
      if (nextSelection == null ||
          !list.any((e) => e.deviceId == nextSelection)) {
        final def = list.where((e) => e.isDefault).firstOrNull;
        nextSelection = def?.deviceId ?? list.firstOrNull?.deviceId;
      }
      setState(() {
        _endpoints = list;
        _settings.selectedDeviceId = nextSelection;
      });
    } catch (error) {
      _reportStreamError('获取播放设备失败：$error');
    } finally {
      if (mounted) {
        setState(() => _loadingEndpoints = false);
        _syncLoadingBar();
      }
    }
  }

  bool _audioDeviceBlocksAutoConnect({bool notify = true}) {
    try {
      final device = activeAutoStopAudioDevice();
      if (device == null) {
        _autoConnectBlockedByAudioDevice = null;
        return false;
      }
      if (notify && _autoConnectBlockedByAudioDevice != device) {
        _autoConnectBlockedByAudioDevice = device;
        _showBanner('检测到「$device」已启用，已暂停自动连接', level: BannerLevel.info);
      }
    } catch (error) {
      if (notify && _autoConnectBlockedByAudioDevice != error.toString()) {
        _autoConnectBlockedByAudioDevice = error.toString();
        _showBanner('自动连接已暂停：$error', level: BannerLevel.error);
      }
    }
    return true;
  }

  Future<void> _refreshWatchableEndpoints({bool notify = true}) async {
    if (_isAndroid || _loadingWatchableEndpoints || !mounted) return;
    _loadingWatchableEndpoints = true;
    if (notify && mounted) {
      setState(() {});
      _syncLoadingBar();
    }
    try {
      final list = await listWatchableRenderEndpoints();
      if (mounted) _watchableEndpoints = list;
    } catch (error) {
      if (notify && mounted) {
        _showBanner('获取播放设备失败：$error', level: BannerLevel.error);
      }
    } finally {
      if (mounted) {
        setState(() => _loadingWatchableEndpoints = false);
        _syncLoadingBar();
      }
    }
  }

  // --- Settings & Multi-Device Preference Handlers ---

  Future<void> _onRoleChanged(String nextRole) async {
    final normalized = nextRole == 'receive' ? 'receive' : 'send';
    if (normalized == _role) return;
    if (isRoleSwitchBlocked(
      _snapshot,
      busy: _streamBusy,
      cancellingPair: _cancellingPair,
    )) {
      return;
    }
    // A running session does not block switching: stop it first, then (when
    // switching to receive) bring the receiver up in its place. Sending is not
    // auto-started because it needs an explicit target (and, on Android, a
    // fresh system capture consent).
    final wasActive = isEngineSessionActive(_snapshot);
    if (_snapshot.awaitingPairConfirmation != null || _isSenderRunning) {
      await _handleSenderButton();
    } else if (_isReceiverRunning) {
      await _toggleReceiver();
    }
    if (!mounted) return;
    final after = getSnapshot();
    if (after.awaitingPairConfirmation != null ||
        after.state == 'Sending' ||
        after.state == 'Reconnecting' ||
        after.state == 'ReceivingWaiting' ||
        after.state == 'ReceivingStreaming') {
      _showBanner('无法停止当前连接，请手动停止后再切换', level: BannerLevel.warning);
      return;
    }
    setState(() {
      if (!_isAndroid && _role == 'send' && normalized != 'send') {
        _autoConnectSuppressed = true;
      }
      _role = normalized;
      _streamError = null;
    });
    _barNotifier.value++;
    if (_isAndroid && normalized == 'send') {
      _ensureAndroidDiscoveryStarted(notify: false);
    }
    if (wasActive && normalized == 'receive') {
      await _toggleReceiver();
    }
  }

  void _onDefaultRoleChanged(String role) {
    final normalized = SettingsStore.normalizeDefaultRole(role);
    setState(() {
      _settings.defaultRole = normalized;
      if (!_isAndroid && _settings.effectiveRole(_isAndroid) == 'send') {
        _multiTrustedHintShown = false;
      }
    });
    _persistSettings();
  }

  void _onAutoEnterRoleChanged(bool enabled) {
    setState(() {
      _settings.autoEnterRole = enabled;
      if (enabled && !_isAndroid) {
        _multiTrustedHintShown = false;
      }
    });
    _persistSettings();
  }

  void _onAutoReconnectChanged(bool enabled) {
    setState(() => _settings.autoReconnect = enabled);
    _persistSettings();
  }

  void _onMuteLocalOnStreamChanged(bool enabled) {
    setState(() => _settings.muteLocalOnStream = enabled);
    _persistSettings();
    if (_isSenderRunning) {
      _showBanner('将在下次开始发送或重连时生效', level: BannerLevel.info);
    }
  }

  void _onStopOnAudioDeviceEnabledChanged(bool enabled) {
    final previous = _settings.stopOnAudioDeviceEnabled;
    try {
      setStopOnAudioDeviceEnabled(enabled: enabled);
      setState(() => _settings.stopOnAudioDeviceEnabled = enabled);
      if (!enabled) {
        _autoConnectBlockedByAudioDevice = null;
      }
      if (enabled && !_isAndroid && _watchableEndpoints.isEmpty) {
        _refreshWatchableEndpoints();
      }
    } catch (error) {
      if (mounted) {
        setState(() => _settings.stopOnAudioDeviceEnabled = previous);
      }
      _showBanner('更新自动断开开关失败：$error', level: BannerLevel.error);
    }
  }

  void _onStopOnAudioDeviceModeChanged(String mode) {
    final normalized = mode == 'default_only' ? 'default_only' : 'any';
    try {
      setStopOnAudioDeviceMode(mode: normalized);
      setState(() => _settings.stopOnAudioDeviceMode = normalized);
    } catch (error) {
      _showBanner('更新自动断开模式失败：$error', level: BannerLevel.error);
    }
  }

  void _onToggleStopOnAudioDevice(FfiStoredAudioDevice device) {
    final next = List<FfiStoredAudioDevice>.of(_settings.stopOnAudioDevices);
    final index = next.indexWhere((d) => d.deviceId == device.deviceId);
    if (index >= 0) {
      next.removeAt(index);
    } else {
      next.add(device);
    }
    try {
      setStopOnAudioDevices(devices: next);
      setState(() => _settings.stopOnAudioDevices = next);
      if (next.isEmpty) _autoConnectBlockedByAudioDevice = null;
    } catch (error) {
      _showBanner('更新自动断开设备失败：$error', level: BannerLevel.error);
    }
  }

  void _onCloseToTrayChanged(bool enabled) {
    final previous = _settings.closeToTray;
    try {
      setCloseToTray(enabled: enabled);
      setState(() => _settings.closeToTray = enabled);
      _persistSettings();
    } catch (error) {
      if (mounted) {
        setState(() => _settings.closeToTray = previous);
      }
      _showBanner('更新托盘行为失败：$error', level: BannerLevel.error);
    }
  }

  void _onLaunchAtStartupChanged(bool enabled) {
    final previous = _settings.launchAtStartup;
    try {
      // On Android this is only a saved preference: BootReceiver reads it after boot.
      if (!_isAndroid) setLaunchAtStartup(enabled: enabled);
      setState(() => _settings.launchAtStartup = enabled);
      _persistSettings();
    } catch (error) {
      if (mounted) {
        setState(() => _settings.launchAtStartup = previous);
      }
      _showBanner('更新开机自启失败：$error', level: BannerLevel.error);
    }
  }

  void _onPauseOnNoisyChanged(bool enabled) {
    setState(() => _settings.pauseOnNoisy = enabled);
    _persistSettings();
  }

  void _onMultiDevicePolicyChanged(String policy) {
    try {
      setMultiDevicePolicy(policy: policy);
      setState(() => _settings.multiDevicePolicy = policy);
      _persistSettings();
      _showBanner(
        policy == 'preempt_trusted' ? '已切换为信任设备接管模式' : '已切换为占用时拒绝新连接',
        level: BannerLevel.info,
      );
    } catch (error) {
      _showBanner('更新多设备策略失败：$error', level: BannerLevel.error);
    }
  }

  void _onSaveDeviceName() {
    final trimmed = _settings.deviceNameController.text.trim();
    try {
      setDeviceName(name: trimmed);
      _settings.deviceNameController.text = trimmed;
      _persistSettings();
      final next = getSnapshot();
      if (mounted) {
        setState(() => _snapshotNotifier.value = next);
      }
      _showBanner(
        trimmed.isEmpty ? '已恢复使用系统默认本机名称' : '本机名称已更新为「$trimmed」',
        level: BannerLevel.success,
      );
    } catch (error) {
      _showBanner('保存本机名称失败：$error', level: BannerLevel.error);
    }
  }

  void _onTogglePreferredPeer(FfiTrustedPeer peer) {
    final nextPubkey = _settings.preferredPeerPubkey == peer.pubkeyB64
        ? null
        : peer.pubkeyB64;
    try {
      setPreferredPeer(pubkeyB64: nextPubkey);
      setState(() {
        _settings.preferredPeerPubkey = nextPubkey;
        _multiTrustedHintShown = false;
      });
      _persistSettings();
      final label = peer.name.isNotEmpty ? peer.name : peer.fingerprint;
      _showBanner(
        nextPubkey != null ? '已将「$label」设为优先设备' : '已取消优先设备',
        level: BannerLevel.info,
      );
    } catch (error) {
      _showBanner('更新优先设备失败：$error', level: BannerLevel.error);
    }
  }

  void _onReceiverPortChanged(String raw) {
    if (SettingsStore.validateReceiverPort(raw) == null) {
      _persistSettings();
    }
  }

  // --- Receiver Actions (Unified Windows + Android) ---

  Future<void> _runStreamOp(
    Future<void> Function() operation, {
    bool starting = false,
    bool keepError = false,
  }) async {
    if (!mounted || _streamBusy || _cancellingPair) return;
    setState(() {
      _streamBusy = true;
      _busyStarting = starting;
      if (!keepError) _streamError = null;
    });
    _barNotifier.value++;
    _syncLoadingBar();
    try {
      await operation();
    } catch (error) {
      _reportStreamError(error.toString());
    } finally {
      if (mounted) {
        setState(() {
          _snapshotNotifier.value = getSnapshot();
          _streamBusy = false;
          _busyStarting = false;
        });
        _barNotifier.value++;
        _syncLoadingBar();
      }
    }
  }

  Future<void> _toggleReceiver() => _runStreamOp(() async {
    final wasRunning = _isReceiverRunning;
    if (wasRunning) {
      if (_isAndroid) {
        await androidService.invokeMethod<void>('stopService');
      } else {
        await stopEngine();
      }
    } else {
      if (_isSenderRunning || _snapshot.awaitingPairConfirmation != null) {
        _reportStreamError('请先停止发送', level: BannerLevel.warning);
        return;
      }
      final portError = SettingsStore.validateReceiverPort(
        _settings.receiverPort.text,
      );
      if (portError != null) {
        _reportStreamError(portError, level: BannerLevel.warning);
        return;
      }
      final port = int.parse(_settings.receiverPort.text.trim());
      _persistSettings();
      if (_isAndroid) {
        await androidService.invokeMethod<void>('startReceiverService', {
          'port': port,
          'targetBufferMs': _settings.targetBufferMs,
          'tryExclusive': _settings.receiverTryExclusive,
          'adaptiveJitter': _settings.adaptiveJitter,
        });
      } else {
        startAudioReceiver(
          port: port,
          targetBufferMs: _settings.targetBufferMs,
          tryExclusive: false,
          adaptiveJitter: _settings.adaptiveJitter,
        );
        unawaited(_firewall?.check(clearNotice: false));
      }
    }
    if (_isAndroid) {
      final wait = Stopwatch()..start();
      while (mounted &&
          _isReceiverRunning == wasRunning &&
          wait.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  Future<void> _onBufferPresetChanged(double ms) async {
    setState(() {
      _settings.targetBufferMs = ms;
      _streamError = null;
    });
    _persistSettings();
    if (!_isReceiverRunning) return;
    try {
      setTargetBufferMs(targetBufferMs: ms);
    } catch (error) {
      _reportStreamError('更新目标缓冲失败：$error');
    }
  }

  Future<void> _onAdaptiveJitterChanged(bool enabled) async {
    setState(() {
      _settings.adaptiveJitter = enabled;
      _streamError = null;
    });
    _persistSettings();
    if (!_isReceiverRunning) return;
    try {
      setAdaptiveJitter(enabled: enabled);
    } catch (error) {
      _reportStreamError('切换自适应抗抖动失败：$error');
    }
  }

  void _syncPairingDialog(FfiPendingPair? pending) {
    final route = _pairingDialogRoute;
    if (route != null) {
      if (pending?.seq != route.seq && route.isActive) {
        route.navigator!.removeRoute(route);
        _showBanner(
          pending == null ? '对方已取消配对' : '配对请求已更新',
          level: BannerLevel.warning,
        );
      }
      return;
    }

    final lastSeq = _lastPendingPairSeq;
    if (pending != null && (lastSeq == null || pending.seq > lastSeq)) {
      unawaited(_showPairingRequest(pending));
    }
  }

  Future<void> _showPairingRequest(FfiPendingPair pending) async {
    _lastPendingPairSeq = pending.seq;
    final route = _PairingRequestRoute(pending, context.colorScheme.alertScrim);
    _pairingDialogRoute = route;
    try {
      final accept = await Navigator.of(context).push(route);
      if (accept != null &&
          !respondPairingRequest(seq: pending.seq, accept: accept)) {
        final current = getSnapshot().pendingPair;
        _showBanner(
          current == null ? '配对请求已过期' : '配对请求已更新',
          level: BannerLevel.warning,
        );
      }
    } catch (error) {
      _showBanner('提交配对决定失败：$error', level: BannerLevel.error);
    } finally {
      _pairingDialogRoute = null;
    }
  }

  void _revokeTrustedPeer(FfiTrustedPeer peer) {
    try {
      final removed = revokeTrustedPeer(pubkeyB64: peer.pubkeyB64);
      if (_settings.preferredPeerPubkey == peer.pubkeyB64) {
        _settings.preferredPeerPubkey = null;
        try {
          setPreferredPeer(pubkeyB64: null);
        } catch (_) {}
        _persistSettings();
      }
      _refreshTrustedPeers();
      if (!_isAndroid || _androidDiscoveryStarted) {
        _refreshDiscoveredReceivers();
      }
      if (removed) {
        final label = peer.name.isNotEmpty ? peer.name : peer.fingerprint;
        _showBanner('已移除信任设备「$label」', level: BannerLevel.info);
      }
    } catch (error) {
      _showBanner('移除信任设备失败：$error', level: BannerLevel.error);
    }
  }

  // --- Sender Actions (Unified Windows + Android) ---

  Future<void> _handleSenderButton() async {
    if (_cancellingPair) return;
    if (_snapshot.awaitingPairConfirmation != null) {
      setState(() => _cancellingPair = true);
      _cancelledSenderStart = true;
      _autoConnectSuppressed = true;
      _barNotifier.value++;
      _syncLoadingBar();
      try {
        if (_isAndroid) {
          _reverseStopRequested = true;
          await _reverseSender.stop(
            cancellingPair: true,
            snapshotCaptureMode: _snapshot.captureMode,
          );
        } else {
          await stopEngine();
        }
      } catch (error) {
        _reportStreamError('取消配对失败：$error');
      } finally {
        if (mounted) {
          setState(() {
            _snapshotNotifier.value = getSnapshot();
            _cancellingPair = false;
          });
          _barNotifier.value++;
          _syncLoadingBar();
        }
      }
      return;
    }
    if (_streamBusy) return;
    if (_isSenderRunning) {
      await _runStreamOp(() async {
        _autoConnectSuppressed = true;
        _activeUsbSerial = null;
        if (_isAndroid) {
          _reverseStopRequested = true;
          await _reverseSender.stop(
            cancellingPair: false,
            snapshotCaptureMode: _snapshot.captureMode,
          );
        } else {
          await stopEngine();
        }
      });
    } else if (_lastTarget case final target?) {
      _autoConnectSuppressed = false;
      _autoConnectBlockedByAudioDevice = null;
      await _startSender(target);
    } else {
      _reportStreamError('请在附近设备中选择目标设备', level: BannerLevel.warning);
    }
  }

  Future<void> _selectDevice(
    MergedDevice entry,
    DeviceTransportMode mode,
  ) async {
    if (_streamBusy ||
        _cancellingPair ||
        _snapshot.awaitingPairConfirmation != null) {
      return;
    }
    final target = entry.targetFor(mode, _usbDeviceNames);
    if (isLookalikeOfTrusted(
      target,
      _trustedPeers,
      lastTrustedHosts: _lastTrustedHosts,
    )) {
      final proceed = await showFloatingDialog<bool>(
        context: context,
        child: Builder(
          builder: (dialogContext) => AlertDialog(
            title: '同名新设备',
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('继续连接'),
              ),
            ],
            child: Text('已存在同名信任设备「${target.name}」，确定连接此新设备？'),
          ),
        ),
      );
      if (proceed != true || !mounted || _streamBusy || _cancellingPair) return;
    }
    _autoConnectSuppressed = false;
    _autoConnectBlockedByAudioDevice = null;
    await _startSender(target);
  }

  Future<void> _startSender(SenderTarget target, {bool retry = false}) =>
      _runStreamOp(() async {
    if (!retry) _waitingTarget = null;
    if (_isReceiverRunning) {
      _reportStreamError('请先停止接收', level: BannerLevel.warning);
      return;
    }
    if (!_isAndroid &&
        _settings.stopOnAudioDeviceEnabled &&
        _settings.stopOnAudioDevices.isNotEmpty) {
      String? blockedDevice;
      try {
        blockedDevice = activeAutoStopAudioDevice();
      } catch (error) {
        _waitingTarget = null;
        _reportStreamError(error.toString());
        return;
      }
      if (blockedDevice != null) {
        _waitingTarget = null;
        _streamError = null;
        _autoConnectBlockedByAudioDevice = blockedDevice;
        _showBanner(
          '「$blockedDevice」已接入，已拦截发送；如需同时出声请关闭耳机自动断开',
          level: BannerLevel.warning,
        );
        return;
      }
    }
    final switching = _isSenderRunning;
    _lastTarget = target;
    _cancelledSenderStart = false;
    _activeUsbSerial = null;
    final name = target.name;

    if (_isAndroid) {
      _reverseStopRequested = false;
      final reverseTarget = switch (target) {
        Lan(:final host, :final port, :final pubkeyB64) => ReverseLanTarget(
          FfiDiscoveredReceiver(
            fullname: '',
            name: name,
            host: host,
            port: port,
            fingerprint: '',
            pubkeyB64: pubkeyB64 ?? '',
            trusted: false,
          ),
        ),
        UsbLoopback(:final pubkeyB64) => ReverseUsbLoopbackTarget(
          pubkeyB64: pubkeyB64,
          name: name,
        ),
        Usb(:final pubkeyB64) => ReverseUsbLoopbackTarget(
          pubkeyB64: pubkeyB64 ?? '',
          name: name,
        ),
      };
      final ok = await _reverseSender.start(
        target: reverseTarget,
        source: _androidCaptureSource,
        switching: switching,
        sampleFormat: _settings.sampleFormat,
        redundancyMode: _settings.redundancyMode,
        isCancelled: () => !mounted || _cancelledSenderStart,
      );
      if (!mounted || _cancelledSenderStart) return;
      if (ok) {
        _refreshTrustedPeers();
        _refreshDiscoveredReceivers();
        if (target case Lan(:final host, pubkeyB64: final key?)) {
          _lastTrustedHosts[key] = host;
        }
      }
      return;
    }

    final deviceId = _settings.captureMode == 'endpoint_loopback'
        ? _settings.selectedDeviceId
        : null;
    try {
      if (switching) await stopEngine();
      if (!mounted) return;
      switch (target) {
        case Lan(:final host, :final port, :final pubkeyB64):
          await startAudioSender(
            targetHost: host,
            port: port,
            captureMode: _settings.captureMode,
            deviceId: deviceId,
            sampleFormat: _settings.sampleFormat,
            expectedPeerPubkeyB64: pubkeyB64,
            redundancyMode: _settings.redundancyMode,
          );
        case Usb(:final serial, :final port, :final pubkeyB64):
          await startUsbAudioSender(
            serial: serial,
            remotePort: port,
            expectedPeerPubkeyB64: pubkeyB64,
            captureMode: _settings.captureMode,
            deviceId: deviceId,
            sampleFormat: _settings.sampleFormat,
          );
          if (!_cancelledSenderStart) _activeUsbSerial = serial;
        case UsbLoopback(:final pubkeyB64):
          await startLoopbackAudioSender(
            captureMode: _settings.captureMode,
            deviceId: deviceId,
            sampleFormat: _settings.sampleFormat,
            expectedPeerPubkeyB64: pubkeyB64,
          );
      }
      if (!mounted || _cancelledSenderStart) return;
      _waitingTarget = null;
      _streamError = null;
      _refreshTrustedPeers();
      _refreshDiscoveredReceivers();
      if (target case Lan(:final host, pubkeyB64: final key?)) {
        _lastTrustedHosts[key] = host;
      }
      final connection = (target is Usb || target is UsbLoopback)
          ? '已通过 USB 连接'
          : '已连接';
      _showBanner('$connection「$name」并开始发送', level: BannerLevel.success);
    } catch (error) {
      _autoConnectSuppressed = true;
      if (_cancelledSenderStart) return;
      if (DriftlessFormat.isReceiverNotReadyError(error.toString())) {
        // The other side is not listening yet: say so plainly and keep trying
        // quietly, so starting the receiver is all that is left to do.
        if (_waitingTarget == null) {
          _waitingUntil = DateTime.now().add(_waitingTimeout);
        }
        _waitingTarget = target;
        _waitingNextTry = DateTime.now().add(_waitingRetryEvery);
        _reportStreamError(
          '「$name」还没有开启接收，对方开启后会自动连接',
          level: BannerLevel.warning,
        );
        return;
      }
      _waitingTarget = null;
      final connection = (target is Usb || target is UsbLoopback)
          ? 'USB 连接'
          : (switching ? '切换至' : '连接');
      _reportStreamError(
        '$connection「$name」失败：$error',
        level: BannerLevel.warning,
      );
    }
  }, starting: true, keepError: retry);

  Future<void> _refreshDiscovery({bool refreshNetwork = false}) async {
    if (_isAndroid) {
      _ensureAndroidDiscoveryStarted(notify: false);
    }
    try {
      refreshDiscovery();
      if (!_isAndroid) {
        _refreshUsbDevices();
      }
      // Probe replies arrive asynchronously.
      await Future.wait<void>([
        Future<void>.delayed(const Duration(milliseconds: 600)),
        if (refreshNetwork) ...[
          _loadNetworkDetails(),
          if (!_isAndroid) _loadRenderEndpoints(),
        ],
      ]);
      if (!mounted) return;
      _refreshDiscoveredReceivers();
      _refreshTrustedPeers();
      if (refreshNetwork) {
        if (_networkError == null) {
          _showBanner('已刷新网络与附近设备');
        }
      } else {
        _showBanner('已刷新附近设备');
      }
    } catch (error) {
      _showBanner('刷新附近设备失败：$error', level: BannerLevel.error);
    }
  }

  Future<void> _refreshAppBar() async {
    if (_tabIndex == 0 && _role == 'send') {
      await _refreshDiscovery(refreshNetwork: true);
      return;
    }
    await Future.wait<void>([
      _loadNetworkDetails(),
      if (!_isAndroid) _loadRenderEndpoints(),
    ]);
    if (!mounted) return;
    _refreshTrustedPeers();
    if (!_isAndroid) {
      _refreshDiscoveredReceivers();
      _refreshUsbDevices();
      _refreshWatchableEndpoints(notify: false);
    }
    if (_networkError == null) _showBanner('已刷新网络与本机信息');
  }

  // --- Diagnostics Actions ---

  Future<void> _runAudioProbe() async {
    setState(() {
      _audioProbeBusy = true;
      _audioProbeError = null;
    });
    _syncLoadingBar();
    try {
      await runAudioHardwareProbe(tryExclusive: _probeTryExclusive);
    } catch (error) {
      if (mounted) {
        setState(() => _audioProbeError = error.toString());
        _showBanner(error.toString(), level: BannerLevel.error);
      }
    } finally {
      if (mounted) {
        setState(() => _audioProbeBusy = false);
        _syncLoadingBar();
      }
    }
  }

  Future<void> _startUdpProbe() async {
    final port = int.tryParse(_udpPort.text.trim());
    if (port == null || port < 1 || port > 65535) {
      const msg = '请输入 1–65535 之间的有效端口';
      setState(() => _udpMessage = msg);
      _showBanner(msg, level: BannerLevel.warning);
      return;
    }
    try {
      if (_isAndroid) {
        await androidService.invokeMethod<void>('startProbeService', {
          'port': port,
        });
      } else {
        startUdpProbeReceiver(port: port);
      }
      if (mounted) setState(() => _udpMessage = null);
    } catch (error) {
      if (mounted) {
        setState(() => _udpMessage = error.toString());
        _showBanner(error.toString(), level: BannerLevel.error);
      }
    }
  }

  Future<void> _stopUdpProbe() async {
    try {
      if (_isAndroid) {
        await androidService.invokeMethod<void>('stopService');
      } else {
        await stopEngine();
      }
      if (mounted) setState(() => _udpMessage = null);
    } catch (error) {
      if (mounted) {
        setState(() => _udpMessage = error.toString());
        _showBanner(error.toString(), level: BannerLevel.error);
      }
    }
  }

  // --- Android Discovery Helper ---

  void _ensureAndroidDiscoveryStarted({bool notify = true}) {
    if (!_isAndroid || _androidDiscoveryStarted) return;
    _androidDiscoveryStarted = true;
    try {
      startDiscovery();
    } catch (_) {
      _androidDiscoveryStarted = false;
      return;
    }
    _refreshDiscoveredReceivers(notify: notify);
  }

  // --- Navigation Helpers ---

  void _selectTab(int index) {
    if (_tabIndex == index) {
      if (index == 1 && _settingsSubPage != null) {
        setState(() {
          _pageTransitionKind = _PageTransitionKind.popSubPage;
          _settingsSubPage = null;
          _subPageReturnToDashboard = false;
        });
        _barNotifier.value++;
      }
      return;
    }
    setState(() {
      _pageTransitionKind = _PageTransitionKind.tab;
      _tabIndex = index;
      if (index != 1) {
        _settingsSubPage = null;
        _subPageReturnToDashboard = false;
      }
    });
    _barNotifier.value++;
  }

  void _openSettings({
    SettingsSubPage? subPage,
    bool returnToDashboard = false,
  }) {
    if (subPage == SettingsSubPage.audioDeviceAutoStop && !_isAndroid) {
      _refreshWatchableEndpoints(notify: false);
    }
    setState(() {
      _pageTransitionKind = subPage != null
          ? _PageTransitionKind.pushSubPage
          : _PageTransitionKind.tab;
      _tabIndex = 1;
      _settingsSubPage = subPage;
      _subPageReturnToDashboard = subPage != null && returnToDashboard;
    });
    _barNotifier.value++;
  }

  void _popSettingsSubPage() {
    if (_settingsSubPage == null) return;
    final returnToDashboard = _subPageReturnToDashboard;
    setState(() {
      _pageTransitionKind = _PageTransitionKind.popSubPage;
      _settingsSubPage = null;
      _subPageReturnToDashboard = false;
      if (returnToDashboard) {
        _tabIndex = 0;
      }
    });
    _barNotifier.value++;
  }

  double? get _activePageMaxWidth =>
      _tabIndex == 0 ? null : AdaptivePageScrollView.singleColumnMaxWidth;

  List<Widget> _buildDashboardErrorNotices() {
    final engineError = _snapshot.lastError?.trim();
    final activeStreamError = _streamError?.message.trim();
    final hasStreamError =
        activeStreamError != null && activeStreamError.isNotEmpty;
    final hasDistinctEngineError =
        !_isSenderReconnecting &&
        // While waiting for the receiver the friendly notice already explains
        // the engine's raw "control connection closed".
        _waitingTarget == null &&
        engineError != null &&
        engineError.isNotEmpty &&
        (!hasStreamError ||
            (activeStreamError != engineError &&
                !activeStreamError.contains(engineError) &&
                !engineError.contains(activeStreamError)));

    return [
      if (hasStreamError)
        InlineErrorCard(
          message: activeStreamError,
          warning: _streamError?.level == BannerLevel.warning,
          onDismiss: () => setState(() => _streamError = null),
        ),
      if (hasDistinctEngineError) InlineErrorCard(message: engineError),
    ];
  }

  Widget _buildActivePage(BuildContext context, {required bool isMobile}) {
    final maxWidth = _activePageMaxWidth;

    final Widget pageChild;
    final String scrollKey;

    if (_tabIndex == 0) {
      scrollKey = 'scroll_dashboard';
      pageChild = ListenableBuilder(
        listenable: _telemetry,
        builder: (context, _) {
          final errorNotices = _buildDashboardErrorNotices();
          return Column(
            key: const ValueKey('tab_dashboard'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: isMobile ? AppSpacing.md : AppSpacing.lg,
            children: [
              if (isMobile)
                DashboardRoleBar(
                  role: _role,
                  isAndroid: _isAndroid,
                  snapshot: _snapshot,
                  busy: _streamBusy,
                  cancellingPair: _cancellingPair,
                  onRoleChanged: _onRoleChanged,
                ),
              ...errorNotices,
              DashboardView(
                key: const ValueKey('dashboard'),
                waitingForReceiver: _waitingTarget != null,
                role: _role,
                isAndroid: _isAndroid,
                snapshot: _snapshot,
                localIps: _localIps,
                latencyHistory: _latencyHistory,
                latencyRevision: _latencyRevision,
                levelHistory: _levelHistory,
                levelRevision: _levelRevision,
                receiverPortController: _settings.receiverPort,
                targetBufferMs: _settings.targetBufferMs,
                adaptiveJitterEnabled: _settings.adaptiveJitter,
                isReceiverRunning: _isReceiverRunning,
                lastTarget: _lastTarget,
                discoveryOrder: _discoveryOrder,
                lastTrustedHosts: _lastTrustedHosts,
                captureMode: _effectiveCaptureMode,
                redundancyMode: _settings.redundancyMode,
                isSenderRunning: _isSenderRunning,
                discoveredReceivers: _discoveredReceivers,
                usbDevices: _usbDevices,
                activeUsbSerial: _activeUsbSerial,
                usbDeviceNames: _usbDeviceNames,
                trustedPeers: _trustedPeers,
                preferredPeerPubkey: _settings.preferredPeerPubkey,
                busy: _streamBusy,
                busyStarting: _busyStarting,
                cancellingPair: _cancellingPair,
                onBufferPresetChanged: _onBufferPresetChanged,
                onAdaptiveJitterChanged: _onAdaptiveJitterChanged,
                onToggleReceiver: _toggleReceiver,
                onSelectDevice: _selectDevice,
                onRefreshDiscovery: _refreshDiscovery,
                onToggleSender: _handleSenderButton,
                probeUsbReverse: _isAndroid ? probeUsbReverse : null,
                onEnsureDiscovery: _isAndroid
                    ? _ensureAndroidDiscoveryStarted
                    : null,
                firewallVerdict: _isAndroid ? null : _firewall?.verdict,
                onOpenDiagnostics: _isAndroid
                    ? null
                    : () => _openSettings(
                        subPage: SettingsSubPage.diagnostics,
                        returnToDashboard: true,
                      ),
                muteLocalOnStream: _settings.muteLocalOnStream,
                onToggleMuteLocalOnStream: _isAndroid
                    ? null
                    : _onMuteLocalOnStreamChanged,
                stopOnAudioDeviceEnabled: _settings.stopOnAudioDeviceEnabled,
                stopOnAudioDeviceMode: _settings.stopOnAudioDeviceMode,
                stopOnAudioDeviceCount: _settings.stopOnAudioDevices.length,
                stopOnAudioDevices: _settings.stopOnAudioDevices,
                onToggleStopOnAudioDevice: _isAndroid
                    ? null
                    : _onStopOnAudioDeviceEnabledChanged,
                onOpenAutoStopSettings: _isAndroid
                    ? null
                    : () => _openSettings(
                        subPage: SettingsSubPage.audioDeviceAutoStop,
                        returnToDashboard: true,
                      ),
              ),
            ],
          );
        },
      );
    } else if (_settingsSubPage == SettingsSubPage.appearance) {
      scrollKey = 'scroll_settings_appearance';
      pageChild = AppearanceView(
        key: const ValueKey('sub_appearance'),
        settings: widget.appearance,
        onChanged: (appearance) {
          widget.onAppearanceChanged(appearance);
          _persistSettings(appearanceOverride: appearance);
        },
      );
    } else if (_settingsSubPage == SettingsSubPage.audioDeviceAutoStop) {
      scrollKey = 'scroll_settings_audio_device_auto_stop';
      pageChild = AudioDeviceAutoStopView(
        key: const ValueKey('sub_audio_device_auto_stop'),
        enabled: _settings.stopOnAudioDeviceEnabled,
        mode: _settings.stopOnAudioDeviceMode,
        selectedDevices: _settings.stopOnAudioDevices,
        watchableEndpoints: _watchableEndpoints,
        loadingWatchableEndpoints: _loadingWatchableEndpoints,
        muteLocalOnStream: _settings.muteLocalOnStream,
        captureMode: _effectiveCaptureMode,
        onEnabledChanged: _onStopOnAudioDeviceEnabledChanged,
        onModeChanged: _onStopOnAudioDeviceModeChanged,
        onToggleDevice: _onToggleStopOnAudioDevice,
        onRefreshWatchableEndpoints: () => _refreshWatchableEndpoints(),
      );
    } else if (_settingsSubPage == SettingsSubPage.trustedPeers) {
      scrollKey = 'scroll_settings_trusted_peers';
      pageChild = TrustedPeersView(
        key: const ValueKey('sub_trusted_peers'),
        isAndroid: _isAndroid,
        trustedPeers: _trustedPeers,
        discoveredReceivers: _discoveredReceivers,
        preferredPeerPubkey: _settings.preferredPeerPubkey,
        onTogglePreferredPeer: _onTogglePreferredPeer,
        onRevokeTrustedPeer: _revokeTrustedPeer,
      );
    } else if (_settingsSubPage == SettingsSubPage.about) {
      scrollKey = 'scroll_settings_about';
      pageChild = AboutView(
        key: const ValueKey('sub_about'),
        updates: _updates,
        onInstallStarted: _isAndroid ? () {} : _quitForInstall,
      );
    } else if (_settingsSubPage == SettingsSubPage.diagnostics) {
      scrollKey = 'scroll_settings_diagnostics';
      pageChild = ListenableBuilder(
        listenable: _snapshotNotifier,
        builder: (context, _) => DiagnosticsView(
          key: const ValueKey('sub_diagnostics'),
          snapshot: _snapshot,
          instanceId: _instanceId,
          localIps: _localIps,
          networkError: _networkError,
          probeTryExclusive: _probeTryExclusive,
          audioProbeBusy: _audioProbeBusy,
          audioProbeError: _audioProbeError,
          udpPortController: _udpPort,
          udpMessage: _udpMessage,
          onRefreshNetwork: _loadNetworkDetails,
          onProbeTryExclusiveChanged: (v) =>
              setState(() => _probeTryExclusive = v),
          onRunAudioProbe: _runAudioProbe,
          onStartUdpProbe: _startUdpProbe,
          onStopUdpProbe: _stopUdpProbe,
          onExportLatencyTrace: exportLatencyTrace,
          activeRole: _role,
          firewallController: _firewall,
        ),
      );
    } else {
      scrollKey = 'scroll_settings_root';
      pageChild = ListenableBuilder(
        listenable: _snapshotNotifier,
        builder: (context, _) => SettingsView(
          key: const ValueKey('tab_settings'),
          isAndroid: _isAndroid,
          activeRole: _role,
          snapshot: _snapshot,
          busy: _streamBusy,
          isReceiverRunning: _isReceiverRunning,
          isSenderRunning: _isSenderRunning,
          defaultRole: _settings.defaultRole,
          autoEnterRole: _settings.autoEnterRole,
          autoReconnect: _settings.autoReconnect,
          muteLocalOnStream: _settings.muteLocalOnStream,
          closeToTray: _settings.closeToTray,
          launchAtStartup: _settings.launchAtStartup,
          pauseOnNoisy: _settings.pauseOnNoisy,
          multiDevicePolicy: _settings.multiDevicePolicy,
          deviceNameController: _settings.deviceNameController,
          trustedPeers: _trustedPeers,
          discoveredReceivers: _discoveredReceivers,
          receiverPortController: _settings.receiverPort,
          targetBufferMs: _settings.targetBufferMs,
          adaptiveJitterEnabled: _settings.adaptiveJitter,
          receiverTryExclusive: _settings.receiverTryExclusive,
          captureMode: _effectiveCaptureMode,
          sampleFormat: _settings.sampleFormat,
          redundancyMode: _settings.redundancyMode,
          endpoints: _endpoints,
          selectedDeviceId: _settings.selectedDeviceId,
          loadingEndpoints: _loadingEndpoints,
          stopOnAudioDeviceEnabled: _settings.stopOnAudioDeviceEnabled,
          stopOnAudioDeviceMode: _settings.stopOnAudioDeviceMode,
          stopOnAudioDevices: _settings.stopOnAudioDevices,
          appearanceSummary: widget.appearance.summaryLabel,
          onDefaultRoleChanged: _onDefaultRoleChanged,
          onAutoEnterRoleChanged: _onAutoEnterRoleChanged,
          onAutoReconnectChanged: _onAutoReconnectChanged,
          onMuteLocalOnStreamChanged: _onMuteLocalOnStreamChanged,
          onOpenAutoStopSettings: _isAndroid
              ? null
              : () => _openSettings(
                  subPage: SettingsSubPage.audioDeviceAutoStop,
                ),
          onCloseToTrayChanged: _onCloseToTrayChanged,
          onLaunchAtStartupChanged: _onLaunchAtStartupChanged,
          onPauseOnNoisyChanged: _onPauseOnNoisyChanged,
          onMultiDevicePolicyChanged: _onMultiDevicePolicyChanged,
          onSaveDeviceName: _onSaveDeviceName,
          onOpenTrustedPeers: () =>
              _openSettings(subPage: SettingsSubPage.trustedPeers),
          onReceiverPortChanged: _onReceiverPortChanged,
          onBufferPresetChanged: _onBufferPresetChanged,
          onAdaptiveJitterChanged: _onAdaptiveJitterChanged,
          onTryExclusiveChanged: (v) {
            setState(() => _settings.receiverTryExclusive = v);
            _persistSettings();
          },
          onCaptureModeChanged: (mode) {
            setState(() => _settings.captureMode = mode);
            _persistSettings();
            if (mode == 'endpoint_loopback' && _endpoints.isEmpty) {
              unawaited(_loadRenderEndpoints());
            }
          },
          onDeviceChanged: (id) {
            setState(() => _settings.selectedDeviceId = id);
            _persistSettings();
          },
          onRefreshEndpoints: _loadRenderEndpoints,
          onSampleFormatChanged: (fmt) {
            setState(() => _settings.sampleFormat = fmt);
            _persistSettings();
          },
          onRedundancyModeChanged: (mode) {
            setState(() => _settings.redundancyMode = mode);
            _persistSettings();
          },
          onOpenAppearance: () =>
              _openSettings(subPage: SettingsSubPage.appearance),
          onOpenDiagnostics: () =>
              _openSettings(subPage: SettingsSubPage.diagnostics),
          aboutSummary: _updates.hasUpdate
              ? 'v${_updates.current} · 有新版本 v${_updates.release?.version}'
              : 'v${_updates.current}',
          onOpenAbout: () => _openSettings(subPage: SettingsSubPage.about),
        ),
      );
    }

    return AdaptivePageScrollView(
      key: ValueKey(scrollKey),
      isMobile: isMobile,
      maxWidth: maxWidth,
      child: pageChild,
    );
  }

  Widget _buildAppBar(BuildContext context, {required bool isMobile}) {
    final glass = LiquidGlassScope.of(context);
    final inSubPage = _tabIndex == 1 && _settingsSubPage != null;

    final title = switch ((_tabIndex, _settingsSubPage)) {
      (0, _) => '仪表盘',
      (1, SettingsSubPage.appearance) => '外观与主题',
      (1, SettingsSubPage.diagnostics) => '网络与硬件诊断',
      (1, SettingsSubPage.about) => '关于与更新',
      (1, SettingsSubPage.audioDeviceAutoStop) => '连入耳机时自动断开',
      (1, SettingsSubPage.trustedPeers) => '已信任设备',
      _ => '设置',
    };

    // Keep strictly 1 refresh per scope: Settings root, Diagnostics, and
    // Dashboard Send already have dedicated card-level refresh buttons.
    final showRefresh = _tabIndex == 0 && _role == 'receive';

    final actions = <Widget>[
      if (!isMobile && _tabIndex == 0)
        Center(
          child: DashboardRoleSwitch(
            role: _role,
            isAndroid: _isAndroid,
            snapshot: _snapshot,
            busy: _streamBusy,
            cancellingPair: _cancellingPair,
            compact: true,
            onRoleChanged: _onRoleChanged,
          ),
        ),
      if (showRefresh)
        TonalButtonTheme(
          glass: glass,
          size: TonalButtonSize.bar,
          child: ElasticPress(
            child: IconButton(
              tooltip: '刷新局域网 IP',
              onPressed: _refreshAppBar,
              icon: const GlyphIcon(
                DriftlessGlyphs.refresh,
                size: 20,
                fill: 0,
              ),
            ),
          ),
        ),
    ];

    final leading = inSubPage
        ? Center(
            child: TonalButtonTheme(
              glass: glass,
              size: TonalButtonSize.bar,
              child: ElasticPress(
                child: IconButton(
                  tooltip: _subPageReturnToDashboard ? '返回仪表盘' : '返回设置',
                  onPressed: _popSettingsSubPage,
                  icon: const GlyphIcon(DriftlessGlyphs.back, size: 20),
                ),
              ),
            ),
          )
        : null;

    return AdaptivePageAppBar(
      isMobile: isMobile,
      title: title,
      maxWidth: _activePageMaxWidth,
      leading: leading,
      actions: actions,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = ViewScope.isMobileOf(context);
    final cs = context.colorScheme;
    final useSlideTransition = _pageTransitionKind != _PageTransitionKind.tab;

    final scaffold = PrismScaffold(
      bar: ScaffoldBar(
        isCompact: false,
        backgroundColor: Colors.transparent,
        listenable: _barNotifier,
        loading: _loadingNotifier,
        builder: (context) => _buildAppBar(context, isMobile: isMobile),
      ),
      foot: isMobile
          ? NavigationDock(
              destinations: [
                for (final d in _destinations)
                  NavigationDockDestination(glyph: d.glyph, label: d.label),
              ],
              selectedIndex: _tabIndex,
              onSelected: _selectTab,
            )
          : null,
      footInset: isMobile ? NavigationDock.insetOf(context) : 0,
      body: Builder(
        builder: (bodyContext) => PageTransitionSwitcher(
          duration: const Duration(milliseconds: 240),
          reverse: _pageTransitionKind == _PageTransitionKind.popSubPage,
          layoutBuilder: (entries) => Stack(
            fit: StackFit.expand,
            alignment: Alignment.topLeft,
            children: entries,
          ),
          transitionBuilder: (child, primary, secondary) => useSlideTransition
              ? _SubPageSlideTransition(
                  animation: primary,
                  secondaryAnimation: secondary,
                  child: child,
                )
              : FadeThroughTransition(
                  animation: primary,
                  secondaryAnimation: secondary,
                  child: child,
                ),
          child: _buildActivePage(bodyContext, isMobile: isMobile),
        ),
      ),
    );

    // Scope transient banners strictly inside the content area (respecting the
    // desktop sidebar width) and strictly below the 72px AppBar so they never
    // obscure the page title or integrated Role Switch.
    final Widget contentHost = BannerHost(
      key: _bannerHostKey,
      stacked: false,
      topInset: pageToolbarHeight + AppSpacing.sm,
      child: scaffold,
    );

    final Widget shell = isMobile
        ? contentHost
        : Surface(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: cs.chromeSurface,
                    border: Border(right: Divider.createBorderSide(context)),
                  ),
                  child: NavigationSidebar(
                    destinations: [
                      for (final d in _destinations)
                        SidebarDestination(glyph: d.glyph, label: d.label),
                    ],
                    selectedIndex: _tabIndex,
                    expanded: _sidebarExpanded,
                    onSelected: _selectTab,
                    onToggle: () =>
                        setState(() => _sidebarExpanded = !_sidebarExpanded),
                  ),
                ),
                Expanded(child: contentHost),
              ],
            ),
          );

    return PopScope(
      canPop: _tabIndex != 1 || _settingsSubPage == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _tabIndex == 1 && _settingsSubPage != null) {
          _popSettingsSubPage();
        }
      },
      child: shell,
    );
  }
}

class _PairingRequestRoute extends PopupRoute<bool>
    with AlertMotionRouteMixin<bool> {
  _PairingRequestRoute(this.pending, this.barrierColor);

  final FfiPendingPair pending;
  BigInt get seq => pending.seq;

  @override
  final Color barrierColor;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final name = pending.name.isNotEmpty ? pending.name : pending.host;
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: SafeArea(
        child: SurfaceScope(
          level: SurfaceLevel.floatingOf(context.colorScheme),
          child: PopScope<bool>(
            canPop: false,
            child: AlertDialog(
              title: '「$name」请求配对',
              actions: [
                TextButton(
                  onPressed: () => navigator!.pop(false),
                  child: const Text('拒绝'),
                ),
                TextButton(
                  onPressed: () => navigator!.pop(true),
                  child: const Text('允许'),
                ),
              ],
              child: Text(
                '${pending.host} · 校验码 ${pending.sasCode}\n允许后将信任对方',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Crisp directional slide + fade transition used when entering or leaving a
/// secondary [SettingsSubPage], while top-level tab switches keep FadeThrough.
class _SubPageSlideTransition extends StatelessWidget {
  const _SubPageSlideTransition({
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  static final _enterOffset = Tween<Offset>(
    begin: const Offset(0.06, 0),
    end: Offset.zero,
  ).chain(CurveTween(curve: Easing.emphasizedDecelerate));
  static final _exitOffset = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(-0.04, 0),
  ).chain(CurveTween(curve: Easing.standard));
  static final _enterFade = Tween<double>(
    begin: 0.0,
    end: 1.0,
  ).chain(CurveTween(curve: Easing.emphasizedDecelerate));
  static final _exitFade = Tween<double>(
    begin: 1.0,
    end: 0.0,
  ).chain(CurveTween(curve: Easing.standard));

  @override
  Widget build(BuildContext context) {
    if (context.disableAnimations) return child;
    return SlideTransition(
      position: secondaryAnimation.drive(_exitOffset),
      child: FadeTransition(
        opacity: secondaryAnimation.drive(_exitFade),
        child: SlideTransition(
          position: animation.drive(_enterOffset),
          child: FadeTransition(
            opacity: animation.drive(_enterFade),
            child: child,
          ),
        ),
      ),
    );
  }
}
