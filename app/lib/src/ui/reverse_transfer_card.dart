import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rust/api.dart';
import 'format.dart';
import 'glyphs.dart';
import 'widgets.dart';

/// Audio source selectable in the Android reverse-transfer card.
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

typedef ReverseBannerCallback =
    void Function(String message, {required BannerLevel level});

/// Coordinates Android reverse-transfer start/stop ordering, MediaProjection
/// playback-capture cleanup, and error-to-banner mapping.
class ReverseSenderController {
  ReverseSenderController({
    required this.startPlaybackCapture,
    required this.stopPlaybackCapture,
    required this.startAudioSender,
    required this.stopEngine,
    required this.onBanner,
  });

  final Future<int> Function() startPlaybackCapture;
  final Future<void> Function() stopPlaybackCapture;
  final StartReverseAudioSender startAudioSender;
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

  /// Starts sending [source] to [receiver].
  ///
  /// For [ReverseAudioSource.androidPlayback], acquires playback capture before
  /// starting the Rust sender, and releases capture if starting the sender fails
  /// or is cancelled.
  Future<bool> start({
    required FfiDiscoveredReceiver receiver,
    required ReverseAudioSource source,
    required bool switching,
    bool Function()? isCancelled,
  }) async {
    final name = receiver.name.isNotEmpty ? receiver.name : receiver.host;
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
      if (isCancelled?.call() ?? false) {
        if (startedCapture) {
          await _releasePlaybackCapture();
        }
        return false;
      }
      onBanner('已向「$name」发送${source.label}', level: BannerLevel.success);
      return true;
    } catch (error) {
      if (startedCapture) {
        await _releasePlaybackCapture();
      }
      if (isCancelled?.call() ?? false) return false;
      onBanner('连接「$name」失败：$error', level: BannerLevel.warning);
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

/// Experimental Diagnostics card for manual reverse-direction audio streaming
/// (Android tablet playback audio or test tone → Windows PC default audio output).
class ReverseTransferCard extends StatefulWidget {
  const ReverseTransferCard({
    super.key,
    required this.isAndroid,
    required this.snapshot,
    required this.localIps,
    this.receiverPortController,
    this.discoveredReceivers = const [],
    this.busy = false,
    this.busyStarting = false,
    this.cancellingPair = false,
    this.activeTargetPubkey,
    this.selectedSource,
    this.onSourceChanged,
    this.onReceiverPortChanged,
    this.onToggleReceiver,
    this.onStartSender,
    this.onStopSender,
    this.onRefreshDiscovery,
    this.onEnsureDiscovery,
  });

  final bool isAndroid;
  final FfiEngineSnapshot snapshot;
  final List<String> localIps;
  final TextEditingController? receiverPortController;
  final List<FfiDiscoveredReceiver> discoveredReceivers;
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
  final VoidCallback? onStopSender;
  final VoidCallback? onRefreshDiscovery;
  final VoidCallback? onEnsureDiscovery;

  @override
  State<ReverseTransferCard> createState() => _ReverseTransferCardState();
}

class _ReverseTransferCardState extends State<ReverseTransferCard> {
  TextEditingController? _fallbackPortController;
  ReverseAudioSource _localSource = ReverseAudioSource.androidPlayback;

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

  @override
  void initState() {
    super.initState();
    if (widget.isAndroid && widget.onEnsureDiscovery != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onEnsureDiscovery?.call();
      });
    }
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
  }

  @override
  void dispose() {
    _fallbackPortController?.dispose();
    super.dispose();
  }

  bool get _isReceiverRunning =>
      widget.snapshot.state == 'ReceivingWaiting' ||
      widget.snapshot.state == 'ReceivingStreaming';

  bool get _isSenderRunning =>
      widget.snapshot.state == 'Sending' ||
      widget.snapshot.state == 'Reconnecting';

  bool get _isProbeActive => widget.snapshot.state == 'UdpProbeReceiving';

  Future<void> _copyIp(BuildContext context, String ip) async {
    await Clipboard.setData(ClipboardData(text: ip));
    if (!context.mounted) return;
    BannerHost.maybeOf(context)?.show('已复制 $ip', level: BannerLevel.success);
  }

  String _formatMs(double value) =>
      value.isFinite && value > 0 ? '${value.toStringAsFixed(1)} ms' : '—';

  double get _effectiveOutputLatencyMs => widget.snapshot.outputLatencyMs > 0
      ? widget.snapshot.outputLatencyMs
      : widget.snapshot.latOutputMs;

  double get _effectiveJitterLatencyMs => widget.snapshot.latJitterBufferMs > 0
      ? widget.snapshot.latJitterBufferMs
      : widget.snapshot.bufferLevelMs;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final isMobile = ViewScope.isMobileOf(context);
    final minTarget = isMobile ? 44.0 : 36.0;

    final (pillLabel, pillTone) = widget.isAndroid
        ? _androidPill()
        : _windowsPill();

    return SectionCard(
      info: const Info(label: '实验功能：反向传输', glyph: DriftlessGlyphs.link),
      actions: [StatusPill(label: pillLabel, tone: pillTone)],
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
            child: Text(
              '让平板把正在播放的声音或测试音发送到电脑，验证反向传输效果。',
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: cs.onSurfaceVariant, height: 1.45),
            ),
          ),
          const CardRowDivider(),
          if (widget.isAndroid)
            _buildAndroidBody(context, isMobile: isMobile, minTarget: minTarget)
          else
            _buildWindowsBody(
              context,
              isMobile: isMobile,
              minTarget: minTarget,
            ),
        ],
      ),
    );
  }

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

  Widget _buildWindowsBody(
    BuildContext context, {
    required bool isMobile,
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

    final statusText = switch (snapshot.state) {
      'ReceivingStreaming' => '正在播放',
      'ReceivingWaiting' => '等待平板连接',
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

    final actionButton = ElasticButton(
      enabled: canToggle,
      child: FilledButton(
        onPressed: canToggle ? widget.onToggleReceiver : null,
        style: receiving
            ? ButtonStyle.from(
                backgroundColor: cs.errorContainer,
                foregroundColor: cs.onErrorContainer,
                minimumSize: Size(
                  isMobile ? double.infinity : 136,
                  isMobile ? 44 : 40,
                ),
              )
            : ButtonStyle.from(
                backgroundColor: cs.secondaryContainer,
                foregroundColor: cs.onSecondaryContainer,
                minimumSize: Size(
                  isMobile ? double.infinity : 136,
                  isMobile ? 44 : 40,
                ),
              ),
        child: widget.busy
            ? ActivityIndicator(
                size: 16,
                color: receiving
                    ? cs.onErrorContainer
                    : cs.onSecondaryContainer,
              )
            : Text(receiving ? '停止接收' : '让此电脑接收'),
      ),
    );

    final statusRows = <Widget>[
      KeyValueRow(
        label: '当前状态',
        value: statusText,
        valueColor: statusColor,
      ),
      KeyValueRow(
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
                      onPressed: () => _copyIp(context, ip),
                    ),
                ],
              ),
      ),
      if (streaming) ...[
        if (peerLabel != null && peerLabel.isNotEmpty)
          KeyValueRow(label: '来源设备', value: peerLabel),
        KeyValueRow(
          label: '欠载',
          value: DriftlessFormat.count(snapshot.underruns),
          valueColor: snapshot.underruns > BigInt.zero ? cs.warning : null,
        ),
        KeyValueRow(
          label: '输出延迟',
          value: _formatMs(_effectiveOutputLatencyMs),
        ),
        KeyValueRow(
          label: '抖动缓冲',
          value: _formatMs(_effectiveJitterLatencyMs),
        ),
        if (snapshot.estimatedE2ELatencyMs.isFinite &&
            snapshot.estimatedE2ELatencyMs > 0)
          KeyValueRow(
            label: '预估端到端',
            value: _formatMs(snapshot.estimatedE2ELatencyMs),
          ),
      ],
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ListRow(
          title: const Text('监听端口'),
          subtitle: receiving ? const Text('接收中不可修改') : null,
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
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xs,
            AppSpacing.lg,
            AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.sm,
            children: [
              if (disabledHint != null && !receiving)
                _QuietNoticeBox(message: disabledHint, warning: true),
              isMobile
                  ? actionButton
                  : Align(alignment: Alignment.centerLeft, child: actionButton),
            ],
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < statusRows.length; i++) ...[
                if (i > 0) const Divider(height: 1, thickness: 0.6),
                statusRows[i],
              ],
            ],
          ),
        ),
      ],
    );
  }

  bool _isReceiverActiveTarget(FfiDiscoveredReceiver receiver) {
    final activeNow =
        _isSenderRunning ||
        widget.snapshot.awaitingPairConfirmation != null ||
        widget.busyStarting;
    if (!activeNow) return false;
    final activePubkey = widget.activeTargetPubkey;
    if (activePubkey != null && activePubkey.isNotEmpty) {
      return receiver.pubkeyB64 == activePubkey;
    }
    if (_isSenderRunning) {
      final peerHost = DriftlessFormat.parsePeerHost(widget.snapshot.peerAddr);
      return peerHost != null && peerHost == receiver.host;
    }
    return false;
  }

  Widget _buildAndroidBody(
    BuildContext context, {
    required bool isMobile,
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
        ? '请先在仪表盘停止接收'
        : (blockedByProbe ? '请先停止 UDP 探针' : null);

    final matchedActiveRow = widget.discoveredReceivers.any(
      _isReceiverActiveTarget,
    );

    final effectiveSource = _effectiveSource;
    final activeSource =
        ReverseAudioSource.fromCaptureMode(snapshot.captureMode) ??
        effectiveSource;
    final displaySource = sending ? activeSource : effectiveSource;
    final sourceLocked = anyActiveSend || widget.busy;

    final statusText = awaiting != null
        ? '等待电脑确认'
        : switch (snapshot.state) {
            'Sending' => activeSource == ReverseAudioSource.androidPlayback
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

    final statusRows = <Widget>[
      KeyValueRow(
        label: '当前状态',
        value: statusText,
        valueColor: statusColor,
      ),
      if (sending) ...[
        if (peerLabel != null && peerLabel.isNotEmpty)
          KeyValueRow(label: '目标电脑', value: peerLabel),
        if (snapshot.srcSampleRate > 0)
          KeyValueRow(
            label: '采集采样率',
            value: DriftlessFormat.sampleRate(snapshot.srcSampleRate),
          ),
        KeyValueRow(
          label: '已发包',
          value: DriftlessFormat.count(snapshot.packetsSent),
        ),
        if (snapshot.rttMs.isFinite && snapshot.rttMs > 0)
          KeyValueRow(label: '网络往返', value: _formatMs(snapshot.rttMs)),
      ],
    ];

    final startButtonLabel = displaySource == ReverseAudioSource.androidPlayback
        ? '发送声音'
        : '发送测试音';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (disabledHint != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              0,
            ),
            child: _QuietNoticeBox(message: disabledHint, warning: true),
          ),
        if (awaiting != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              0,
            ),
            child: _QuietNoticeBox(
              message:
                  '等待「${awaiting.name.isNotEmpty ? awaiting.name : '电脑'}」确认配对 · 校验码 ${awaiting.sasCode}',
              warning: false,
            ),
          ),
        SettingControlRow(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            displaySource == ReverseAudioSource.androidPlayback
                ? AppSpacing.sm
                : AppSpacing.md,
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
              AppSpacing.md,
            ),
            child: Text(
              _playbackCaptureHint,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: cs.onSurfaceVariant, height: 1.45),
            ),
          ),
        const CardRowDivider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.sm,
            AppSpacing.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '附近可接收的电脑',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption1
                      .of(context, emphasized: true)
                      .copyWith(color: cs.onSurfaceVariant),
                ),
              ),
              if (widget.onRefreshDiscovery case final refresh?)
                IconButton(
                  tooltip: '刷新附近电脑',
                  onPressed: refresh,
                  iconSize: 18,
                  style: ButtonStyle.from(
                    foregroundColor: cs.onSurfaceVariant,
                    minimumSize: Size.square(minTarget),
                  ),
                  icon: const GlyphIcon(DriftlessGlyphs.refresh, size: 18),
                ),
            ],
          ),
        ),
        if (widget.discoveredReceivers.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: SurfaceLevel.inset.colorOf(cs),
                shape: AppShape.md,
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Text(
                  '没有发现可接收的电脑，请在电脑端打开 Driftless 并开启‘让此电脑接收’',
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: cs.onSurfaceVariant, height: 1.45),
                ),
              ),
            ),
          )
        else ...[
          for (var i = 0; i < widget.discoveredReceivers.length; i++) ...[
            if (i > 0) const CardRowDivider(),
            _DiscoveredPcRow(
              receiver: widget.discoveredReceivers[i],
              startLabel: startButtonLabel,
              isActive: _isReceiverActiveTarget(widget.discoveredReceivers[i]),
              isConnectingThis:
                  widget.busyStarting &&
                  !sending &&
                  awaiting == null &&
                  _isReceiverActiveTarget(widget.discoveredReceivers[i]),
              canStart:
                  disabledHint == null &&
                  !widget.busy &&
                  !anyActiveSend &&
                  widget.onStartSender != null,
              canStop:
                  !widget.cancellingPair &&
                  anyActiveSend &&
                  widget.onStopSender != null,
              isMobile: isMobile,
              onStart: () => widget.onStartSender?.call(
                widget.discoveredReceivers[i],
                displaySource,
              ),
              onStop: () => widget.onStopSender?.call(),
            ),
          ],
        ],
        if (anyActiveSend && !matchedActiveRow && widget.onStopSender != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: Align(
              alignment: isMobile ? Alignment.center : Alignment.centerLeft,
              child: ElasticButton(
                enabled: !widget.cancellingPair,
                child: FilledButton(
                  onPressed: widget.cancellingPair ? null : widget.onStopSender,
                  style: ButtonStyle.from(
                    backgroundColor: cs.errorContainer,
                    foregroundColor: cs.onErrorContainer,
                    minimumSize: Size(
                      isMobile ? double.infinity : 112,
                      isMobile ? 44 : 38,
                    ),
                  ),
                  child: const Text('停止'),
                ),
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < statusRows.length; i++) ...[
                if (i > 0) const Divider(height: 1, thickness: 0.6),
                statusRows[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _DiscoveredPcRow extends StatelessWidget {
  const _DiscoveredPcRow({
    required this.receiver,
    required this.startLabel,
    required this.isActive,
    required this.isConnectingThis,
    required this.canStart,
    required this.canStop,
    required this.isMobile,
    required this.onStart,
    required this.onStop,
  });

  final FfiDiscoveredReceiver receiver;
  final String startLabel;
  final bool isActive;
  final bool isConnectingThis;
  final bool canStart;
  final bool canStop;
  final bool isMobile;
  final VoidCallback onStart;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final title = receiver.name.isNotEmpty ? receiver.name : receiver.host;
    final address = '${receiver.host}:${receiver.port}';
    final showStopStyle = isActive && !isConnectingThis;
    final enabled = isConnectingThis ? false : (showStopStyle ? canStop : canStart);

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: AppSpacing.md,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                Row(
                  spacing: AppSpacing.sm,
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.subheadline
                            .of(context, emphasized: true)
                            .copyWith(color: cs.onSurface),
                      ),
                    ),
                    if (receiver.trusted)
                      const DriftlessChip(label: '已信任', tone: ChipTone.neutral),
                  ],
                ),
                Text(
                  address,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DriftlessFormat.mono(
                    AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
          ElasticButton(
            enabled: enabled,
            child: FilledButton(
              onPressed: enabled ? (showStopStyle ? onStop : onStart) : null,
              style: showStopStyle
                  ? ButtonStyle.from(
                      backgroundColor: cs.errorContainer,
                      foregroundColor: cs.onErrorContainer,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                      ),
                      minimumSize: Size(isMobile ? 76 : 72, isMobile ? 44 : 36),
                    )
                  : ButtonStyle.from(
                      backgroundColor: cs.secondaryContainer,
                      foregroundColor: cs.onSecondaryContainer,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                      ),
                      minimumSize: Size(isMobile ? 96 : 92, isMobile ? 44 : 36),
                    ),
              child: isConnectingThis
                  ? ActivityIndicator(size: 16, color: cs.onSecondaryContainer)
                  : Text(showStopStyle ? '停止' : startLabel),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuietNoticeBox extends StatelessWidget {
  const _QuietNoticeBox({required this.message, required this.warning});

  final String message;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final bg = warning
        ? cs.warningContainer
        : SurfaceLevel.inset.colorOf(cs);
    final fg = warning ? cs.onWarningContainer : cs.onSurface;
    final dot = warning ? cs.warning : cs.primary;

    return DecoratedBox(
      decoration: ShapeDecoration(color: bg, shape: AppShape.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm + 2,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          spacing: AppSpacing.sm,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              child: const SizedBox.square(dimension: 6),
            ),
            Expanded(
              child: Text(
                message,
                style: AppTextStyle.footnote
                    .of(context, emphasized: warning)
                    .copyWith(color: fg, height: 1.35),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
