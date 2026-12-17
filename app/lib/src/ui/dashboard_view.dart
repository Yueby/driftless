import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rust/api.dart';
import '../sender_controller.dart';
import 'device_merge.dart';
import 'firewall_card.dart';
import 'format.dart';
import 'glyphs.dart';
import 'transport_mode_switch.dart';
import 'widgets.dart';

/// Unified role-driven Dashboard shared identically by Windows and Android:
/// - Hero card: status, active peer / local address, transport, start/stop.
/// - Two live sparkline cards: end-to-end latency and live RMS level.
/// - Send role: quick toggles (Windows), nearby receivers + telemetry.
/// - Receive role: buffer presets + telemetry.
class DashboardView extends StatefulWidget {
  const DashboardView({
    super.key,
    required this.role,
    required this.isAndroid,
    required this.snapshot,
    required this.localIps,
    required this.latencyHistory,
    required this.latencyRevision,
    required this.levelHistory,
    required this.levelRevision,
    required this.receiverPortController,
    required this.targetBufferMs,
    required this.adaptiveJitterEnabled,
    required this.isReceiverRunning,
    required this.lastTarget,
    required this.discoveryOrder,
    required this.lastTrustedHosts,
    required this.captureMode,
    required this.redundancyMode,
    required this.isSenderRunning,
    required this.discoveredReceivers,
    required this.usbDevices,
    required this.activeUsbSerial,
    required this.usbDeviceNames,
    required this.trustedPeers,
    required this.preferredPeerPubkey,
    required this.busy,
    required this.busyStarting,
    required this.cancellingPair,
    required this.onBufferPresetChanged,
    required this.onAdaptiveJitterChanged,
    required this.onToggleReceiver,
    required this.onSelectDevice,
    required this.onRefreshDiscovery,
    required this.onToggleSender,
    this.waitingForReceiver = false,
    this.probeUsbReverse,
    this.onEnsureDiscovery,
    this.firewallVerdict,
    this.onOpenDiagnostics,
    this.firewallHintDelay = const Duration(seconds: 20),
    this.muteLocalOnStream = false,
    this.onToggleMuteLocalOnStream,
    this.stopOnAudioDeviceEnabled = false,
    this.stopOnAudioDeviceMode = 'any',
    this.stopOnAudioDeviceCount = 0,
    this.stopOnAudioDevices = const [],
    this.onToggleStopOnAudioDevice,
    this.onOpenAutoStopSettings,
  });

  /// Active dashboard role: `'send'` or `'receive'`.
  final String role;
  final bool isAndroid;
  final FfiEngineSnapshot snapshot;
  final List<String> localIps;

  final List<double> latencyHistory;
  final int latencyRevision;
  final List<double> levelHistory;
  final int levelRevision;

  // Receive role
  final TextEditingController receiverPortController;
  final double targetBufferMs;
  final bool adaptiveJitterEnabled;
  final bool isReceiverRunning;

  // Send role
  final SenderTarget? lastTarget;
  final Map<({bool usb, String id}), int> discoveryOrder;
  final Map<String, String> lastTrustedHosts;
  final String captureMode;
  final String redundancyMode;
  final bool isSenderRunning;
  final List<FfiDiscoveredReceiver> discoveredReceivers;
  final List<FfiUsbDevice> usbDevices;
  final String? activeUsbSerial;
  final Map<String, String> usbDeviceNames;

  // Shared security, multi-device & actions
  final List<FfiTrustedPeer> trustedPeers;
  final String? preferredPeerPubkey;
  final bool busy;
  final bool busyStarting;
  final bool cancellingPair;
  final ValueChanged<double> onBufferPresetChanged;
  final ValueChanged<bool> onAdaptiveJitterChanged;
  final VoidCallback onToggleReceiver;
  final void Function(MergedDevice, DeviceTransportMode) onSelectDevice;
  final VoidCallback onRefreshDiscovery;
  final VoidCallback onToggleSender;

  /// True while the selected target has not started its receiver yet and the
  /// app is retrying the connection in the background.
  final bool waitingForReceiver;

  /// Android-only probe for `adb reverse` USB loopback (`127.0.0.1:19482`),
  /// polled at ~0.5 Hz only while the send role is visible and idle.
  final UsbReverseProbe? probeUsbReverse;

  /// Ensures Android LAN discovery has been started when entering send mode.
  final VoidCallback? onEnsureDiscovery;

  /// Cached Windows inbound firewall verdict checked when receiving starts.
  final String? firewallVerdict;

  /// Opens the Diagnostics sub-page from the Windows firewall waiting hint.
  final VoidCallback? onOpenDiagnostics;

  /// Delay before surfacing the Windows firewall waiting hint.
  final Duration firewallHintDelay;

  /// Windows send-mode quick toggles for local mute (process_loopback) and
  /// auto-stopping when selected audio endpoints connect or become default.
  final bool muteLocalOnStream;
  final ValueChanged<bool>? onToggleMuteLocalOnStream;
  final bool stopOnAudioDeviceEnabled;
  final String stopOnAudioDeviceMode;
  final int stopOnAudioDeviceCount;
  final List<FfiStoredAudioDevice> stopOnAudioDevices;
  final ValueChanged<bool>? onToggleStopOnAudioDevice;
  final VoidCallback? onOpenAutoStopSettings;

  @override
  State<DashboardView> createState() => _DashboardViewState();
}

class _DashboardViewState extends State<DashboardView>
    with WidgetsBindingObserver {
  static const Duration _usbProbeInterval = Duration(seconds: 2);

  Timer? _usbProbeTimer;
  Timer? _firewallWaitTimer;
  bool _firewallWaitElapsed = false;
  bool _usbReverseAvailable = false;
  bool _usbProbeInFlight = false;
  bool _appVisible = true;
  bool _tickerEnabled = true;

  static bool _isLifecycleVisible(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  bool get _isReceiving => widget.role == 'receive';

  bool get _isRunning =>
      _isReceiving ? widget.isReceiverRunning : widget.isSenderRunning;

  bool get _isReconnecting => widget.snapshot.state == 'Reconnecting';

  bool get _isStreaming =>
      widget.snapshot.state == 'Sending' ||
      widget.snapshot.state == 'ReceivingStreaming';

  bool get _isProbeActive => widget.snapshot.state == 'UdpProbeReceiving';

  bool get _isSwitching =>
      widget.busyStarting ||
      _isReconnecting ||
      widget.snapshot.awaitingPairConfirmation != null;

  bool get _isUsbTransport => widget.snapshot.transportMode == 'usb_tcp';

  bool get _isWindowsWaiting =>
      !widget.isAndroid &&
      _isReceiving &&
      widget.snapshot.state == 'ReceivingWaiting';

  bool get _isAndroidPlaybackCaptureMode {
    final mode = _isStreaming
        ? widget.snapshot.captureMode
        : widget.captureMode;
    final resolved =
        ReverseAudioSource.fromCaptureMode(mode) ??
        ReverseAudioSource.androidPlayback;
    return resolved == ReverseAudioSource.androidPlayback;
  }

  bool get _shouldProbeUsb =>
      widget.isAndroid &&
      !_isReceiving &&
      widget.probeUsbReverse != null &&
      _appVisible &&
      _tickerEnabled &&
      !widget.isSenderRunning &&
      !widget.isReceiverRunning &&
      !_isProbeActive &&
      widget.snapshot.awaitingPairConfirmation == null &&
      !widget.busy &&
      !widget.busyStarting &&
      !widget.cancellingPair;

  void _syncFirewallWaitTimer({bool restart = false}) {
    if (!_isWindowsWaiting) {
      _firewallWaitTimer?.cancel();
      _firewallWaitTimer = null;
      _firewallWaitElapsed = false;
      return;
    }
    if (restart) {
      _firewallWaitTimer?.cancel();
      _firewallWaitTimer = null;
      _firewallWaitElapsed = false;
    }
    if (_firewallWaitTimer == null && !_firewallWaitElapsed) {
      if (widget.firewallHintDelay <= Duration.zero) {
        _firewallWaitElapsed = true;
      } else {
        _firewallWaitTimer = Timer(widget.firewallHintDelay, () {
          if (!mounted || !_isWindowsWaiting) return;
          setState(() => _firewallWaitElapsed = true);
        });
      }
    }
  }

  void _syncUsbProbe({bool restart = false}) {
    if (!_shouldProbeUsb) {
      _usbProbeTimer?.cancel();
      _usbProbeTimer = null;
      return;
    }
    if (restart) {
      _usbProbeTimer?.cancel();
      _usbProbeTimer = null;
    }
    if (_usbProbeTimer == null) {
      unawaited(_runUsbProbe());
      _usbProbeTimer = Timer.periodic(_usbProbeInterval, (_) {
        unawaited(_runUsbProbe());
      });
    }
  }

  Future<void> _runUsbProbe() async {
    if (_usbProbeInFlight || !_shouldProbeUsb) return;
    final probe = widget.probeUsbReverse;
    if (probe == null) return;
    _usbProbeInFlight = true;
    try {
      final available = await probe();
      if (!mounted || !_shouldProbeUsb) return;
      if (available != _usbReverseAvailable) {
        setState(() => _usbReverseAvailable = available);
      }
    } catch (_) {
      if (!mounted || !_shouldProbeUsb) return;
      if (_usbReverseAvailable) {
        setState(() => _usbReverseAvailable = false);
      }
    } finally {
      _usbProbeInFlight = false;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appVisible = _isLifecycleVisible(WidgetsBinding.instance.lifecycleState);
    _syncFirewallWaitTimer();
    if (widget.isAndroid && !_isReceiving && widget.onEnsureDiscovery != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onEnsureDiscovery?.call();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _syncUsbProbe();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = _isLifecycleVisible(state);
    if (visible == _appVisible) return;
    _appVisible = visible;
    _syncUsbProbe();
  }

  @override
  void didUpdateWidget(DashboardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final enteredAndroidSend =
        widget.isAndroid &&
        !_isReceiving &&
        (!oldWidget.isAndroid || oldWidget.role == 'receive');
    if (enteredAndroidSend && widget.onEnsureDiscovery != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onEnsureDiscovery?.call();
      });
    }
    if ((!widget.isAndroid || _isReceiving) && _usbReverseAvailable) {
      _usbReverseAvailable = false;
    }
    _syncUsbProbe(
      restart:
          oldWidget.probeUsbReverse != widget.probeUsbReverse ||
          oldWidget.isAndroid != widget.isAndroid ||
          oldWidget.role != widget.role,
    );
    _syncFirewallWaitTimer(
      restart:
          oldWidget.firewallHintDelay != widget.firewallHintDelay ||
          oldWidget.isAndroid != widget.isAndroid ||
          oldWidget.role != widget.role,
    );
  }

  @override
  void dispose() {
    _usbProbeTimer?.cancel();
    _firewallWaitTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  String get _receiverDisplayPort =>
      DriftlessFormat.receiverDisplayPort(widget.receiverPortController.text);

  String? get _aaudioText {
    final mode = widget.snapshot.aaudioSharingMode;
    if (mode == null || mode.isEmpty) return null;
    final burst = widget.snapshot.aaudioBurstFrames;
    return burst > 0 ? '$mode · ${burst}f' : mode;
  }

  int get _effectiveAdaptiveMs => widget.snapshot.adaptiveTargetMs > 0
      ? widget.snapshot.adaptiveTargetMs.round()
      : widget.targetBufferMs.round();

  String? get _activeUsbName {
    final serial = widget.activeUsbSerial;
    if (serial != null) {
      return widget.usbDeviceNames[serial] ??
          widget.usbDevices
              .where((device) => device.serial == serial)
              .firstOrNull
              ?.model ??
          widget.snapshot.peerName;
    }
    return widget.snapshot.peerName;
  }

  String _resolveUsbDeviceName(String serial) {
    final learned = widget.usbDeviceNames[serial]?.trim();
    if (learned != null && learned.isNotEmpty) return learned;
    final device = widget.usbDevices
        .where((d) => d.serial == serial)
        .firstOrNull;
    final known = device?.knownName?.trim();
    if (known != null && known.isNotEmpty) return known;
    final model = device?.model.trim();
    if (model != null && model.isNotEmpty) return model;
    return serial;
  }

  (String, StatusTone) _statusBadge() {
    if (widget.snapshot.awaitingPairConfirmation != null) {
      return ('等待确认', StatusTone.waiting);
    }
    // The target has not started its receiver yet; the app keeps retrying, so
    // this is a calm waiting state rather than a connection error.
    if (widget.waitingForReceiver && widget.snapshot.state != 'Sending') {
      return ('等待对方开启', StatusTone.waiting);
    }
    return switch (widget.snapshot.state) {
      'ReceivingStreaming' when _isReceiving && widget.snapshot.playbackMuted =>
        ('已静音', StatusTone.waiting),
      'ReceivingStreaming' => ('接收中', StatusTone.active),
      'Sending' => ('发送中', StatusTone.active),
      'Reconnecting' => (
        widget.snapshot.reconnectAttempt > 0
            ? '重连中 #${widget.snapshot.reconnectAttempt}'
            : '重连中',
        StatusTone.waiting,
      ),
      'ReceivingWaiting' => ('等待连接', StatusTone.waiting),
      'Error' => ('连接异常', StatusTone.error),
      _ => ('待机', StatusTone.idle),
    };
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final isMobile = ViewScope.isMobileOf(context);
    final minTarget = (widget.isAndroid || isMobile) ? 44.0 : 36.0;
    final showBluetoothWarning = _isReceiving && snapshot.isBluetoothRoute;
    final btRouteName =
        (snapshot.audioRouteName != null && snapshot.audioRouteName!.isNotEmpty)
        ? snapshot.audioRouteName!
        : '蓝牙音频';
    final showFirewallHint =
        _isWindowsWaiting &&
        _firewallWaitElapsed &&
        isFirewallVerdictBlocking(widget.firewallVerdict);
    final showMuteQuickToggle =
        !widget.isAndroid &&
        !_isReceiving &&
        widget.captureMode == 'process_loopback' &&
        widget.onToggleMuteLocalOnStream != null;
    final showAutoStopQuickToggle =
        !widget.isAndroid &&
        !_isReceiving &&
        (widget.onToggleStopOnAudioDevice != null ||
            widget.onOpenAutoStopSettings != null);
    final showQuickBar = showMuteQuickToggle || showAutoStopQuickToggle;
    final windowsUsbStatusCard = (!widget.isAndroid && _isReceiving)
        ? _buildWindowsUsbStatusCard(
            context,
            receiving: widget.isReceiverRunning,
          )
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final contentWidth = constraints.maxWidth;
        final wide = contentWidth >= 900;
        final splitLower = contentWidth >= 960;
        final ultraWide = contentWidth >= 1560;
        final sectionGap = ultraWide
            ? AppSpacing.xl
            : (wide ? AppSpacing.lg : AppSpacing.md);
        final heroCard = _buildHeroCard(
          context,
          wide: wide,
          ultraWide: ultraWide,
          minTarget: minTarget,
        );
        final latencyCard = _buildLatencySparkline(context);
        final levelCard = _buildLevelSparkline(context);
        final telemetryColumns = _isReceiving
            ? (ultraWide ? 4 : 2)
            : (ultraWide || (wide && !splitLower) ? 4 : 2);
        final telemetryCard = _TelemetryCard(
          isReceiving: _isReceiving,
          isAndroid: widget.isAndroid,
          minTarget: minTarget,
          snapshot: snapshot,
          isStreaming: _isStreaming,
          isSwitching: _isSwitching,
          isUsbTransport: _isUsbTransport,
          captureMode: widget.captureMode,
          redundancyMode: widget.redundancyMode,
          aaudioText: _aaudioText,
          columns: telemetryColumns,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: sectionGap,
                  children: [
                    Expanded(flex: ultraWide ? 4 : 5, child: heroCard),
                    Expanded(flex: 3, child: latencyCard),
                    Expanded(flex: 3, child: levelCard),
                  ],
                ),
              )
            else ...[
              heroCard,
              const SizedBox(height: AppSpacing.md),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.md,
                  children: [
                    Expanded(child: latencyCard),
                    Expanded(child: levelCard),
                  ],
                ),
              ),
            ],
            if (showBluetoothWarning) ...[
              SizedBox(height: sectionGap),
              BluetoothRouteWarningCard(routeName: btRouteName),
            ],
            if (windowsUsbStatusCard != null) ...[
              SizedBox(height: sectionGap),
              windowsUsbStatusCard,
            ],
            if (showFirewallHint) ...[
              SizedBox(height: sectionGap),
              _buildFirewallHintBox(context, minTarget: minTarget),
            ],
            if (showQuickBar) ...[
              SizedBox(height: sectionGap),
              _buildSendQuickControlBar(
                context,
                minTarget: minTarget,
                showMute: showMuteQuickToggle,
                showAutoStop: showAutoStopQuickToggle,
              ),
            ],
            SizedBox(height: sectionGap),
            if (!_isReceiving && splitLower)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: sectionGap,
                children: [
                  Expanded(
                    flex: 6,
                    child: _buildNearbyReceiversCard(
                      context,
                      minTarget: minTarget,
                    ),
                  ),
                  Expanded(flex: 5, child: telemetryCard),
                ],
              )
            else if (!_isReceiving) ...[
              _buildNearbyReceiversCard(context, minTarget: minTarget),
              SizedBox(height: sectionGap),
              telemetryCard,
            ] else if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: sectionGap,
                children: [
                  Expanded(flex: 5, child: _buildBufferCard(context)),
                  Expanded(flex: 6, child: telemetryCard),
                ],
              )
            else ...[
              _buildBufferCard(context),
              const SizedBox(height: AppSpacing.md),
              telemetryCard,
            ],
          ],
        );
      },
    );
  }

  Widget _buildFirewallHintBox(
    BuildContext context, {
    required double minTarget,
  }) {
    final cs = context.colorScheme;
    return Semantics(
      liveRegion: true,
      child: QuietNoticeBox(
        message: '还没有设备连接，可能被 Windows 防火墙拦截，可去「诊断」一键放行或改用 USB 连接',
        tone: NoticeTone.warning,
        action: widget.onOpenDiagnostics == null
            ? null
            : ElasticButton(
                child: FilledButton(
                  onPressed: widget.onOpenDiagnostics,
                  style: ButtonStyle.from(
                    backgroundColor: cs.onWarningContainer.withValues(
                      alpha: 0.14,
                    ),
                    foregroundColor: cs.onWarningContainer,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                    ),
                    minimumSize: Size(0, minTarget),
                  ),
                  child: const Text('去诊断'),
                ),
              ),
      ),
    );
  }

  Widget? _buildWindowsUsbStatusCard(
    BuildContext context, {
    required bool receiving,
  }) {
    final cs = context.colorScheme;
    final readySerials = widget.snapshot.usbReverseReady;
    final rawError = widget.snapshot.usbReverseError?.trim();
    final hasError = rawError != null && rawError.isNotEmpty;

    if (readySerials.isEmpty && !hasError && !receiving) {
      return null;
    }

    if (hasError && readySerials.isEmpty) {
      return QuietNoticeBox(
        message: 'USB 通道暂不可用：$rawError',
        tone: NoticeTone.warning,
      );
    }

    if (readySerials.isNotEmpty) {
      final names = readySerials.map(_resolveUsbDeviceName).join('、');
      return Card(
        inert: true,
        radius: AppCorner.xl,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final label = Row(
                mainAxisSize: MainAxisSize.min,
                spacing: AppSpacing.xs + 2,
                children: [
                  GlyphIcon(
                    DriftlessGlyphs.usb,
                    size: 14,
                    color: cs.onSurfaceVariant,
                  ),
                  Text(
                    'USB 连接',
                    style: AppTextStyle.footnote
                        .of(context, emphasized: true)
                        .copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              );
              final badge = DriftlessChip(
                label: 'USB 已就绪 · $names',
                showDot: true,
                tone: ChipTone.success,
              );
              final compact = constraints.maxWidth < 340;
              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  spacing: AppSpacing.xs + 2,
                  children: [label, badge],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                spacing: AppSpacing.md,
                children: [
                  label,
                  const Spacer(),
                  Flexible(
                    flex: 3,
                    child: Align(
                      alignment: Alignment.centerRight,
                      widthFactor: 1.0,
                      child: badge,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    }

    return Card(
      inert: true,
      radius: AppCorner.xl,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.sm,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: GlyphIcon(
                DriftlessGlyphs.usb,
                size: 14,
                color: cs.onSurfaceVariant,
              ),
            ),
            Expanded(
              child: Wrap(
                spacing: AppSpacing.sm,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'USB 连接',
                    style: AppTextStyle.footnote
                        .of(context, emphasized: true)
                        .copyWith(color: cs.onSurfaceVariant),
                  ),
                  Text(
                    '用数据线连接设备并开启 USB 调试，即可走 USB',
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: cs.onSurfaceVariant, height: 1.35),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroCard(
    BuildContext context, {
    required bool wide,
    required bool ultraWide,
    required double minTarget,
  }) {
    final cs = context.colorScheme;
    final snapshot = widget.snapshot;
    final (statusLabel, statusTone) = _statusBadge();
    final orderedIps = DriftlessFormat.orderLocalIps(widget.localIps);
    final primaryIp = orderedIps.isNotEmpty ? orderedIps.first : null;
    final peerHost = DriftlessFormat.parsePeerHost(snapshot.peerAddr);
    final awaitingPair = snapshot.awaitingPairConfirmation;

    final usbTarget =
        (_isStreaming && _isUsbTransport) ||
        (!_isReceiving &&
            !_isRunning &&
            (widget.lastTarget is Usb || widget.lastTarget is UsbLoopback));
    final Widget? transportChip = usbTarget
        ? const DriftlessChip(
            label: '有线',
            glyph: DriftlessGlyphs.usb,
            tone: ChipTone.accent,
          )
        : (_isStreaming && snapshot.transportMode == 'udp')
        ? const DriftlessChip(
            label: '无线',
            glyph: DriftlessGlyphs.network,
            tone: ChipTone.neutral,
          )
        : null;

    final textScaler = MediaQuery.textScalerOf(context);
    final statusRowHeight = math.max(
      24.0,
      textScaler.scale(AppTextStyle.caption1.leading) + AppSpacing.sm,
    );
    final heroTitleHeight = math.max(
      minTarget,
      textScaler.scale(AppTextStyle.title1.leading),
    );
    final heroSubHeight = math.max(
      20.0,
      textScaler.scale(AppTextStyle.footnote.leading),
    );
    final heroTitleSkeletonStyle = AppTextStyle.title1.of(
      context,
      emphasized: true,
    );
    final heroSubSkeletonStyle = AppTextStyle.footnote.of(context);

    final heroButtonLabel = switch ((
      _isReceiving,
      awaitingPair != null,
      _isReconnecting,
      _isRunning,
    )) {
      (true, _, _, true) => '停止接收',
      (true, _, _, false) => '开启接收',
      (false, true, _, _) => '取消配对',
      (false, false, true, _) => '取消重连',
      (false, false, false, true) => '停止发送',
      _ => '开始发送',
    };

    final surfaceLevel = context.raisedSurfaceLevel;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: surfaceLevel.colorOf(cs),
        shape: AppShape.xl,
      ),
      child: SurfaceScope(
        level: surfaceLevel,
        child: HeroStatusBackdrop(
          active: _isStreaming,
          child: Center(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: ultraWide ? AppSpacing.xl : AppSpacing.lg,
                vertical: AppSpacing.lg,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                spacing: AppSpacing.lg,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          height: statusRowHeight,
                          child: Row(
                            spacing: AppSpacing.sm,
                            children: [
                              StatusPill(label: statusLabel, tone: statusTone),
                              if (transportChip != null)
                                Flexible(child: transportChip),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        SizedBox(
                          height: heroTitleHeight,
                          width: double.infinity,
                          child: _isReceiving
                              ? Align(
                                  alignment: Alignment.centerLeft,
                                  child: _buildReceiverHeroAddress(
                                    context,
                                    primaryIp,
                                    minTarget: minTarget,
                                  ),
                                )
                              : SkeletonSwap(
                                  loading: _isSwitching && !_isUsbTransport,
                                  alignment: Alignment.centerLeft,
                                  skeleton: Align(
                                    alignment: Alignment.centerLeft,
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 196,
                                      ),
                                      child: SkeletonText(
                                        width: double.infinity,
                                        style: heroTitleSkeletonStyle,
                                      ),
                                    ),
                                  ),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: _buildSenderHeroTarget(
                                      context,
                                      peerHost,
                                    ),
                                  ),
                                ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        SizedBox(
                          height: heroSubHeight,
                          width: double.infinity,
                          child: SkeletonSwap(
                            loading: _isSwitching &&
                                awaitingPair == null &&
                                !_isReconnecting,
                            alignment: Alignment.centerLeft,
                            skeleton: Align(
                              alignment: Alignment.centerLeft,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 140),
                                child: SkeletonText(
                                  width: double.infinity,
                                  style: heroSubSkeletonStyle,
                                ),
                              ),
                            ),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: _buildHeroSubtitle(
                                context,
                                awaitingPair: awaitingPair,
                                peerHost: peerHost,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: AppSpacing.xs,
                    children: [
                      ScallopedHeroButton(
                        isRunning: _isRunning || awaitingPair != null,
                        busy: widget.cancellingPair ||
                            (widget.busy && awaitingPair == null),
                        size: ultraWide ? 80 : (wide ? 76 : 72),
                        semanticLabel: heroButtonLabel,
                        onPressed: _isReceiving
                            ? widget.onToggleReceiver
                            : widget.onToggleSender,
                      ),
                      if (awaitingPair != null)
                        ExcludeSemantics(
                          child: Text(
                            heroButtonLabel,
                            style: AppTextStyle.caption1
                                .of(context, emphasized: true)
                                .copyWith(color: cs.onSurfaceVariant),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSendQuickControlBar(
    BuildContext context, {
    required double minTarget,
    required bool showMute,
    required bool showAutoStop,
  }) {
    final cs = context.colorScheme;

    Widget buildMuteCluster() {
      final enabled = widget.muteLocalOnStream;
      final iconBg = enabled
          ? cs.primaryContainer
          : SurfaceLevel.block.colorOf(cs);
      final iconFg = enabled ? cs.onPrimaryContainer : cs.onSurfaceVariant;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: AppSpacing.md,
        children: [
          DecoratedBox(
            decoration: ShapeDecoration(color: iconBg, shape: AppShape.md),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: GlyphIcon(
                DriftlessGlyphs.volumeOff,
                size: 18,
                color: iconFg,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                Text(
                  '本机静音',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.subheadline
                      .of(context, emphasized: true)
                      .copyWith(color: cs.onSurface),
                ),
                Text(
                  enabled ? '发送期间本机不出声' : '本机与接收端同时出声',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          Switch(
            semanticLabel: '本机静音',
            value: enabled,
            onChanged: widget.onToggleMuteLocalOnStream,
          ),
        ],
      );
    }

    Widget buildAutoStopCluster({required double availableWidth}) {
      final devices = widget.stopOnAudioDevices;
      final count = devices.isNotEmpty
          ? devices.length
          : widget.stopOnAudioDeviceCount;
      final enabled = widget.stopOnAudioDeviceEnabled;
      final hasDevices = count > 0;
      final needsSelection = enabled && !hasDevices;

      final String summary;
      if (devices.isNotEmpty) {
        final first = devices.first.name.trim().isNotEmpty
            ? devices.first.name.trim()
            : devices.first.deviceId;
        summary = devices.length == 1 ? first : '$first 等 ${devices.length} 台';
      } else {
        summary = '$count 台设备';
      }

      final String subtitle;
      if (!hasDevices) {
        subtitle = '尚未选择目标耳机 · 点击右侧选择设备';
      } else if (enabled) {
        subtitle = widget.stopOnAudioDeviceMode == 'default_only'
            ? '已选 $summary · 切为默认输出时自动停止并拦截发送'
            : '已选 $summary · 接入时自动停止并拦截发送';
      } else if (widget.muteLocalOnStream &&
          widget.captureMode == 'process_loopback') {
        subtitle = '已暂停 · 已开启本机静音，关闭后可与本机同时出声';
      } else {
        subtitle = '已暂停 · 接入耳机不会断开，可同时出声';
      }

      final (Color iconBg, Color iconFg) = switch ((hasDevices, enabled)) {
        (true, true) => (cs.primaryContainer, cs.onPrimaryContainer),
        (false, true) => (cs.warningContainer, cs.onWarningContainer),
        _ => (SurfaceLevel.block.colorOf(cs), cs.onSurfaceVariant),
      };

      final iconBadge = DecoratedBox(
        decoration: ShapeDecoration(color: iconBg, shape: AppShape.md),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: GlyphIcon(
            DriftlessGlyphs.headphones,
            size: 18,
            color: iconFg,
          ),
        ),
      );

      final textBlock = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          Text(
            '耳机自动断',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.subheadline
                .of(context, emphasized: true)
                .copyWith(color: cs.onSurface),
          ),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.footnote
                .of(context)
                .copyWith(
                  color: needsSelection ? cs.warning : cs.onSurfaceVariant,
                ),
          ),
        ],
      );

      final actionLabel = hasDevices ? '选择设备' : '去选择';
      final actionFill = needsSelection
          ? cs.primaryContainer
          : SurfaceLevel.block.colorOf(cs);
      final actionFg = needsSelection ? cs.onPrimaryContainer : cs.onSurface;
      final chevronColor = needsSelection
          ? cs.onPrimaryContainer
          : cs.onSurfaceVariant;

      final Widget? selectButton = widget.onOpenAutoStopSettings == null
          ? null
          : ElasticPress(
              maxGrowth: 2,
              child: Semantics(
                button: true,
                label: actionLabel,
                hint: '前往设置选择目标耳机或播放设备',
                child: PressSurface(
                  fill: actionFill,
                  shape: AppShape.full,
                  inkColor: actionFg,
                  minimum: const BoxConstraints(minHeight: 34),
                  tapTarget: Size(minTarget, minTarget),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.xs + 2,
                  ),
                  onPressed: widget.onOpenAutoStopSettings,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: AppSpacing.xs,
                    children: [
                      Text(
                        actionLabel,
                        maxLines: 1,
                        softWrap: false,
                        style: AppTextStyle.footnote
                            .of(context, emphasized: true)
                            .copyWith(color: actionFg),
                      ),
                      GlyphIcon(
                        DriftlessGlyphs.chevronRight,
                        size: 13,
                        color: chevronColor,
                      ),
                    ],
                  ),
                ),
              ),
            );

      final Widget? toggleSwitch = widget.onToggleStopOnAudioDevice == null
          ? null
          : Switch(
              semanticLabel: '耳机自动断',
              value: enabled,
              onChanged: widget.onToggleStopOnAudioDevice,
            );

      final textScale = MediaQuery.textScalerOf(context).scale(1.0);
      final inlineThreshold = textScale > 1.15 ? 480.0 : 400.0;
      final inline =
          selectButton == null ||
          toggleSwitch == null ||
          availableWidth >= inlineThreshold;

      if (inline) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          spacing: AppSpacing.md,
          children: [
            iconBadge,
            Expanded(child: textBlock),
            ?selectButton,
            ?toggleSwitch,
          ],
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: AppSpacing.sm,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: AppSpacing.md,
            children: [
              iconBadge,
              Expanded(child: textBlock),
              toggleSwitch,
            ],
          ),
          Align(alignment: Alignment.centerRight, child: selectButton),
        ],
      );
    }

    return Card(
      inert: true,
      radius: AppCorner.xl,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(1.0);
          final splitSideBySide =
              showMute &&
              showAutoStop &&
              constraints.maxWidth >= (textScale > 1.15 ? 920.0 : 780.0);

          if (splitSideBySide) {
            final rightWidth =
                (constraints.maxWidth - AppSpacing.lg * 2 - AppSpacing.lg * 2 - 1) *
                (6 / 10);
            return Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.md,
              ),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(flex: 4, child: buildMuteCluster()),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                        vertical: AppSpacing.xs,
                      ),
                      child: SizedBox(
                        width: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: cs.outlineVariant.withValues(alpha: 0.45),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 6,
                      child: buildAutoStopCluster(availableWidth: rightWidth),
                    ),
                  ],
                ),
              ),
            );
          }

          if (showMute && showAutoStop) {
            final innerWidth = math.max(
              0.0,
              constraints.maxWidth - AppSpacing.lg * 2,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: buildMuteCluster(),
                ),
                const CardRowDivider(),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: buildAutoStopCluster(availableWidth: innerWidth),
                ),
              ],
            );
          }

          return Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.md,
            ),
            child: showAutoStop
                ? buildAutoStopCluster(
                    availableWidth: math.max(
                      0.0,
                      constraints.maxWidth - AppSpacing.lg * 2,
                    ),
                  )
                : buildMuteCluster(),
          );
        },
      ),
    );
  }

  Widget _buildHeroSubtitle(
    BuildContext context, {
    required FfiAwaitingPair? awaitingPair,
    required String? peerHost,
  }) {
    final cs = context.colorScheme;
    final snapshot = widget.snapshot;
    final lastTarget = widget.lastTarget;
    if (awaitingPair != null) {
      return Semantics(
        liveRegion: true,
        child: Text(
          '${awaitingPair.name} · 校验码 ${awaitingPair.sasCode}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DriftlessFormat.tabular(
            AppTextStyle.footnote
                .of(context, emphasized: true)
                .copyWith(color: cs.onSurfaceVariant),
          ),
        ),
      );
    }
    if (_isReconnecting) {
      final err = snapshot.lastError?.trim();
      return Text(
        (err != null && err.isNotEmpty) ? err : '正在重连…',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.footnote.of(context).copyWith(color: cs.warning),
      );
    }

    final String? text;
    if (_isReceiving) {
      if (_isStreaming) {
        final peer = snapshot.peerName?.trim();
        text = (peer != null && peer.isNotEmpty) ? peer : peerHost;
      } else {
        final localName = snapshot.localDeviceName.trim();
        text = localName.isNotEmpty ? localName : null;
      }
    } else if (_isUsbTransport ||
        (!_isRunning && (lastTarget is Usb || lastTarget is UsbLoopback))) {
      text = 'USB 连接';
    } else {
      final host = _isRunning && peerHost != null
          ? peerHost
          : (lastTarget is Lan ? lastTarget.host : null);
      if (host != null && host.isNotEmpty) {
        final port = _isRunning
            ? parsePeerPort(snapshot.peerAddr) ?? lastTarget?.port
            : lastTarget?.port;
        final formattedHost = host.contains(':') ? '[$host]' : host;
        final formattedAddr = (port != null && port != 19480)
            ? '$formattedHost:$port'
            : formattedHost;
        final headline = _resolveSenderHeroHeadline(peerHost);
        text = headline == formattedAddr ? null : formattedAddr;
      } else {
        text = null;
      }
    }

    if (text == null || text.isEmpty) {
      return const SizedBox.shrink();
    }
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: DriftlessFormat.tabular(
        AppTextStyle.footnote.of(context).copyWith(color: cs.onSurfaceVariant),
      ),
    );
  }

  Widget _buildEndpointRichText(
    BuildContext context, {
    required String host,
    String? port,
  }) {
    final cs = context.colorScheme;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text.rich(
        maxLines: 1,
        TextSpan(
          children: [
            TextSpan(
              text: host,
              style: DriftlessFormat.tabular(
                AppTextStyle.title1
                    .of(context, emphasized: true)
                    .copyWith(color: cs.onSurface, letterSpacing: -0.6),
              ),
            ),
            if (port != null && port.isNotEmpty)
              TextSpan(
                text: ':$port',
                style: DriftlessFormat.tabular(
                  AppTextStyle.title3
                      .of(context, emphasized: true)
                      .copyWith(color: cs.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildReceiverHeroAddress(
    BuildContext context,
    String? primaryIp, {
    required double minTarget,
  }) {
    final cs = context.colorScheme;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.receiverPortController,
      builder: (context, _, _) {
        if (primaryIp == null) {
          return Text(
            '未连接局域网',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.title2
                .of(context, emphasized: true)
                .copyWith(color: cs.onSurfaceVariant),
          );
        }
        final copyPayload = _receiverDisplayPort == '19480'
            ? primaryIp
            : '$primaryIp:$_receiverDisplayPort';
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Flexible(
              child: _buildEndpointRichText(
                context,
                host: primaryIp,
                port: _receiverDisplayPort,
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            IconButton(
              tooltip: '复制地址',
              onPressed: () => DriftlessFormat.copyText(context, copyPayload),
              iconSize: 17,
              padding: const EdgeInsets.all(AppSpacing.sm),
              style: ButtonStyle.from(
                foregroundColor: cs.onSurfaceVariant,
                minimumSize: Size.square(minTarget),
              ),
              icon: const GlyphIcon(Glyphs.copy, size: 17),
            ),
          ],
        );
      },
    );
  }

  String? _resolveSenderHeroHeadline(String? peerHost) {
    final target = widget.lastTarget;
    final usb =
        _isUsbTransport ||
        (!_isRunning && (target is Usb || target is UsbLoopback));
    if (usb) {
      final name = _isUsbTransport
          ? (_activeUsbName ?? target?.name ?? 'USB 设备')
          : target?.name;
      final trimmed = name?.trim();
      return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    }
    if (_isRunning) {
      final peer = widget.snapshot.peerName?.trim();
      if (peer != null && peer.isNotEmpty) return peer;
      final targetName = target?.name.trim();
      if (targetName != null && targetName.isNotEmpty) return targetName;
      return peerHost;
    }
    final targetName = target?.name.trim();
    if (targetName != null && targetName.isNotEmpty) return targetName;
    if (target is Lan && target.host.isNotEmpty) return target.host;
    return null;
  }

  Widget _buildSenderHeroTarget(BuildContext context, String? peerHost) {
    final cs = context.colorScheme;
    final headline = _resolveSenderHeroHeadline(peerHost);
    if (headline == null) {
      return Text(
        '未选择设备',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.title2
            .of(context, emphasized: true)
            .copyWith(color: cs.onSurfaceVariant),
      );
    }
    return Text(
      headline,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyle.title1
          .of(context, emphasized: true)
          .copyWith(color: cs.onSurface, letterSpacing: -0.6),
    );
  }

  Widget _buildLatencySparkline(BuildContext context) {
    final cs = context.colorScheme;
    final snapshot = widget.snapshot;
    final e2eActive = _isStreaming && snapshot.estimatedE2ELatencyMs > 0;
    final e2eValue = e2eActive
        ? snapshot.estimatedE2ELatencyMs.round().toString()
        : '—';
    final rttText = DriftlessFormat.ms(
      snapshot.rttMs,
      active: _isStreaming && snapshot.rttMs > 0,
    );
    final jitterText = DriftlessFormat.ms(
      snapshot.jitterP99Ms,
      active: _isStreaming,
    );
    final rttPart = rttText == '—' ? '—' : '$rttText ms';
    final jitterPart = jitterText == '—' ? '—' : '$jitterText ms';

    return SparklineCard(
      title: '端到端延迟',
      glyph: DriftlessGlyphs.latency,
      value: e2eValue,
      unit: e2eActive ? 'ms' : '',
      subtitle: 'RTT $rttPart · 抖动 $jitterPart',
      values: widget.latencyHistory,
      revision: widget.latencyRevision,
      capacity: widget.latencyHistory.length,
      minScale: 40.0,
      chartColor: cs.primary,
      active: _isStreaming,
      loading: _isSwitching,
      skeletonValueWidth: 68,
      skeletonSubtitleWidth: 132,
    );
  }

  Widget _buildLevelSparkline(BuildContext context) {
    final cs = context.colorScheme;
    final snapshot = widget.snapshot;
    final levelText = DriftlessFormat.dbfs(
      snapshot.rmsDbfs,
      active: _isStreaming,
    );
    final bufText = DriftlessFormat.ms(
      snapshot.bufferLevelMs,
      active: _isStreaming,
      decimals: snapshot.bufferLevelMs >= 10.0 ? 0 : 1,
    );
    final driftText = DriftlessFormat.signedPpm(
      snapshot.driftPpm,
      active: _isStreaming,
    );
    final bufPart = bufText == '—' ? '—' : '$bufText ms';
    final driftPart = driftText == '—' ? '—' : '$driftText ppm';

    return SparklineCard(
      title: '实时电平',
      glyph: DriftlessGlyphs.waveform,
      value: levelText,
      unit: levelText == '—' ? '' : 'dB',
      subtitle: '缓冲 $bufPart · 漂移 $driftPart',
      values: widget.levelHistory,
      revision: widget.levelRevision,
      capacity: widget.levelHistory.length,
      minScale: 60.0,
      chartColor: cs.tertiary,
      active: _isStreaming,
      loading: _isSwitching,
      skeletonValueWidth: 84,
      skeletonSubtitleWidth: 136,
    );
  }

  // --- Receive Role Cards ---

  Widget _buildBufferCard(BuildContext context) {
    final cs = context.colorScheme;
    final snapshot = widget.snapshot;
    final showAdaptiveState = widget.adaptiveJitterEnabled && _isRunning;
    final adaptiveSubtitle = showAdaptiveState
        ? (snapshot.screenOff
              ? '息屏 · $_effectiveAdaptiveMs ms'
              : '目标 $_effectiveAdaptiveMs ms')
        : null;

    return SectionCard(
      info: const Info(label: '缓冲', glyph: DriftlessGlyphs.sliders),
      actions: [
        if (showAdaptiveState && snapshot.screenOff)
          const DriftlessChip(label: '息屏保护', tone: ChipTone.accent),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: SegmentedControl<double>(
              segments: DriftlessFormat.bufferSegments,
              value: DriftlessFormat.nearestBufferPreset(widget.targetBufferMs),
              onChanged: widget.onBufferPresetChanged,
            ),
          ),
          const CardRowDivider(),
          ListRow(
            title: const Text('自适应抗抖动'),
            subtitle: adaptiveSubtitle == null
                ? null
                : Text(
                    adaptiveSubtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DriftlessFormat.tabular(
                      AppTextStyle.caption1
                          .of(context, emphasized: snapshot.screenOff)
                          .copyWith(
                            color: snapshot.screenOff
                                ? cs.primary
                                : cs.onSurfaceVariant,
                          ),
                    ),
                  ),
            trailing: Switch(
              semanticLabel: '自适应抗抖动',
              value: widget.adaptiveJitterEnabled,
              onChanged: widget.onAdaptiveJitterChanged,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
      ),
    );
  }

  // --- Send Role Cards ---

  Widget _buildNearbyReceiversCard(
    BuildContext context, {
    required double minTarget,
  }) {
    final cs = context.colorScheme;
    final snapshot = widget.snapshot;
    final activeHost = widget.isSenderRunning && !_isUsbTransport
        ? DriftlessFormat.parsePeerHost(snapshot.peerAddr)
        : null;
    final target = widget.lastTarget;
    final lanTarget = target is Lan ? target : null;
    final activePort = widget.isSenderRunning && !_isUsbTransport
        ? parsePeerPort(snapshot.peerAddr) ?? lanTarget?.port
        : null;
    final expectedPubkey = switch (target) {
      Lan(:final pubkeyB64) => pubkeyB64,
      Usb(:final pubkeyB64) => pubkeyB64,
      UsbLoopback(:final pubkeyB64) => pubkeyB64,
      null => null,
    };
    final mergedDevices = mergeDevices(
      usbDevices: widget.usbDevices,
      discoveredReceivers: widget.discoveredReceivers,
      usbDeviceNames: widget.usbDeviceNames,
      trustedPeers: widget.trustedPeers,
      usbReverseAvailable: _usbReverseAvailable,
      isSenderRunning: widget.isSenderRunning,
      isUsbTransport: _isUsbTransport,
      activeUsbSerial: widget.activeUsbSerial,
      activeLanHost: activeHost,
      activeLanPort: activePort,
      expectedPeerPubkeyB64: expectedPubkey,
      discoveryOrder: widget.discoveryOrder,
    );
    final hasDevices = mergedDevices.isNotEmpty;
    final representedKeys = {
      for (final entry in mergedDevices) ?entry.pubkeyB64,
    };
    final usbPeerName = _isUsbTransport && widget.isSenderRunning
        ? normalizedDeviceName(
            snapshot.peerName ??
                widget.usbDeviceNames[widget.activeUsbSerial] ??
                '',
          )
        : '';
    // A cabled device whose receiver is not advertising on the LAN has no pubkey
    // to match, so it would show up twice (USB row + "offline" trusted row).
    // Treat a trusted peer carrying the same name as an attached USB device as
    // already represented by that device's row.
    final usbRowNames = {
      for (final entry in mergedDevices)
        if (entry.hasUsb)
          normalizedDeviceName(entry.displayName(widget.usbDeviceNames)),
    };
    final offlinePeers = [
      for (final peer in widget.trustedPeers)
        if (!representedKeys.contains(peer.pubkeyB64) &&
            !usbRowNames.contains(normalizedDeviceName(peer.name)) &&
            (usbPeerName.isEmpty ||
                normalizedDeviceName(peer.name) != usbPeerName))
          peer,
    ];
    final hasOffline = offlinePeers.isNotEmpty;
    final showAndroidProjectionNote =
        widget.isAndroid && _isAndroidPlaybackCaptureMode && !_isStreaming;

    return SectionCard(
      info: const Info(label: '附近设备', glyph: DriftlessGlyphs.radar),
      actions: [
        if (hasDevices)
          DriftlessChip(
            label: '${mergedDevices.length} 台',
            tone: ChipTone.neutral,
          ),
        IconButton(
          tooltip: '刷新附近设备',
          onPressed: () {
            widget.onRefreshDiscovery();
            if (_shouldProbeUsb) {
              unawaited(_runUsbProbe());
            }
          },
          iconSize: 18,
          style: ButtonStyle.from(
            foregroundColor: cs.onSurfaceVariant,
            minimumSize: Size.square(minTarget),
          ),
          icon: const GlyphIcon(DriftlessGlyphs.refresh, size: 18),
        ),
      ],
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: AppSpacing.sm,
        children: [
          if (!hasDevices && !hasOffline)
            Text(
              '未发现附近设备，请在对方开启接收',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: cs.onSurfaceVariant),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final innerWidth = constraints.maxWidth;
                final maxColumns = innerWidth >= 1480
                    ? 3
                    : (innerWidth >= 880 ? 2 : 1);
                final onlineTiles = [
                  for (final entry in mergedDevices)
                    KeyedSubtree(
                      key: ValueKey(entry.stableKey),
                      child: _buildDeviceRow(entry, minTarget: minTarget),
                    ),
                ];
                final offlineTiles = [
                  for (final peer in offlinePeers)
                    KeyedSubtree(
                      key: ValueKey(('offline', peer.pubkeyB64)),
                      child: _OfflinePeerTile(
                        peer: peer,
                        isPreferred:
                            widget.preferredPeerPubkey == peer.pubkeyB64,
                      ),
                    ),
                ];

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.sm,
                  children: [
                    ..._buildDeviceTileRows(onlineTiles, maxColumns),
                    if (hasDevices && hasOffline)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: AppSpacing.xs),
                        child: Divider(height: 1, thickness: 0.6),
                      ),
                    ..._buildDeviceTileRows(offlineTiles, maxColumns),
                  ],
                );
              },
            ),
          if (showAndroidProjectionNote)
            Text(
              '首次发送本机声音时系统会请求屏幕录制授权，仅用于采集音频，不会录屏',
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: cs.onSurfaceVariant, height: 1.4),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildDeviceTileRows(List<Widget> tiles, int maxColumns) {
    final columns = math.min(maxColumns, tiles.length);
    if (columns <= 1) return tiles;
    final rows = <Widget>[];
    for (var i = 0; i < tiles.length; i += columns) {
      final slice = tiles.sublist(i, math.min(i + columns, tiles.length));
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.sm,
          children: [
            for (final tile in slice) Expanded(child: tile),
            for (var pad = slice.length; pad < columns; pad++)
              const Expanded(child: SizedBox.shrink()),
          ],
        ),
      );
    }
    return rows;
  }

  Widget _buildDeviceRow(MergedDevice entry, {required double minTarget}) {
    final usb = entry.usb;
    final lan = entry.lan;
    final entryKey = entry.pubkeyB64;
    final matchesTarget = switch (widget.lastTarget) {
      Usb(:final serial) => usb?.serial == serial,
      UsbLoopback(:final pubkeyB64) => entryKey == pubkeyB64,
      Lan(:final host, :final port, :final pubkeyB64) =>
        lan != null &&
            (pubkeyB64 != null
                ? lan.pubkeyB64 == pubkeyB64
                : lan.host == host && lan.port == port),
      null => false,
    };
    final awaitingPair = widget.snapshot.awaitingPairConfirmation != null;
    final lookalike =
        lan != null &&
        isLookalikeOfTrusted(
          entry.targetFor(DeviceTransportMode.lan, widget.usbDeviceNames),
          widget.trustedPeers,
          lastTrustedHosts: widget.lastTrustedHosts,
        );
    return _DeviceRow(
      entry: entry,
      usbDeviceNames: widget.usbDeviceNames,
      minTarget: minTarget,
      selected: !widget.isSenderRunning && matchesTarget,
      isReconnecting: _isReconnecting,
      isAwaitingPair: awaitingPair && matchesTarget,
      isSwitching:
          !awaitingPair &&
          ((widget.busyStarting && matchesTarget) ||
              (_isReconnecting && entry.isActive)),
      isPreferred:
          entryKey != null && widget.preferredPeerPubkey == entryKey,
      lookalike: lookalike,
      busy: widget.busy || widget.cancellingPair || awaitingPair,
      onConnectUsb: entry.isUsbReady
          ? () => widget.onSelectDevice(entry, DeviceTransportMode.usb)
          : null,
      onConnectLan: lan != null
          ? () => widget.onSelectDevice(entry, DeviceTransportMode.lan)
          : null,
    );
  }
}

/// Primary health metrics (always visible) + secondary diagnostics inside a
/// collapsed-by-default disclosure area.
class _TelemetryCard extends StatefulWidget {
  const _TelemetryCard({
    required this.isReceiving,
    required this.isAndroid,
    required this.minTarget,
    required this.snapshot,
    required this.isStreaming,
    required this.isSwitching,
    required this.isUsbTransport,
    required this.captureMode,
    required this.redundancyMode,
    required this.aaudioText,
    required this.columns,
  });

  final bool isReceiving;
  final bool isAndroid;
  final double minTarget;
  final FfiEngineSnapshot snapshot;
  final bool isStreaming;
  final bool isSwitching;
  final bool isUsbTransport;
  final String captureMode;
  final String redundancyMode;
  final String? aaudioText;
  final int columns;

  @override
  State<_TelemetryCard> createState() => _TelemetryCardState();
}

class _TelemetryCardState extends State<_TelemetryCard>
    with SingleTickerProviderStateMixin {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final snapshot = widget.snapshot;
    final rawOutLat = snapshot.outputLatencyMs > 0
        ? snapshot.outputLatencyMs
        : snapshot.latOutputMs;
    final outLat = DriftlessFormat.ms(
      rawOutLat,
      active: widget.isStreaming && rawOutLat > 0,
    );
    final pktCount = DriftlessFormat.count(
      widget.isReceiving ? snapshot.packetsReceived : snapshot.packetsSent,
    );
    final lostCount = DriftlessFormat.count(snapshot.packetsLost);
    final underrunCount = DriftlessFormat.count(snapshot.underruns);
    final hasLoss = snapshot.packetsLost > BigInt.zero;
    final hasUnderrun = snapshot.underruns > BigInt.zero;

    final primaryTiles = <Widget>[
      MetricTile(
        label: '输出延迟',
        value: outLat == '—' ? '—' : '$outLat ms',
        loading: widget.isSwitching,
        skeletonWidth: 56,
      ),
      MetricTile(
        label: widget.isReceiving ? '已收包' : '已发包',
        value: pktCount,
        loading: widget.isSwitching,
        skeletonWidth: 52,
      ),
      MetricTile(
        label: '丢包',
        value: lostCount,
        valueColor: hasLoss ? cs.warning : null,
        loading: widget.isSwitching,
        skeletonWidth: 32,
      ),
      MetricTile(
        label: '断音',
        value: underrunCount,
        valueColor: hasUnderrun ? cs.error : null,
        loading: widget.isSwitching,
        skeletonWidth: 32,
      ),
    ];

    final rows = <Widget>[];
    for (var i = 0; i < primaryTiles.length; i += widget.columns) {
      final slice = primaryTiles.sublist(
        i,
        math.min(i + widget.columns, primaryTiles.length),
      );
      rows.add(
        Row(
          spacing: AppSpacing.sm,
          children: [for (final tile in slice) Expanded(child: tile)],
        ),
      );
    }

    final detailRows = _buildDetailRows(context);
    final duration = context.motionDuration(const Duration(milliseconds: 220));

    return SectionCard(
      info: const Info(label: '链路遥测', glyph: DriftlessGlyphs.telemetry),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: Column(spacing: AppSpacing.sm, children: rows),
          ),
          const CardRowDivider(),
          Semantics(
            button: true,
            expanded: _expanded,
            label: '详情',
            child: PressSurface(
              fill: Colors.transparent,
              shape: _expanded
                  ? AppShape.none
                  : AppShape.vertical(bottom: AppCorner.xl),
              minimum: BoxConstraints(minHeight: widget.minTarget),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.sm,
              ),
              onPressed: () => setState(() => _expanded = !_expanded),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '详情',
                    style: AppTextStyle.footnote
                        .of(context, emphasized: true)
                        .copyWith(color: cs.onSurfaceVariant),
                  ),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0.0,
                    duration: duration,
                    curve: Easing.standard,
                    child: GlyphIcon(
                      Glyphs.chevronDown,
                      size: 16,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: duration,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _expanded
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      0,
                      AppSpacing.lg,
                      AppSpacing.md,
                    ),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        if (constraints.maxWidth >= 820 &&
                            detailRows.length >= 4) {
                          final split = (detailRows.length + 1) ~/ 2;
                          final left = detailRows.sublist(0, split);
                          final right = detailRows.sublist(split);
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: AppSpacing.xl,
                            children: [
                              Expanded(child: _buildDetailColumn(left)),
                              Expanded(child: _buildDetailColumn(right)),
                            ],
                          );
                        }
                        return _buildDetailColumn(detailRows);
                      },
                    ),
                  )
                : const SizedBox(width: double.infinity, height: 0),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailColumn(List<Widget> rows) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const Divider(height: 1, thickness: 0.6),
          rows[i],
        ],
      ],
    );
  }

  List<Widget> _buildDetailRows(BuildContext context) {
    final cs = context.colorScheme;
    final snapshot = widget.snapshot;
    final rate = DriftlessFormat.ratePair(
      snapshot.srcSampleRate,
      snapshot.dstSampleRate,
    );
    final sas = snapshot.sasCode;
    final securityValue = snapshot.encrypted
        ? (sas != null && sas.isNotEmpty ? '已加密 · $sas' : '已加密')
        : (widget.isStreaming ? '未加密' : '默认开启');

    if (widget.isReceiving) {
      return [
        KeyValueRow(
          label: '采样率',
          value: rate,
          loading: widget.isSwitching,
          skeletonWidth: 68,
        ),
        if (widget.aaudioText case final aaudio?)
          KeyValueRow(
            label: 'AAudio',
            value: aaudio,
            loading: widget.isSwitching,
            skeletonWidth: 84,
          ),
        KeyValueRow(
          label: '加密',
          value: securityValue,
          valueColor: snapshot.encrypted ? cs.success : null,
          loading: widget.isSwitching,
          skeletonWidth: 96,
        ),
        if (snapshot.localFingerprint.isNotEmpty)
          KeyValueRow(
            label: '本机指纹',
            value: snapshot.localFingerprint,
            mono: true,
          ),
      ];
    }

    final protectionLabel = DriftlessFormat.redundancyModeLabel(
      widget.isStreaming ? snapshot.redundancyMode : widget.redundancyMode,
    );
    final protectionValue = widget.isUsbTransport
        ? 'USB 零丢包'
        : '$protectionLabel'
              '${snapshot.redundancyRecovered > BigInt.zero ? ' · 恢复 ${DriftlessFormat.count(snapshot.redundancyRecovered)}' : ''}'
              '${snapshot.qosActive ? ' · QoS' : ''}';

    return [
      KeyValueRow(
        label: '采样率',
        value: rate,
        loading: widget.isSwitching,
        skeletonWidth: 68,
      ),
      KeyValueRow(
        label: '格式',
        value: DriftlessFormat.wireFormatShort(snapshot.wireFormat),
        loading: widget.isSwitching,
        skeletonWidth: 48,
      ),
      KeyValueRow(
        label: '采集音源',
        value: DriftlessFormat.captureModeLabel(
          widget.isStreaming ? snapshot.captureMode : widget.captureMode,
          isAndroid: widget.isAndroid,
        ),
        loading: widget.isSwitching,
        skeletonWidth: 64,
      ),
      KeyValueRow(
        label: '加密',
        value: securityValue,
        valueColor: snapshot.encrypted ? cs.success : null,
        loading: widget.isSwitching,
        skeletonWidth: 96,
      ),
      KeyValueRow(
        label: '保护',
        value: protectionValue,
        loading: widget.isSwitching,
        skeletonWidth: 84,
      ),
    ];
  }
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({
    required this.entry,
    required this.usbDeviceNames,
    required this.minTarget,
    required this.selected,
    required this.isReconnecting,
    required this.isAwaitingPair,
    required this.isSwitching,
    required this.isPreferred,
    required this.lookalike,
    required this.busy,
    required this.onConnectUsb,
    required this.onConnectLan,
  });

  final MergedDevice entry;
  final Map<String, String> usbDeviceNames;
  final double minTarget;
  final bool selected;
  final bool isReconnecting;
  final bool isAwaitingPair;
  final bool isSwitching;
  final bool isPreferred;
  final bool lookalike;
  final bool busy;
  final VoidCallback? onConnectUsb;
  final VoidCallback? onConnectLan;

  String _lanEndpoint(FfiDiscoveredReceiver lan) =>
      lan.port == 19480 ? lan.host : '${lan.host}:${lan.port}';

  String _buildSubtitle(String title) {
    final usb = entry.usb;
    final lan = entry.lan;
    if (usb != null && lan != null) {
      final addr = _lanEndpoint(lan);
      if (usb.state == 'device') {
        return lan.trusted ? addr : '$addr · 未配对';
      }
      if (usb.state == 'unauthorized') {
        return 'USB 未授权 · $addr';
      }
      return 'USB ${usb.state} · $addr';
    }
    if (usb != null) {
      return switch (usb.state) {
        'device' =>
          title == usb.model ? usb.serial : '${usb.model} · ${usb.serial}',
        'unauthorized' => '请在设备允许 USB 调试',
        _ => '${usb.state} · ${usb.serial}',
      };
    }
    if (lan != null) {
      final addr = _lanEndpoint(lan);
      return lan.trusted ? addr : '$addr · 未配对';
    }
    final peer = entry.usbLoopbackPeer;
    if (peer != null && peer.fingerprint.isNotEmpty) {
      return 'USB 连接 · ${peer.fingerprint}';
    }
    return 'USB 连接';
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final usb = entry.usb;
    final lan = entry.lan;
    final isActive = entry.isActive;
    final isUsbReady = entry.isUsbReady;
    final isUsbUnauthorized = usb != null && usb.state == 'unauthorized';
    final hasUsableMode = isUsbReady || lan != null;
    final highlighted = isActive || selected;

    final fill = isActive
        ? (isReconnecting
              ? cs.warningContainer.withValues(alpha: 0.45)
              : cs.successContainer.withValues(alpha: 0.45))
        : (selected
              ? cs.primaryContainer.withValues(alpha: 0.50)
              : SurfaceLevel.block.colorOf(cs));

    final dotColor = isActive
        ? (isReconnecting ? cs.warning : cs.success)
        : (lan != null && lan.trusted
              ? cs.success
              : (isUsbReady
                    ? cs.primary
                    : (isUsbUnauthorized ? cs.warning : cs.outline)));

    final titleColor = !isActive && (busy || !hasUsableMode)
        ? cs.onSurfaceVariant
        : cs.onSurface;

    final preferred = entry.preferredMode;
    final VoidCallback? rowTap = (busy || preferred == null || isActive)
        ? null
        : (preferred == DeviceTransportMode.usb ? onConnectUsb : onConnectLan);

    final title = entry.displayName(usbDeviceNames);
    final subtitle = _buildSubtitle(title);

    Widget? statusBadge;
    if (isAwaitingPair) {
      statusBadge = const StatusPill(label: '等待确认', tone: StatusTone.waiting);
    } else if (isActive && isReconnecting) {
      statusBadge = const StatusPill(label: '重连中', tone: StatusTone.waiting);
    } else if (isActive) {
      statusBadge = const DriftlessChip(label: '当前', tone: ChipTone.success);
    } else if (!hasUsableMode && usb != null) {
      statusBadge = DriftlessChip(
        label: isUsbUnauthorized ? '未授权' : '离线',
        tone: isUsbUnauthorized ? ChipTone.warning : ChipTone.neutral,
      );
    }

    final usbActive = entry.activeMode == DeviceTransportMode.usb;
    final lanActive = entry.activeMode == DeviceTransportMode.lan;
    final usbSemantics = usbActive
        ? '当前正在使用有线 USB 模式'
        : isUsbReady
        ? '切换至有线 USB 模式'
        : (isUsbUnauthorized ? '有线 USB 未授权' : '有线 USB 不可用');
    final lanSemantics = lanActive
        ? '当前正在使用无线模式'
        : lan != null
        ? (lan.trusted ? '切换至无线模式' : '配对并连接无线模式')
        : '无线模式不可用';

    final modeSwitch = entry.hasBoth
        ? TransportModeSwitch(
            usbAvailable: isUsbReady,
            lanAvailable: lan != null,
            active: entry.activeMode,
            enabled: !busy,
            isReconnecting: isReconnecting,
            onTintedSurface: highlighted,
            minHeight: minTarget,
            usbSemanticLabel: usbSemantics,
            lanSemanticLabel: lanSemantics,
            onUsb: onConnectUsb,
            onLan: onConnectLan,
          )
        : DriftlessChip(
            label: entry.hasUsb ? '有线' : '无线',
            tone: ChipTone.neutral,
          );

    final infoColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: AppSpacing.xs,
      children: [
        Row(
          spacing: AppSpacing.sm,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
              child: const SizedBox.square(dimension: 7),
            ),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.subheadline
                    .of(context, emphasized: highlighted || hasUsableMode)
                    .copyWith(color: titleColor),
              ),
            ),
            if (lookalike && !isActive)
              const DriftlessChip(label: '同名新设备', tone: ChipTone.warning),
            if (isPreferred)
              const DriftlessChip(
                label: '优先',
                glyph: DriftlessGlyphs.star,
                glyphFilled: true,
                tone: ChipTone.accent,
              ),
          ],
        ),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DriftlessFormat.tabular(
            AppTextStyle.caption1
                .of(context)
                .copyWith(color: cs.onSurfaceVariant),
          ),
        ),
      ],
    );

    final statusSlotHeight = math.max(
      24.0,
      MediaQuery.textScalerOf(context).scale(AppTextStyle.caption1.leading) +
          AppSpacing.sm,
    );
    final statusBadgeSlot = SkeletonSwap(
      loading: isSwitching,
      alignment: Alignment.centerRight,
      skeleton: SkeletonPill(width: 68, height: statusSlotHeight),
      child: statusBadge == null
          ? const SizedBox.shrink()
          : FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: statusBadge,
            ),
    );

    return PressSurface(
      fill: fill,
      shape: AppShape.md,
      selected: highlighted,
      onPressed: rowTap,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.md,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 380;
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: AppSpacing.sm,
              children: [
                infoColumn,
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: AppSpacing.sm,
                  children: [
                    Flexible(
                      child: SizedBox(
                        height: statusSlotHeight,
                        child: Align(
                          alignment: Alignment.centerRight,
                          widthFactor: 1.0,
                          child: statusBadgeSlot,
                        ),
                      ),
                    ),
                    modeSwitch,
                  ],
                ),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: AppSpacing.md,
            children: [
              Expanded(child: infoColumn),
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: AppSpacing.sm,
                children: [
                  SizedBox(
                    width: 80,
                    height: statusSlotHeight,
                    child: statusBadgeSlot,
                  ),
                  modeSwitch,
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A trusted device that is not currently announcing itself on the LAN.
class _OfflinePeerTile extends StatelessWidget {
  const _OfflinePeerTile({required this.peer, required this.isPreferred});

  final FfiTrustedPeer peer;
  final bool isPreferred;

  static String _lastSeen(BigInt epochSecs) {
    if (epochSecs == BigInt.zero) return '';
    final seconds =
        DateTime.now().millisecondsSinceEpoch ~/ 1000 - epochSecs.toInt();
    if (seconds < 90) return '刚刚';
    if (seconds < 3600) return '${seconds ~/ 60} 分钟前';
    if (seconds < 86400) return '${seconds ~/ 3600} 小时前';
    return '${seconds ~/ 86400} 天前';
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final name = peer.name.isNotEmpty ? peer.name : '已信任设备';
    final seen = _lastSeen(peer.lastSeenEpochSecs);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: SurfaceLevel.block.colorOf(cs),
        shape: AppShape.md,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.md,
        ),
        child: Row(
          spacing: AppSpacing.md,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                spacing: AppSpacing.xs,
                children: [
                  Row(
                    spacing: AppSpacing.sm,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: cs.outline,
                          shape: BoxShape.circle,
                        ),
                        child: const SizedBox.square(dimension: 7),
                      ),
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.subheadline
                              .of(context)
                              .copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                      if (isPreferred)
                        GlyphIcon(
                          DriftlessGlyphs.star,
                          size: 12,
                          fill: 1,
                          color: cs.primary,
                        ),
                    ],
                  ),
                  Text(
                    seen.isEmpty
                        ? peer.fingerprint
                        : '${peer.fingerprint} · $seen',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DriftlessFormat.tabular(
                      AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
            const DriftlessChip(label: '离线', tone: ChipTone.neutral),
          ],
        ),
      ),
    );
  }
}
