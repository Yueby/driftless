import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rust/api.dart';
import '../settings_store.dart';
import 'device_merge.dart';
import 'firewall_card.dart';
import 'format.dart';
import 'glyphs.dart';
import 'transport_mode_switch.dart';
import 'widgets.dart';

/// Audio source selectable when Android acts as the sender.
enum ReverseAudioSource {
  testTone,
  androidPlayback;

  String get captureMode => switch (this) {
    ReverseAudioSource.testTone => 'test_tone',
    ReverseAudioSource.androidPlayback => 'android_playback',
  };

  String get label => switch (this) {
    ReverseAudioSource.testTone => '测试音',
    ReverseAudioSource.androidPlayback => '平板声音',
  };

  static ReverseAudioSource? fromCaptureMode(String? mode) => switch (mode) {
    'test_tone' || 'TestTone' => ReverseAudioSource.testTone,
    'android_playback' ||
    'AndroidPlayback' => ReverseAudioSource.androidPlayback,
    _ => null,
  };
}

const _reverseSourceSegments = <(ReverseAudioSource, String)>[
  (ReverseAudioSource.testTone, '测试音'),
  (ReverseAudioSource.androidPlayback, '平板声音'),
];

const _playbackCaptureHint =
    '会请求屏幕录制授权，只用于采集本机播放的声音，不会录屏。部分应用或受版权保护的内容无法被采集。';

typedef StartReverseAudioSender =
    Future<void> Function({
      required String targetHost,
      required int port,
      required String captureMode,
      required String sampleFormat,
      String? expectedPeerPubkeyB64,
      required String redundancyMode,
    });

typedef StartReverseLoopbackSender =
    Future<void> Function({
      required String captureMode,
      required String sampleFormat,
      required String expectedPeerPubkeyB64,
    });

typedef UsbReverseProbe = Future<bool> Function();

typedef ReverseBannerCallback =
    void Function(String message, {required BannerLevel level});

/// Target PC and transport selected on the Android send panel.
sealed class ReverseSendTarget {
  const ReverseSendTarget();

  String get displayName;
  String get pubkeyB64;
  DeviceTransportMode get transportMode;
}

/// Discovered LAN receiver PC target (connects over TCP control + UDP media).
final class ReverseLanTarget extends ReverseSendTarget {
  const ReverseLanTarget(this.receiver);

  final FfiDiscoveredReceiver receiver;

  @override
  String get displayName =>
      receiver.name.isNotEmpty ? receiver.name : receiver.host;

  @override
  String get pubkeyB64 => receiver.pubkeyB64;

  @override
  DeviceTransportMode get transportMode => DeviceTransportMode.lan;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReverseLanTarget && other.receiver == receiver;

  @override
  int get hashCode => receiver.hashCode;
}

/// Trusted PC target connected over the `adb reverse` USB loopback route
/// (`127.0.0.1:19482`). Requires the trusted PC's public key.
final class ReverseUsbLoopbackTarget extends ReverseSendTarget {
  const ReverseUsbLoopbackTarget({
    required this.pubkeyB64,
    required this.name,
  });

  @override
  final String pubkeyB64;
  final String name;

  @override
  String get displayName => name.isNotEmpty ? name : '目标电脑';

  @override
  DeviceTransportMode get transportMode => DeviceTransportMode.usb;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReverseUsbLoopbackTarget &&
          other.pubkeyB64 == pubkeyB64 &&
          other.name == name;

  @override
  int get hashCode => Object.hash(pubkeyB64, name);
}

/// Coordinates Android sender start/stop ordering, MediaProjection
/// playback-capture cleanup, and error-to-banner mapping.
class ReverseSenderController {
  ReverseSenderController({
    required this.startPlaybackCapture,
    required this.stopPlaybackCapture,
    required this.startAudioSender,
    this.startLoopbackAudioSender,
    required this.stopEngine,
    required this.onBanner,
  });

  final Future<int> Function() startPlaybackCapture;
  final Future<void> Function() stopPlaybackCapture;
  final StartReverseAudioSender startAudioSender;
  final StartReverseLoopbackSender? startLoopbackAudioSender;
  final Future<void> Function() stopEngine;
  final ReverseBannerCallback onBanner;

  bool _playbackCaptureActive = false;
  bool get playbackCaptureActive => _playbackCaptureActive;

  static const Set<String> _warningCaptureErrorCodes = {
    'PROJECTION_DENIED',
    'CAPTURE_CANCELLED',
  };

  static ({String message, BannerLevel level}) classifyCaptureError(
    Object error,
  ) {
    if (error is PlatformException) {
      final raw = error.message?.trim();
      final message = (raw != null && raw.isNotEmpty)
          ? raw
          : '无法开始捕获平板声音，请重试';
      final level = _warningCaptureErrorCodes.contains(error.code)
          ? BannerLevel.warning
          : BannerLevel.error;
      return (message: message, level: level);
    }
    return (message: '无法开始捕获平板声音：$error', level: BannerLevel.error);
  }

  Future<void> _releasePlaybackCapture() async {
    if (!_playbackCaptureActive) return;
    _playbackCaptureActive = false;
    try {
      await stopPlaybackCapture();
    } catch (_) {}
  }

  /// Starts sending [source] to [target] (or legacy [receiver] over LAN).
  ///
  /// For [ReverseAudioSource.androidPlayback], acquires playback capture before
  /// starting the Rust sender, and releases capture if starting the sender fails
  /// or is cancelled.
  Future<bool> start({
    ReverseSendTarget? target,
    FfiDiscoveredReceiver? receiver,
    required ReverseAudioSource source,
    required bool switching,
    bool Function()? isCancelled,
  }) async {
    final resolvedTarget =
        target ?? (receiver != null ? ReverseLanTarget(receiver) : null);
    assert(
      resolvedTarget != null,
      'Either target or receiver must be provided',
    );
    if (resolvedTarget == null) return false;

    final name = resolvedTarget.displayName;
    if (switching) {
      try {
        await stopEngine();
      } catch (error) {
        await _releasePlaybackCapture();
        if (isCancelled?.call() ?? false) return false;
        onBanner('停止当前发送失败：$error', level: BannerLevel.error);
        return false;
      }
      await _releasePlaybackCapture();
      if (isCancelled?.call() ?? false) return false;
    }

    var startedCapture = false;
    if (source == ReverseAudioSource.androidPlayback) {
      try {
        await startPlaybackCapture();
        startedCapture = true;
        _playbackCaptureActive = true;
      } catch (error) {
        if (isCancelled?.call() ?? false) return false;
        final classified = classifyCaptureError(error);
        onBanner(classified.message, level: classified.level);
        return false;
      }
      if (isCancelled?.call() ?? false) {
        await _releasePlaybackCapture();
        return false;
      }
    }

    try {
      switch (resolvedTarget) {
        case ReverseLanTarget(:final receiver):
          await startAudioSender(
            targetHost: receiver.host,
            port: receiver.port,
            captureMode: source.captureMode,
            sampleFormat: 'f32',
            expectedPeerPubkeyB64: receiver.pubkeyB64.isEmpty
                ? null
                : receiver.pubkeyB64,
            redundancyMode: 'off',
          );
        case ReverseUsbLoopbackTarget(:final pubkeyB64):
          final loopbackStarter = startLoopbackAudioSender;
          final key = pubkeyB64.trim();
          if (loopbackStarter == null || key.isEmpty) {
            throw StateError('USB 直连仅支持已信任电脑，请先通过局域网完成配对');
          }
          await loopbackStarter(
            captureMode: source.captureMode,
            sampleFormat: 'f32',
            expectedPeerPubkeyB64: key,
          );
      }
      if (isCancelled?.call() ?? false) {
        if (startedCapture) {
          await _releasePlaybackCapture();
        }
        return false;
      }
      final viaUsb = resolvedTarget is ReverseUsbLoopbackTarget;
      onBanner(
        viaUsb ? '已通过 USB 向「$name」发送${source.label}' : '已向「$name」发送${source.label}',
        level: BannerLevel.success,
      );
      return true;
    } catch (error) {
      if (startedCapture) {
        await _releasePlaybackCapture();
      }
      if (isCancelled?.call() ?? false) return false;
      final prefix = resolvedTarget is ReverseUsbLoopbackTarget
          ? 'USB 连接「$name」失败'
          : '连接「$name」失败';
      onBanner('$prefix：$error', level: BannerLevel.warning);
      return false;
    }
  }

  /// Stops an active reverse sender (or pairing attempt). Always stops the
  /// Rust engine first, then releases Android playback capture if active.
  Future<void> stop({
    required bool cancellingPair,
    String? snapshotCaptureMode,
  }) async {
    final shouldStopCapture =
        _playbackCaptureActive ||
        ReverseAudioSource.fromCaptureMode(snapshotCaptureMode) ==
            ReverseAudioSource.androidPlayback;
    try {
      await stopEngine();
    } catch (error) {
      onBanner(
        cancellingPair ? '取消配对失败：$error' : '停止发送失败：$error',
        level: BannerLevel.error,
      );
    } finally {
      if (shouldStopCapture) {
        _playbackCaptureActive = false;
        try {
          await stopPlaybackCapture();
        } catch (_) {}
      }
    }
  }

  /// Releases playback capture and surfaces [lastError] when the Android sender
  /// terminates unexpectedly (for example, MediaProjection revoked by OS).
  Future<void> handleUnexpectedStop({
    String? lastError,
    String? previousCaptureMode,
  }) async {
    final shouldStopCapture =
        _playbackCaptureActive ||
        ReverseAudioSource.fromCaptureMode(previousCaptureMode) ==
            ReverseAudioSource.androidPlayback;
    if (shouldStopCapture) {
      _playbackCaptureActive = false;
      try {
        await stopPlaybackCapture();
      } catch (_) {}
    }
    final err = lastError?.trim();
    if (err != null && err.isNotEmpty) {
      onBanner(err, level: BannerLevel.warning);
    }
  }
}

/// First-class dashboard panel for each device's non-native audio role:
/// - Windows (`isAndroid: false`): PC Receiver (hero status & start/stop,
///   listen port + local IP controls, live receiver telemetry).
/// - Android (`isAndroid: true`): Tablet/Phone Sender (hero status & active
///   stop/cancel, audio source picker, nearby PCs list, live sender metrics).
class ReverseTransferCard extends StatefulWidget {
  const ReverseTransferCard({
    super.key,
    required this.isAndroid,
    required this.snapshot,
    required this.localIps,
    this.receiverPortController,
    this.discoveredReceivers = const [],
    this.trustedPeers = const [],
    this.usbDevices = const [],
    this.usbDeviceNames = const {},
    this.probeUsbReverse,
    this.busy = false,
    this.busyStarting = false,
    this.cancellingPair = false,
    this.activeTargetPubkey,
    this.selectedSource,
    this.onSourceChanged,
    this.onReceiverPortChanged,
    this.onToggleReceiver,
    this.onStartSender,
    this.onStartTarget,
    this.onStopSender,
    this.onRefreshDiscovery,
    this.onEnsureDiscovery,
    this.firewallVerdict,
    this.onOpenDiagnostics,
    this.firewallHintDelay = const Duration(seconds: 20),
  });

  final bool isAndroid;
  final FfiEngineSnapshot snapshot;
  final List<String> localIps;
  final TextEditingController? receiverPortController;
  final List<FfiDiscoveredReceiver> discoveredReceivers;
  final List<FfiTrustedPeer> trustedPeers;
  final List<FfiUsbDevice> usbDevices;
  final Map<String, String> usbDeviceNames;

  /// Injectable probe seam for Android reverse USB (`127.0.0.1:19482`).
  ///
  /// Polled at ~0.5 Hz ONLY while the Android send panel is visible and idle.
  final UsbReverseProbe? probeUsbReverse;

  final bool busy;
  final bool busyStarting;
  final bool cancellingPair;
  final String? activeTargetPubkey;
  final ReverseAudioSource? selectedSource;
  final ValueChanged<ReverseAudioSource>? onSourceChanged;
  final ValueChanged<String>? onReceiverPortChanged;
  final VoidCallback? onToggleReceiver;
  final void Function(
    FfiDiscoveredReceiver receiver,
    ReverseAudioSource source,
  )?
  onStartSender;
  final void Function(ReverseSendTarget target, ReverseAudioSource source)?
  onStartTarget;
  final VoidCallback? onStopSender;
  final VoidCallback? onRefreshDiscovery;
  final VoidCallback? onEnsureDiscovery;

  /// Cached Windows inbound firewall verdict checked once when receiving starts.
  final String? firewallVerdict;

  /// Navigates from the Windows receive waiting hint to the Diagnostics sub-page.
  final VoidCallback? onOpenDiagnostics;

  /// Waiting duration before surfacing the Windows firewall hint when no peer connects.
  final Duration firewallHintDelay;

  @override
  State<ReverseTransferCard> createState() => _ReverseTransferCardState();
}

class _ReverseTransferCardState extends State<ReverseTransferCard>
    with WidgetsBindingObserver {
  static const Duration _usbProbeInterval = Duration(seconds: 2);

  TextEditingController? _fallbackPortController;
  ReverseAudioSource _localSource = ReverseAudioSource.androidPlayback;
  Timer? _usbProbeTimer;
  Timer? _firewallWaitTimer;
  bool _firewallWaitElapsed = false;
  bool _usbReverseAvailable = false;
  bool _usbProbeInFlight = false;
  bool _appVisible = true;
  bool _tickerEnabled = true;
  final Map<String, DeviceTransportMode> _selectedModes = {};

  static bool _isLifecycleVisible(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  TextEditingController get _portController =>
      widget.receiverPortController ??
      (_fallbackPortController ??= TextEditingController(text: '19480'));

  ReverseAudioSource get _effectiveSource =>
      widget.selectedSource ?? _localSource;

  void _handleSourceChanged(ReverseAudioSource next) {
    if (widget.selectedSource == null) {
      setState(() => _localSource = next);
    }
    widget.onSourceChanged?.call(next);
  }

  bool get _isReceiverRunning =>
      widget.snapshot.state == 'ReceivingWaiting' ||
      widget.snapshot.state == 'ReceivingStreaming';

  bool get _isSenderRunning =>
      widget.snapshot.state == 'Sending' ||
      widget.snapshot.state == 'Reconnecting';

  bool get _isProbeActive => widget.snapshot.state == 'UdpProbeReceiving';

  bool get _isUsbTransport => widget.snapshot.transportMode == 'usb_tcp';

  bool get _isWindowsWaiting =>
      !widget.isAndroid && widget.snapshot.state == 'ReceivingWaiting';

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

  bool get _shouldProbeUsb =>
      widget.isAndroid &&
      widget.probeUsbReverse != null &&
      _appVisible &&
      _tickerEnabled &&
      !_isSenderRunning &&
      !_isReceiverRunning &&
      !_isProbeActive &&
      widget.snapshot.awaitingPairConfirmation == null &&
      !widget.busy &&
      !widget.busyStarting &&
      !widget.cancellingPair;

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
    if (widget.isAndroid && widget.onEnsureDiscovery != null) {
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
  void didUpdateWidget(ReverseTransferCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isAndroid &&
        widget.isAndroid &&
        widget.onEnsureDiscovery != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onEnsureDiscovery?.call();
      });
    }
    if (!widget.isAndroid && _usbReverseAvailable) {
      _usbReverseAvailable = false;
    }
    _syncUsbProbe(
      restart:
          oldWidget.probeUsbReverse != widget.probeUsbReverse ||
          oldWidget.isAndroid != widget.isAndroid,
    );
    _syncFirewallWaitTimer(
      restart:
          oldWidget.firewallHintDelay != widget.firewallHintDelay ||
          oldWidget.isAndroid != widget.isAndroid,
    );
  }

  @override
  void dispose() {
    _usbProbeTimer?.cancel();
    _firewallWaitTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _fallbackPortController?.dispose();
    super.dispose();
  }

  String get _receiverDisplayPort =>
      DriftlessFormat.receiverDisplayPort(_portController.text);

  bool _isReservedPort(String raw) =>
      int.tryParse(raw.trim()) == SettingsStore.reservedUsbReversePort;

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

  Future<void> _copyText(BuildContext context, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted) return;
    BannerHost.maybeOf(context)?.show('已复制 $value', level: BannerLevel.success);
  }

  String _formatMs(double value) =>
      value.isFinite && value > 0 ? '${value.toStringAsFixed(1)} ms' : '—';

  double get _effectiveOutputLatencyMs => widget.snapshot.outputLatencyMs > 0
      ? widget.snapshot.outputLatencyMs
      : widget.snapshot.latOutputMs;

  double get _effectiveJitterLatencyMs => widget.snapshot.latJitterBufferMs > 0
      ? widget.snapshot.latJitterBufferMs
      : widget.snapshot.bufferLevelMs;

  (String, StatusTone) _windowsPill() => switch (widget.snapshot.state) {
    'ReceivingStreaming' => ('播放中', StatusTone.active),
    'ReceivingWaiting' => ('等待连接', StatusTone.waiting),
    _ => ('已停止', StatusTone.idle),
  };

  (String, StatusTone) _androidPill() {
    if (widget.snapshot.awaitingPairConfirmation != null) {
      return ('等待确认', StatusTone.waiting);
    }
    return switch (widget.snapshot.state) {
      'Sending' => ('发送中', StatusTone.active),
      'Reconnecting' => ('重连中', StatusTone.waiting),
      _ => ('未发送', StatusTone.idle),
    };
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = ViewScope.isMobileOf(context);
    final minTarget = (widget.isAndroid || isMobile) ? 44.0 : 36.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final contentWidth = constraints.maxWidth;
        final wide = contentWidth >= 900;
        final ultraWide = contentWidth >= 1560;
        final sectionGap = ultraWide
            ? AppSpacing.xl
            : (wide ? AppSpacing.lg : AppSpacing.md);

        if (widget.isAndroid) {
          return _buildAndroidPanel(
            context,
            isMobile: isMobile,
            wide: wide,
            ultraWide: ultraWide,
            sectionGap: sectionGap,
            minTarget: minTarget,
          );
        }
        return _buildWindowsPanel(
          context,
          isMobile: isMobile,
          wide: wide,
          ultraWide: ultraWide,
          sectionGap: sectionGap,
          minTarget: minTarget,
        );
      },
    );
  }

  // --- Windows Receive Dashboard Panel ---

  Widget _buildWindowsPanel(
    BuildContext context, {
    required bool isMobile,
    required bool wide,
    required bool ultraWide,
    required double sectionGap,
    required double minTarget,
  }) {
    final cs = context.colorScheme;
    final snapshot = widget.snapshot;
    final receiving = _isReceiverRunning;
    final streaming = snapshot.state == 'ReceivingStreaming';
    final blockedBySender =
        _isSenderRunning || snapshot.awaitingPairConfirmation != null;
    final blockedByProbe = _isProbeActive;
    final disabledHint = blockedBySender
        ? '请先停止推流'
        : (blockedByProbe ? '请先停止 UDP 探针' : null);
    final canToggle =
        widget.onToggleReceiver != null &&
        !widget.busy &&
        (receiving || disabledHint == null);
    final portEditable = !receiving && !widget.busy && disabledHint == null;
    final orderedIps = DriftlessFormat.orderLocalIps(widget.localIps);
    final primaryIp = orderedIps.isNotEmpty ? orderedIps.first : null;
    final (pillLabel, pillTone) = _windowsPill();

    final statusText = switch (snapshot.state) {
      'ReceivingStreaming' => '正在播放',
      'ReceivingWaiting' => '等待设备连接',
      _ => '已停止',
    };
    final statusColor = switch (snapshot.state) {
      'ReceivingStreaming' => cs.success,
      'ReceivingWaiting' => cs.warning,
      _ => null,
    };

    final peerLabel =
        (snapshot.peerName != null && snapshot.peerName!.isNotEmpty)
        ? snapshot.peerName!
        : DriftlessFormat.parsePeerHost(snapshot.peerAddr);

    final heroCard = _buildWindowsHeroCard(
      context,
      wide: wide,
      ultraWide: ultraWide,
      minTarget: minTarget,
      pillLabel: pillLabel,
      pillTone: pillTone,
      primaryIp: primaryIp,
      receiving: receiving,
      streaming: streaming,
      canToggle: canToggle,
      peerLabel: peerLabel,
    );

    final settingsCard = SectionCard(
      info: const Info(label: '接收设置', glyph: DriftlessGlyphs.sliders),
      actions: [
        if (widget.onRefreshDiscovery case final refresh?)
          IconButton(
            tooltip: '刷新本机 IP',
            onPressed: refresh,
            iconSize: 18,
            style: ButtonStyle.from(
              foregroundColor: cs.onSurfaceVariant,
              minimumSize: Size.square(minTarget),
            ),
            icon: const GlyphIcon(DriftlessGlyphs.refresh, size: 18),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _portController,
            builder: (context, value, _) {
              final reserved = !receiving && _isReservedPort(value.text);
              return ListRow(
                title: const Text('监听端口'),
                subtitle: receiving
                    ? const Text('接收中不可修改')
                    : (reserved
                          ? Text(
                              SettingsStore.reservedUsbReversePortMessage,
                              style: TextStyle(color: cs.warning),
                            )
                          : null),
                trailing: SizedBox(
                  width: 96,
                  child: TextField(
                    controller: _portController,
                    enabled: portEditable,
                    onChanged: widget.onReceiverPortChanged,
                    textAlign: TextAlign.right,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(5),
                    ],
                    style: DriftlessFormat.tabular(
                      AppTextStyle.body
                          .of(context, emphasized: true)
                          .copyWith(
                            color: portEditable
                                ? cs.onSurface
                                : cs.onSurfaceVariant.opacity60,
                          ),
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: SurfaceLevel.inset.colorOf(cs),
                      border: const AppInputBorder(
                        borderSide: BorderSide.none,
                        borderRadius: AppRadius.sm,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.sm + 2,
                      ),
                      hintText: '19480',
                      hintStyle: AppTextStyle.subheadline
                          .of(context)
                          .copyWith(
                            fontWeight: FontWeight.w400,
                            color: cs.onSurfaceVariant.opacity60,
                          ),
                    ),
                  ),
                ),
              );
            },
          ),
          const CardRowDivider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: KeyValueRow(
              label: '本机 IP',
              value: orderedIps.isEmpty ? '—' : '',
              mono: true,
              trailing: orderedIps.isEmpty
                  ? null
                  : Wrap(
                      alignment: WrapAlignment.end,
                      spacing: AppSpacing.xs + 2,
                      runSpacing: AppSpacing.xs + 2,
                      children: [
                        for (final ip in orderedIps)
                          DriftlessChip(
                            label: ip,
                            tone: ChipTone.neutral,
                            tapTarget: Size(minTarget, minTarget),
                            onPressed: () => _copyText(context, ip),
                          ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );

    final metricTiles = <Widget>[
      MetricTile(
        label: '预估端到端',
        value: streaming ? _formatMs(snapshot.estimatedE2ELatencyMs) : '—',
      ),
      MetricTile(
        label: '抖动缓冲',
        value: streaming ? _formatMs(_effectiveJitterLatencyMs) : '—',
      ),
      MetricTile(
        label: '输出延迟',
        value: streaming ? _formatMs(_effectiveOutputLatencyMs) : '—',
      ),
      MetricTile(
        label: '欠载',
        value: streaming ? DriftlessFormat.count(snapshot.underruns) : '—',
        valueColor: streaming && snapshot.underruns > BigInt.zero
            ? cs.warning
            : null,
      ),
    ];

    final rate = DriftlessFormat.ratePair(
      snapshot.srcSampleRate,
      snapshot.dstSampleRate,
    );
    final sas = snapshot.sasCode;
    final isUsb = _isUsbTransport;
    final detailRows = <Widget>[
      KeyValueRow(
        label: '当前状态',
        value: statusText,
        valueColor: statusColor,
      ),
      if (streaming) ...[
        KeyValueRow(
          label: '连接方式',
          value: isUsb ? 'USB' : '局域网',
          valueColor: isUsb ? cs.primary : null,
        ),
        if (peerLabel != null && peerLabel.isNotEmpty)
          KeyValueRow(label: '来源设备', value: peerLabel),
        if (rate != '—') KeyValueRow(label: '采样率', value: rate),
        KeyValueRow(
          label: '加密',
          value: snapshot.encrypted
              ? (sas != null && sas.isNotEmpty ? '已加密 · $sas' : '已加密')
              : '未加密',
          valueColor: snapshot.encrypted ? cs.success : null,
        ),
      ],
    ];

    final usbStatusRow = _buildWindowsUsbStatusRow(
      context,
      receiving: receiving,
    );

    final showFirewallHint =
        _isWindowsWaiting &&
        _firewallWaitElapsed &&
        isFirewallVerdictBlocking(widget.firewallVerdict);

    final firewallHintBox = showFirewallHint
        ? Semantics(
            liveRegion: true,
            child: QuietNoticeBox(
              message:
                  '还没有设备连接。可能被 Windows 防火墙拦截，可以去「诊断」一键放行，或改用 USB 连接。',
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
          )
        : null;

    final telemetryCard = SectionCard(
      info: const Info(label: '接收状态', glyph: DriftlessGlyphs.telemetry),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (firewallHintBox != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.md,
              ),
              child: firewallHintBox,
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: _MetricGrid(tiles: metricTiles, columns: ultraWide ? 4 : 2),
          ),
          const CardRowDivider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: _KeyValueList(rows: detailRows),
          ),
          if (usbStatusRow != null) ...[
            const CardRowDivider(),
            usbStatusRow,
          ],
        ],
      ),
    );

    final noticeBox = (disabledHint != null && !receiving)
        ? QuietNoticeBox(message: disabledHint, tone: NoticeTone.warning)
        : null;

    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: sectionGap,
        children: [
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: sectionGap,
              children: [
                heroCard,
                ?noticeBox,
                settingsCard,
              ],
            ),
          ),
          Expanded(flex: 6, child: telemetryCard),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: sectionGap,
      children: [
        heroCard,
        ?noticeBox,
        settingsCard,
        telemetryCard,
      ],
    );
  }

  Widget? _buildWindowsUsbStatusRow(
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

    if (readySerials.isNotEmpty) {
      final names = readySerials.map(_resolveUsbDeviceName).join('、');
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.lg,
          AppSpacing.md,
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
                      .of(context)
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
      );
    }

    if (hasError) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.lg,
          AppSpacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: AppSpacing.xs + 2,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: AppSpacing.xs + 2,
              children: [
                GlyphIcon(
                  DriftlessGlyphs.usb,
                  size: 14,
                  color: cs.warning,
                ),
                Text(
                  'USB 连接',
                  style: AppTextStyle.footnote
                      .of(context, emphasized: true)
                      .copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
            QuietNoticeBox(
              message: 'USB 通道暂不可用：$rawError',
              tone: NoticeTone.warning,
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.md,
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
                  '用数据线连接平板并开启 USB 调试，即可走 USB',
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: cs.onSurfaceVariant, height: 1.35),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWindowsHeroCard(
    BuildContext context, {
    required bool wide,
    required bool ultraWide,
    required double minTarget,
    required String pillLabel,
    required StatusTone pillTone,
    required String? primaryIp,
    required bool receiving,
    required bool streaming,
    required bool canToggle,
    required String? peerLabel,
  }) {
    final cs = context.colorScheme;
    final actionLabel = receiving ? '停止接收' : '开启接收';
    final localName = widget.snapshot.localDeviceName.trim();
    final subtitleText = streaming
        ? (peerLabel != null && peerLabel.isNotEmpty
              ? '正在播放来自「$peerLabel」的声音'
              : '正在播放远端声音')
        : (receiving
              ? (localName.isNotEmpty ? '$localName · 等待设备连接' : '等待附近设备连接')
              : (localName.isNotEmpty
                    ? '$localName · 开启后可接收附近设备的声音'
                    : '开启后可接收附近设备的声音'));

    final surfaceLevel = context.raisedSurfaceLevel;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: surfaceLevel.colorOf(cs),
        shape: AppShape.xl,
      ),
      child: SurfaceScope(
        level: surfaceLevel,
        child: HeroStatusBackdrop(
          active: streaming,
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
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          StatusPill(label: pillLabel, tone: pillTone),
                          if (streaming)
                            _isUsbTransport
                                ? const DriftlessChip(
                                    label: 'USB',
                                    glyph: DriftlessGlyphs.usb,
                                    tone: ChipTone.accent,
                                  )
                                : const DriftlessChip(
                                    label: '局域网',
                                    glyph: DriftlessGlyphs.network,
                                    tone: ChipTone.neutral,
                                  ),
                          if (streaming &&
                              peerLabel != null &&
                              peerLabel.isNotEmpty)
                            DriftlessChip(
                              label: peerLabel,
                              tone: ChipTone.neutral,
                            ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.md),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _portController,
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
                          final port = _receiverDisplayPort;
                          final copyPayload = port == '19480'
                              ? primaryIp
                              : '$primaryIp:$port';
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text.rich(
                                    maxLines: 1,
                                    TextSpan(
                                      children: [
                                        TextSpan(
                                          text: primaryIp,
                                          style: DriftlessFormat.tabular(
                                            AppTextStyle.title1
                                                .of(context, emphasized: true)
                                                .copyWith(
                                                  color: cs.onSurface,
                                                  letterSpacing: -0.6,
                                                ),
                                          ),
                                        ),
                                        TextSpan(
                                          text: ':$port',
                                          style: DriftlessFormat.tabular(
                                            AppTextStyle.title3
                                                .of(context, emphasized: true)
                                                .copyWith(
                                                  color: cs.onSurfaceVariant,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.xs),
                              IconButton(
                                tooltip: '复制地址',
                                onPressed: () =>
                                    _copyText(context, copyPayload),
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
                      ),
                      const SizedBox(height: AppSpacing.xs + 2),
                      Text(
                        subtitleText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _portController,
                  builder: (context, value, _) {
                    final effectiveCanToggle =
                        canToggle && (receiving || !_isReservedPort(value.text));
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: AppSpacing.xs,
                      children: [
                        ScallopedHeroButton(
                          isRunning: receiving,
                          busy: widget.busy,
                          enabled: effectiveCanToggle,
                          size: ultraWide ? 80 : (wide ? 76 : 70),
                          semanticLabel: actionLabel,
                          onPressed: widget.onToggleReceiver ?? () {},
                        ),
                        ExcludeSemantics(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: effectiveCanToggle
                                ? widget.onToggleReceiver
                                : null,
                            child: Text(
                              actionLabel,
                              maxLines: 1,
                              style: AppTextStyle.caption1
                                  .of(context, emphasized: true)
                                  .copyWith(
                                    color: effectiveCanToggle
                                        ? cs.onSurfaceVariant
                                        : cs.onSurfaceVariant.opacity60,
                                  ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // --- Android Send Dashboard Panel ---

  bool _isCandidateActiveTarget(_ReversePcCandidate candidate) {
    final activeNow =
        _isSenderRunning ||
        widget.snapshot.awaitingPairConfirmation != null ||
        widget.busyStarting;
    if (!activeNow) return false;
    final activePubkey = widget.activeTargetPubkey;
    if (activePubkey != null && activePubkey.isNotEmpty) {
      return candidate.pubkeyB64.isNotEmpty &&
          candidate.pubkeyB64 == activePubkey;
    }
    if (_isSenderRunning && candidate.receiver != null) {
      final peerHost = DriftlessFormat.parsePeerHost(widget.snapshot.peerAddr);
      return peerHost != null && peerHost == candidate.receiver!.host;
    }
    return false;
  }

  List<_ReversePcCandidate> _buildAndroidPcCandidates({
    required bool anyActiveOrStarting,
  }) {
    final trustedByPubkey = <String, FfiTrustedPeer>{
      for (final peer in widget.trustedPeers)
        if (peer.pubkeyB64.isNotEmpty) peer.pubkeyB64: peer,
    };
    final seenPubkeys = <String>{};
    final candidates = <_ReversePcCandidate>[];

    for (final rx in widget.discoveredReceivers) {
      final key = rx.pubkeyB64;
      if (key.isNotEmpty) seenPubkeys.add(key);
      final trustedPeer = key.isNotEmpty ? trustedByPubkey[key] : null;
      final isTrusted = rx.trusted || trustedPeer != null;
      final usbAvailable = _usbReverseAvailable && isTrusted && key.isNotEmpty;
      final id = key.isNotEmpty ? key : '${rx.host}:${rx.port}';
      final displayName = rx.name.isNotEmpty
          ? rx.name
          : (trustedPeer != null && trustedPeer.name.isNotEmpty
                ? trustedPeer.name
                : rx.host);
      candidates.add(
        _ReversePcCandidate(
          id: id,
          displayName: displayName,
          pubkeyB64: key,
          isTrusted: isTrusted,
          usbAvailable: usbAvailable,
          lanAvailable: true,
          receiver: rx,
          trustedPeer: trustedPeer,
        ),
      );
    }

    for (final peer in widget.trustedPeers) {
      final key = peer.pubkeyB64;
      if (key.isEmpty || seenPubkeys.contains(key)) continue;
      final isActiveOffline =
          anyActiveOrStarting && widget.activeTargetPubkey == key;
      if (!_usbReverseAvailable && !isActiveOffline) continue;
      final displayName = peer.name.isNotEmpty
          ? peer.name
          : (peer.fingerprint.isNotEmpty ? peer.fingerprint : '已信任电脑');
      candidates.add(
        _ReversePcCandidate(
          id: key,
          displayName: displayName,
          pubkeyB64: key,
          isTrusted: true,
          usbAvailable: _usbReverseAvailable || (isActiveOffline && _isUsbTransport),
          lanAvailable: false,
          trustedPeer: peer,
        ),
      );
    }

    return candidates;
  }

  DeviceTransportMode _effectiveModeFor(_ReversePcCandidate candidate) {
    final stored = _selectedModes[candidate.id];
    if (stored == DeviceTransportMode.usb && candidate.usbAvailable) {
      return DeviceTransportMode.usb;
    }
    if (stored == DeviceTransportMode.lan && candidate.lanAvailable) {
      return DeviceTransportMode.lan;
    }
    if (candidate.usbAvailable) return DeviceTransportMode.usb;
    return DeviceTransportMode.lan;
  }

  void _startCandidate(
    _ReversePcCandidate candidate,
    DeviceTransportMode mode,
    ReverseAudioSource source,
  ) {
    if (mode == DeviceTransportMode.usb) {
      if (candidate.pubkeyB64.isEmpty) return;
      widget.onStartTarget?.call(
        ReverseUsbLoopbackTarget(
          pubkeyB64: candidate.pubkeyB64,
          name: candidate.displayName,
        ),
        source,
      );
      return;
    }
    final receiver = candidate.receiver;
    if (receiver == null) return;
    if (widget.onStartTarget != null) {
      widget.onStartTarget!(ReverseLanTarget(receiver), source);
    } else {
      widget.onStartSender?.call(receiver, source);
    }
  }

  Widget _buildAndroidPanel(
    BuildContext context, {
    required bool isMobile,
    required bool wide,
    required bool ultraWide,
    required double sectionGap,
    required double minTarget,
  }) {
    final cs = context.colorScheme;
    final snapshot = widget.snapshot;
    final awaiting = snapshot.awaitingPairConfirmation;
    final sending = _isSenderRunning;
    final anyActiveSend = sending || awaiting != null;
    final blockedByReceiver = _isReceiverRunning;
    final blockedByProbe = _isProbeActive;
    final disabledHint = blockedByReceiver
        ? '请先停止接收'
        : (blockedByProbe ? '请先停止 UDP 探针' : null);

    final candidates = _buildAndroidPcCandidates(
      anyActiveOrStarting: anyActiveSend || widget.busyStarting,
    );
    final matchedActiveRow = candidates.any(_isCandidateActiveTarget);

    final effectiveSource = _effectiveSource;
    final activeSource =
        ReverseAudioSource.fromCaptureMode(snapshot.captureMode) ??
        effectiveSource;
    final displaySource = sending ? activeSource : effectiveSource;
    final sourceLocked = anyActiveSend || widget.busy;
    final switchLocked =
        anyActiveSend ||
        widget.busy ||
        widget.busyStarting ||
        disabledHint != null;
    final (pillLabel, pillTone) = _androidPill();
    final isUsb = _isUsbTransport;
    final activeTransportMode = isUsb
        ? DeviceTransportMode.usb
        : DeviceTransportMode.lan;

    final statusText = awaiting != null
        ? '等待电脑确认'
        : switch (snapshot.state) {
            'Sending' =>
              activeSource == ReverseAudioSource.androidPlayback
                  ? '正在发送平板声音'
                  : '正在发送测试音',
            'Reconnecting' => '正在重连',
            _ => '未发送',
          };
    final statusColor = awaiting != null
        ? cs.warning
        : switch (snapshot.state) {
            'Sending' => cs.success,
            'Reconnecting' => cs.warning,
            _ => null,
          };

    final peerLabel =
        (snapshot.peerName != null && snapshot.peerName!.isNotEmpty)
        ? snapshot.peerName!
        : DriftlessFormat.parsePeerHost(snapshot.peerAddr);

    final startButtonLabel = displaySource == ReverseAudioSource.androidPlayback
        ? '发送声音'
        : '发送测试音';

    final heroCard = _buildAndroidHeroCard(
      context,
      wide: wide,
      ultraWide: ultraWide,
      pillLabel: pillLabel,
      pillTone: pillTone,
      displaySource: displaySource,
      awaiting: awaiting,
      sending: sending,
      anyActiveSend: anyActiveSend,
      isUsbTransport: isUsb,
      candidateCount: candidates.length,
      hasDiscoveredLan: widget.discoveredReceivers.isNotEmpty,
      statusText: statusText,
      peerLabel: peerLabel,
    );

    final sourceCard = SectionCard(
      info: const Info(label: '声源设置', glyph: DriftlessGlyphs.waveform),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SettingControlRow(
            padding: EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              displaySource == ReverseAudioSource.androidPlayback
                  ? AppSpacing.sm
                  : AppSpacing.lg,
            ),
            label: Text('声源', style: context.listTitleStyle),
            controlWidth: 280,
            control: DriftlessSegmentedControl<ReverseAudioSource>(
              segments: _reverseSourceSegments,
              value: displaySource,
              enabled: !sourceLocked,
              onChanged: _handleSourceChanged,
            ),
          ),
          if (displaySource == ReverseAudioSource.androidPlayback)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: Text(
                _playbackCaptureHint,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: cs.onSurfaceVariant, height: 1.45),
              ),
            ),
        ],
      ),
    );

    final devicesCard = SectionCard(
      info: const Info(label: '附近可接收的电脑', glyph: DriftlessGlyphs.radar),
      actions: [
        if (candidates.isNotEmpty)
          DriftlessChip(
            label: '${candidates.length} 台',
            tone: ChipTone.neutral,
          ),
        if (widget.onRefreshDiscovery case final refresh?)
          IconButton(
            tooltip: '刷新附近电脑',
            onPressed: () {
              refresh();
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (candidates.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: SurfaceLevel.inset.colorOf(cs),
                  shape: AppShape.md,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Text(
                    '没有发现可接收的电脑，请在电脑端打开 Driftless 并切换至「接收」开启接收',
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: cs.onSurfaceVariant, height: 1.45),
                  ),
                ),
              ),
            )
          else ...[
            for (var i = 0; i < candidates.length; i++) ...[
              if (i > 0) const CardRowDivider(),
              Builder(
                builder: (context) {
                  final candidate = candidates[i];
                  final isActive = _isCandidateActiveTarget(candidate);
                  final isConnectingThis =
                      widget.busyStarting &&
                      !sending &&
                      awaiting == null &&
                      isActive;
                  final selectedMode = _effectiveModeFor(candidate);
                  final showTransportSwitch =
                      candidate.usbAvailable || (isActive && isUsb);
                  final hasStartHandler = selectedMode == DeviceTransportMode.usb
                      ? widget.onStartTarget != null
                      : (widget.onStartTarget != null ||
                            widget.onStartSender != null);
                  return _ReversePcRow(
                    candidate: candidate,
                    startLabel: startButtonLabel,
                    isActive: isActive,
                    isConnectingThis: isConnectingThis,
                    isReconnecting: isActive && snapshot.state == 'Reconnecting',
                    showTransportSwitch: showTransportSwitch,
                    selectedMode: selectedMode,
                    activeMode: isActive && sending ? activeTransportMode : null,
                    switchEnabled: !switchLocked,
                    canStart:
                        disabledHint == null &&
                        !widget.busy &&
                        !anyActiveSend &&
                        hasStartHandler,
                    canStop:
                        !widget.cancellingPair &&
                        anyActiveSend &&
                        widget.onStopSender != null,
                    minTarget: minTarget,
                    onModeChanged: (mode) =>
                        setState(() => _selectedModes[candidate.id] = mode),
                    onStart: () =>
                        _startCandidate(candidate, selectedMode, displaySource),
                    onStop: () => widget.onStopSender?.call(),
                  );
                },
              ),
            ],
          ],
          if (anyActiveSend && !matchedActiveRow && widget.onStopSender != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xs,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: Align(
                alignment: isMobile ? Alignment.center : Alignment.centerLeft,
                child: ElasticButton(
                  enabled: !widget.cancellingPair,
                  child: FilledButton(
                    onPressed: widget.cancellingPair
                        ? null
                        : widget.onStopSender,
                    style: ButtonStyle.from(
                      backgroundColor: cs.errorContainer,
                      foregroundColor: cs.onErrorContainer,
                      minimumSize: Size(
                        isMobile ? double.infinity : 112,
                        minTarget,
                      ),
                    ),
                    child: const Text('停止'),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    // Sender-only telemetry: never show receiver-side underrun/jitter/output/E2E metrics here.
    final senderMetricTiles = <Widget>[
      MetricTile(
        label: '采集采样率',
        value: sending && snapshot.srcSampleRate > 0
            ? DriftlessFormat.sampleRate(snapshot.srcSampleRate)
            : '—',
      ),
      MetricTile(
        label: '已发包',
        value: sending ? DriftlessFormat.count(snapshot.packetsSent) : '—',
      ),
      MetricTile(
        label: '网络往返',
        value: sending && snapshot.rttMs.isFinite && snapshot.rttMs > 0
            ? _formatMs(snapshot.rttMs)
            : '—',
      ),
    ];

    final statusRows = <Widget>[
      KeyValueRow(
        label: '当前状态',
        value: statusText,
        valueColor: statusColor,
      ),
      if (sending)
        KeyValueRow(
          label: '连接方式',
          value: isUsb ? 'USB' : '局域网',
          valueColor: isUsb ? cs.primary : null,
        ),
      if (sending && peerLabel != null && peerLabel.isNotEmpty)
        KeyValueRow(label: '目标电脑', value: peerLabel),
    ];

    final telemetryCard = SectionCard(
      info: const Info(label: '发送状态', glyph: DriftlessGlyphs.telemetry),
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
            child: LayoutBuilder(
              builder: (context, constraints) => _MetricGrid(
                tiles: senderMetricTiles,
                columns: constraints.maxWidth >= 420 ? 3 : 2,
              ),
            ),
          ),
          const CardRowDivider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: _KeyValueList(rows: statusRows),
          ),
        ],
      ),
    );

    final notices = <Widget>[
      if (disabledHint != null)
        QuietNoticeBox(message: disabledHint, tone: NoticeTone.warning),
      if (awaiting != null)
        QuietNoticeBox(
          message:
              '等待「${awaiting.name.isNotEmpty ? awaiting.name : '电脑'}」确认配对 · 校验码 ${awaiting.sasCode}',
          tone: NoticeTone.neutral,
        ),
    ];

    if (wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: sectionGap,
        children: [
          heroCard,
          ...notices,
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: sectionGap,
            children: [
              Expanded(
                flex: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: sectionGap,
                  children: [sourceCard, devicesCard],
                ),
              ),
              Expanded(flex: 5, child: telemetryCard),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: sectionGap,
      children: [
        heroCard,
        ...notices,
        sourceCard,
        devicesCard,
        telemetryCard,
      ],
    );
  }

  Widget _buildAndroidHeroCard(
    BuildContext context, {
    required bool wide,
    required bool ultraWide,
    required String pillLabel,
    required StatusTone pillTone,
    required ReverseAudioSource displaySource,
    required FfiAwaitingPair? awaiting,
    required bool sending,
    required bool anyActiveSend,
    required bool isUsbTransport,
    required int candidateCount,
    required bool hasDiscoveredLan,
    required String statusText,
    required String? peerLabel,
  }) {
    final cs = context.colorScheme;
    final String heroTitle;
    final Color heroTitleColor;
    if (awaiting != null) {
      heroTitle = awaiting.name.isNotEmpty ? awaiting.name : '目标电脑';
      heroTitleColor = cs.onSurface;
    } else if (sending) {
      heroTitle = (peerLabel != null && peerLabel.isNotEmpty)
          ? peerLabel
          : '目标电脑';
      heroTitleColor = cs.onSurface;
    } else if (candidateCount > 0) {
      heroTitle = hasDiscoveredLan
          ? '已发现 $candidateCount 台电脑'
          : 'USB 可用 · $candidateCount 台电脑';
      heroTitleColor = cs.onSurface;
    } else {
      heroTitle = '未发现可接收电脑';
      heroTitleColor = cs.onSurfaceVariant;
    }

    final String heroSubtitle = awaiting != null
        ? '校验码 ${awaiting.sasCode} · 请在电脑端确认'
        : (sending
              ? '$statusText · ${isUsbTransport ? 'USB' : '局域网'}'
              : '在下方选择声源与目标电脑开始发送');

    final stopLabel = awaiting != null ? '取消配对' : '停止发送';
    final canStop = !widget.cancellingPair && widget.onStopSender != null;

    final surfaceLevel = context.raisedSurfaceLevel;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: surfaceLevel.colorOf(cs),
        shape: AppShape.xl,
      ),
      child: SurfaceScope(
        level: surfaceLevel,
        child: HeroStatusBackdrop(
          active: widget.snapshot.state == 'Sending',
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
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          StatusPill(label: pillLabel, tone: pillTone),
                          if (sending)
                            isUsbTransport
                                ? const DriftlessChip(
                                    label: 'USB',
                                    glyph: DriftlessGlyphs.usb,
                                    tone: ChipTone.accent,
                                  )
                                : const DriftlessChip(
                                    label: '局域网',
                                    glyph: DriftlessGlyphs.network,
                                    tone: ChipTone.neutral,
                                  ),
                          DriftlessChip(
                            label: displaySource.label,
                            tone: sending ? ChipTone.accent : ChipTone.neutral,
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        heroTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.title2
                            .of(context, emphasized: true)
                            .copyWith(color: heroTitleColor),
                      ),
                      const SizedBox(height: AppSpacing.xs + 2),
                      Semantics(
                        liveRegion: awaiting != null,
                        child: Text(
                          heroSubtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: DriftlessFormat.tabular(
                            AppTextStyle.footnote
                                .of(context, emphasized: awaiting != null)
                                .copyWith(color: cs.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (anyActiveSend)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: AppSpacing.xs,
                    children: [
                      ScallopedHeroButton(
                        isRunning: true,
                        busy: widget.cancellingPair,
                        enabled: canStop,
                        size: ultraWide ? 80 : (wide ? 76 : 68),
                        semanticLabel: stopLabel,
                        onPressed: widget.onStopSender ?? () {},
                      ),
                      ExcludeSemantics(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: canStop ? widget.onStopSender : null,
                          child: Text(
                            stopLabel,
                            maxLines: 1,
                            style: AppTextStyle.caption1
                                .of(context, emphasized: true)
                                .copyWith(color: cs.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReversePcCandidate {
  const _ReversePcCandidate({
    required this.id,
    required this.displayName,
    required this.pubkeyB64,
    required this.isTrusted,
    required this.usbAvailable,
    required this.lanAvailable,
    this.receiver,
    this.trustedPeer,
  });

  final String id;
  final String displayName;
  final String pubkeyB64;
  final bool isTrusted;
  final bool usbAvailable;
  final bool lanAvailable;
  final FfiDiscoveredReceiver? receiver;
  final FfiTrustedPeer? trustedPeer;
}

class _MetricGrid extends StatelessWidget {
  const _MetricGrid({required this.tiles, required this.columns});

  final List<Widget> tiles;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < tiles.length; i += columns) {
      final slice = tiles.sublist(i, math.min(i + columns, tiles.length));
      rows.add(
        Row(
          spacing: AppSpacing.sm,
          children: [
            for (final tile in slice) Expanded(child: tile),
            for (var pad = slice.length; pad < columns; pad++)
              const Expanded(child: SizedBox.shrink()),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: AppSpacing.sm,
      children: rows,
    );
  }
}

class _KeyValueList extends StatelessWidget {
  const _KeyValueList({required this.rows});

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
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
}

class _ReversePcRow extends StatelessWidget {
  const _ReversePcRow({
    required this.candidate,
    required this.startLabel,
    required this.isActive,
    required this.isConnectingThis,
    required this.isReconnecting,
    required this.showTransportSwitch,
    required this.selectedMode,
    required this.activeMode,
    required this.switchEnabled,
    required this.canStart,
    required this.canStop,
    required this.minTarget,
    required this.onModeChanged,
    required this.onStart,
    required this.onStop,
  });

  final _ReversePcCandidate candidate;
  final String startLabel;
  final bool isActive;
  final bool isConnectingThis;
  final bool isReconnecting;
  final bool showTransportSwitch;
  final DeviceTransportMode selectedMode;
  final DeviceTransportMode? activeMode;
  final bool switchEnabled;
  final bool canStart;
  final bool canStop;
  final double minTarget;
  final ValueChanged<DeviceTransportMode> onModeChanged;
  final VoidCallback onStart;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final receiver = candidate.receiver;
    final subtitle = receiver != null
        ? '${receiver.host}:${receiver.port}'
        : (candidate.trustedPeer != null &&
                  candidate.trustedPeer!.fingerprint.isNotEmpty
              ? 'USB 直连 · ${candidate.trustedPeer!.fingerprint}'
              : 'USB 直连');
    final showStopStyle = isActive && !isConnectingThis;
    final enabled = isConnectingThis
        ? false
        : (showStopStyle ? canStop : canStart);

    final infoColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 2,
      children: [
        Row(
          spacing: AppSpacing.sm,
          children: [
            Flexible(
              child: Text(
                candidate.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.subheadline
                    .of(context, emphasized: true)
                    .copyWith(color: cs.onSurface),
              ),
            ),
            if (candidate.isTrusted)
              const DriftlessChip(label: '已信任', tone: ChipTone.neutral),
          ],
        ),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DriftlessFormat.mono(
            AppTextStyle.caption1
                .of(context)
                .copyWith(color: cs.onSurfaceVariant),
          ),
        ),
      ],
    );

    final actionButton = ElasticButton(
      enabled: enabled,
      child: FilledButton(
        onPressed: enabled ? (showStopStyle ? onStop : onStart) : null,
        style: showStopStyle
            ? ButtonStyle.from(
                backgroundColor: cs.errorContainer,
                foregroundColor: cs.onErrorContainer,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                minimumSize: Size(minTarget >= 44 ? 76 : 72, minTarget),
              )
            : ButtonStyle.from(
                backgroundColor: cs.secondaryContainer,
                foregroundColor: cs.onSecondaryContainer,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                minimumSize: Size(minTarget >= 44 ? 96 : 92, minTarget),
              ),
        child: isConnectingThis
            ? ActivityIndicator(size: 16, color: cs.onSecondaryContainer)
            : Text(showStopStyle ? '停止' : startLabel),
      ),
    );

    final transportSwitch = showTransportSwitch
        ? TransportModeSwitch(
            usbAvailable: candidate.usbAvailable || activeMode == DeviceTransportMode.usb,
            lanAvailable: candidate.lanAvailable,
            active: activeMode,
            selected: activeMode == null ? selectedMode : null,
            enabled: switchEnabled,
            isReconnecting: isReconnecting,
            minHeight: minTarget,
            onChanged: onModeChanged,
          )
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (transportSwitch == null) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              spacing: AppSpacing.md,
              children: [
                Expanded(child: infoColumn),
                actionButton,
              ],
            );
          }

          final textScale = MediaQuery.textScalerOf(context).scale(1.0);
          final inlineThreshold = textScale > 1.15 ? 520.0 : 440.0;
          if (constraints.maxWidth >= inlineThreshold) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              spacing: AppSpacing.md,
              children: [
                Expanded(child: infoColumn),
                transportSwitch,
                actionButton,
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.sm,
            children: [
              infoColumn,
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [transportSwitch, actionButton],
              ),
            ],
          );
        },
      ),
    );
  }
}
