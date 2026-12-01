import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rust/api.dart';
import 'device_merge.dart';
import 'format.dart';
import 'glyphs.dart';
import 'widgets.dart';

/// Adaptive Dashboard shared by Windows sender and Android receiver:
/// - Hero card: status, active peer / local address, transport, start/stop.
/// - Two live sparkline cards: end-to-end latency and live RMS level.
/// - Windows: nearby / trusted receiver list + primary telemetry & collapsed details.
/// - Android: buffer presets, trusted devices + primary telemetry & collapsed details.
class DashboardView extends StatelessWidget {
  const DashboardView({
    super.key,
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
    required this.onRevokeTrustedPeer,
    required this.onSelectDevice,
    required this.onRefreshDiscovery,
    required this.onToggleSender,
  });

  final bool isAndroid;
  final FfiEngineSnapshot snapshot;
  final List<String> localIps;

  final List<double> latencyHistory;
  final int latencyRevision;
  final List<double> levelHistory;
  final int levelRevision;

  // Android receiver
  final TextEditingController receiverPortController;
  final double targetBufferMs;
  final bool adaptiveJitterEnabled;
  final bool isReceiverRunning;

  // Windows sender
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
  final ValueChanged<FfiTrustedPeer> onRevokeTrustedPeer;
  final void Function(MergedDevice, DeviceTransportMode) onSelectDevice;
  final VoidCallback onRefreshDiscovery;
  final VoidCallback onToggleSender;

  bool get _isRunning => isAndroid ? isReceiverRunning : isSenderRunning;

  bool get _isReconnecting => snapshot.state == 'Reconnecting';

  bool get _isStreaming =>
      snapshot.state == 'Sending' || snapshot.state == 'ReceivingStreaming';

  bool get _isSwitching =>
      busyStarting ||
      _isReconnecting ||
      snapshot.awaitingPairConfirmation != null;

  bool get _isUsbTransport => snapshot.transportMode == 'usb_tcp';

  String get _receiverDisplayPort =>
      DriftlessFormat.receiverDisplayPort(receiverPortController.text);

  String? get _aaudioText {
    final mode = snapshot.aaudioSharingMode;
    if (mode == null || mode.isEmpty) return null;
    final burst = snapshot.aaudioBurstFrames;
    return burst > 0 ? '$mode · ${burst}f' : mode;
  }

  int get _effectiveAdaptiveMs => snapshot.adaptiveTargetMs > 0
      ? snapshot.adaptiveTargetMs.round()
      : targetBufferMs.round();

  String? get _activeUsbName {
    final serial = activeUsbSerial;
    return usbDeviceNames[serial] ??
        usbDevices
            .where((device) => device.serial == serial)
            .firstOrNull
            ?.model ??
        snapshot.peerName;
  }

  (String, StatusTone) _statusBadge() {
    if (snapshot.awaitingPairConfirmation != null) {
      return ('等待确认', StatusTone.waiting);
    }
    return switch (snapshot.state) {
      'ReceivingStreaming' when isAndroid && snapshot.playbackMuted => (
        '焦点静音',
        StatusTone.waiting,
      ),
      'ReceivingStreaming' => ('接收中', StatusTone.active),
      'Sending' => ('推流中', StatusTone.active),
      'Reconnecting' => (
        snapshot.reconnectAttempt > 0
            ? '重连中 #${snapshot.reconnectAttempt}'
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
    final showBluetoothWarning = isAndroid && snapshot.isBluetoothRoute;
    final btRouteName =
        (snapshot.audioRouteName != null && snapshot.audioRouteName!.isNotEmpty)
        ? snapshot.audioRouteName!
        : '蓝牙音频';

    return LayoutBuilder(
      builder: (context, constraints) {
        final contentWidth = constraints.maxWidth;
        final wide = contentWidth >= 900;
        final splitLower = !isAndroid && contentWidth >= 1120;
        final ultraWide = contentWidth >= 1560;
        final sectionGap = ultraWide
            ? AppSpacing.xl
            : (wide ? AppSpacing.lg : AppSpacing.md);
        final heroCard = _buildHeroCard(
          context,
          wide: wide,
          ultraWide: ultraWide,
        );
        final latencyCard = _buildLatencySparkline(context);
        final levelCard = _buildLevelSparkline(context);
        final telemetryColumns = isAndroid
            ? (ultraWide ? 4 : 2)
            : (ultraWide || (wide && !splitLower) ? 4 : 2);
        final telemetryCard = _TelemetryCard(
          isAndroid: isAndroid,
          snapshot: snapshot,
          isStreaming: _isStreaming,
          isSwitching: _isSwitching,
          isUsbTransport: _isUsbTransport,
          captureMode: captureMode,
          redundancyMode: redundancyMode,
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
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.md,
                children: [
                  Expanded(child: latencyCard),
                  Expanded(child: levelCard),
                ],
              ),
            ],
            if (showBluetoothWarning) ...[
              SizedBox(height: sectionGap),
              BluetoothRouteWarningCard(routeName: btRouteName),
            ],
            SizedBox(height: sectionGap),
            if (!isAndroid && splitLower)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: sectionGap,
                children: [
                  Expanded(
                    flex: 6,
                    child: _buildNearbyReceiversCard(context),
                  ),
                  Expanded(flex: 5, child: telemetryCard),
                ],
              )
            else if (!isAndroid) ...[
              _buildNearbyReceiversCard(context),
              SizedBox(height: sectionGap),
              telemetryCard,
            ] else if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: sectionGap,
                children: [
                  Expanded(
                    flex: 6,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: sectionGap,
                      children: [_buildBufferCard(context), telemetryCard],
                    ),
                  ),
                  Expanded(flex: 5, child: _buildTrustedDevicesCard(context)),
                ],
              )
            else ...[
              _buildBufferCard(context),
              const SizedBox(height: AppSpacing.md),
              _buildTrustedDevicesCard(context),
              const SizedBox(height: AppSpacing.md),
              telemetryCard,
            ],
          ],
        );
      },
    );
  }

  Widget _buildHeroCard(
    BuildContext context, {
    required bool wide,
    required bool ultraWide,
  }) {
    final cs = context.colorScheme;
    final (statusLabel, statusTone) = _statusBadge();
    final orderedIps = DriftlessFormat.orderLocalIps(localIps);
    final primaryIp = orderedIps.isNotEmpty ? orderedIps.first : null;
    final peerHost = DriftlessFormat.parsePeerHost(snapshot.peerAddr);
    final awaitingPair = snapshot.awaitingPairConfirmation;

    final usbTarget =
        (_isStreaming && _isUsbTransport) ||
        (!isAndroid && !_isRunning && lastTarget is Usb);
    final Widget? transportChip = usbTarget
        ? const DriftlessChip(
            label: 'USB',
            glyph: DriftlessGlyphs.usb,
            tone: ChipTone.accent,
          )
        : (_isStreaming && snapshot.transportMode == 'udp')
        ? const DriftlessChip(
            label: '局域网',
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
      isAndroid ? 44.0 : 36.0,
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
      isAndroid,
      awaitingPair != null,
      _isReconnecting,
      _isRunning,
    )) {
      (true, _, _, true) => '停止接收',
      (true, _, _, false) => '开启接收',
      (false, true, _, _) => '取消配对',
      (false, false, true, _) => '取消重连',
      (false, false, false, true) => '停止推流',
      _ => '开始推流',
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
                          child: isAndroid
                              ? Align(
                                  alignment: Alignment.centerLeft,
                                  child: _buildAndroidHeroAddress(
                                    context,
                                    primaryIp,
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
                        busy: cancellingPair || (busy && awaitingPair == null),
                        size: ultraWide ? 80 : (wide ? 76 : 72),
                        semanticLabel: heroButtonLabel,
                        onPressed:
                            isAndroid ? onToggleReceiver : onToggleSender,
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

  Widget _buildHeroSubtitle(
    BuildContext context, {
    required FfiAwaitingPair? awaitingPair,
    required String? peerHost,
  }) {
    final cs = context.colorScheme;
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
    if (isAndroid) {
      if (_isStreaming) {
        final peer = snapshot.peerName?.trim();
        text = (peer != null && peer.isNotEmpty) ? peer : peerHost;
      } else {
        final localName = snapshot.localDeviceName.trim();
        text = localName.isNotEmpty ? localName : null;
      }
    } else if (_isUsbTransport) {
      text = activeUsbSerial;
    } else if (_isStreaming) {
      final peer = snapshot.peerName?.trim();
      text = (peer != null && peer.isNotEmpty) ? peer : lastTarget?.name;
    } else if (lastTarget case Lan(:final name)) {
      text = name;
    } else if (lastTarget case Usb(:final serial)) {
      text = serial;
    } else {
      text = null;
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

  Widget _buildAndroidHeroAddress(BuildContext context, String? primaryIp) {
    final cs = context.colorScheme;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: receiverPortController,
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
                minimumSize: const Size.square(44),
              ),
              icon: const GlyphIcon(Glyphs.copy, size: 17),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSenderHeroTarget(BuildContext context, String? peerHost) {
    final cs = context.colorScheme;
    final target = lastTarget;
    final usb = _isUsbTransport || (!_isRunning && target is Usb);
    final title = usb
        ? (_isUsbTransport
              ? _activeUsbName ?? target?.name ?? 'USB 设备'
              : target?.name)
        : (_isRunning && peerHost != null
              ? peerHost
              : (target is Lan ? target.host : null));
    if (title == null) {
      return Text(
        '未选择设备',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.title2
            .of(context, emphasized: true)
            .copyWith(color: cs.onSurfaceVariant),
      );
    }
    final port = _isRunning
        ? parsePeerPort(snapshot.peerAddr) ?? target?.port
        : target?.port;
    final host = !usb && title.contains(':') ? '[$title]' : title;
    return _buildEndpointRichText(
      context,
      host: host,
      port: !usb && port != null ? '$port' : null,
    );
  }

  Widget _buildLatencySparkline(BuildContext context) {
    final cs = context.colorScheme;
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
      values: latencyHistory,
      revision: latencyRevision,
      capacity: latencyHistory.length,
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
      values: levelHistory,
      revision: levelRevision,
      capacity: levelHistory.length,
      minScale: 60.0,
      chartColor: cs.tertiary,
      active: _isStreaming,
      loading: _isSwitching,
      skeletonValueWidth: 84,
      skeletonSubtitleWidth: 136,
    );
  }

  // --- Android Receiver Live Buffer Card ---

  Widget _buildBufferCard(BuildContext context) {
    final cs = context.colorScheme;
    final showAdaptiveState = adaptiveJitterEnabled && _isRunning;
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
              value: DriftlessFormat.nearestBufferPreset(targetBufferMs),
              onChanged: onBufferPresetChanged,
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
              value: adaptiveJitterEnabled,
              onChanged: onAdaptiveJitterChanged,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
      ),
    );
  }

  Widget _buildTrustedDevicesCard(BuildContext context) {
    final cs = context.colorScheme;
    return SectionCard(
      info: const Info(label: '已信任设备', glyph: DriftlessGlyphs.shieldLock),
      actions: [
        if (trustedPeers.isNotEmpty)
          DriftlessChip(
            label: '${trustedPeers.length} 台',
            tone: ChipTone.neutral,
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (trustedPeers.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: Text(
                '暂无已信任设备',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: cs.onSurfaceVariant),
              ),
            )
          else ...[
            for (final (index, peer) in trustedPeers.indexed) ...[
              if (index > 0) const CardRowDivider(),
              ListRow(
                title: Text(
                  peer.name.isNotEmpty ? peer.name : '已信任设备',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  peer.fingerprint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DriftlessFormat.mono(
                    AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
                trailing: DriftlessChip(
                  label: '移除',
                  tone: ChipTone.error,
                  tapTarget: const Size(44, 44),
                  onPressed: () => onRevokeTrustedPeer(peer),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
      ),
    );
  }

  Widget _buildNearbyReceiversCard(BuildContext context) {
    final cs = context.colorScheme;
    final activeHost = isSenderRunning && !_isUsbTransport
        ? DriftlessFormat.parsePeerHost(snapshot.peerAddr)
        : null;
    final target = lastTarget;
    final lanTarget = target is Lan ? target : null;
    final activePort = isSenderRunning && !_isUsbTransport
        ? parsePeerPort(snapshot.peerAddr) ?? lanTarget?.port
        : null;
    final mergedDevices = mergeDevices(
      usbDevices: usbDevices,
      discoveredReceivers: discoveredReceivers,
      usbDeviceNames: usbDeviceNames,
      isSenderRunning: isSenderRunning,
      isUsbTransport: _isUsbTransport,
      activeUsbSerial: activeUsbSerial,
      activeLanHost: activeHost,
      activeLanPort: activePort,
      expectedPeerPubkeyB64: lanTarget?.pubkeyB64,
      discoveryOrder: discoveryOrder,
    );
    final hasDevices = mergedDevices.isNotEmpty;
    final onlineKeys = {for (final rx in discoveredReceivers) rx.pubkeyB64};
    final usbPeerName = _isUsbTransport && isSenderRunning
        ? normalizedDeviceName(
            snapshot.peerName ?? usbDeviceNames[activeUsbSerial] ?? '',
          )
        : '';
    final offlinePeers = [
      for (final peer in trustedPeers)
        if (!onlineKeys.contains(peer.pubkeyB64) &&
            (usbPeerName.isEmpty ||
                normalizedDeviceName(peer.name) != usbPeerName))
          peer,
    ];
    final hasOffline = offlinePeers.isNotEmpty;

    return SectionCard(
      info: const Info(label: '设备', glyph: DriftlessGlyphs.radar),
      actions: [
        if (hasDevices)
          DriftlessChip(
            label: '${mergedDevices.length} 台',
            tone: ChipTone.neutral,
          ),
        IconButton(
          tooltip: '刷新设备',
          onPressed: onRefreshDiscovery,
          iconSize: 18,
          style: ButtonStyle.from(
            foregroundColor: cs.onSurfaceVariant,
            minimumSize: const Size.square(36),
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
      child: (!hasDevices && !hasOffline)
          ? Text(
              '未发现设备，请在接收端开启接收',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: cs.onSurfaceVariant),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final innerWidth = constraints.maxWidth;
                final maxColumns = innerWidth >= 1480
                    ? 3
                    : (innerWidth >= 880 ? 2 : 1);
                final onlineTiles = [
                  for (final entry in mergedDevices)
                    KeyedSubtree(
                      key: ValueKey(entry.usb?.serial ?? entry.lan!.pubkeyB64),
                      child: _buildDeviceRow(entry),
                    ),
                ];
                final offlineTiles = [
                  for (final peer in offlinePeers)
                    KeyedSubtree(
                      key: ValueKey(('offline', peer.pubkeyB64)),
                      child: _OfflinePeerTile(
                        peer: peer,
                        isPreferred: preferredPeerPubkey == peer.pubkeyB64,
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

  Widget _buildDeviceRow(MergedDevice entry) {
    final usb = entry.usb;
    final lan = entry.lan;
    final matchesTarget = switch (lastTarget) {
      Usb(:final serial) => usb?.serial == serial,
      Lan(:final host, :final port, :final pubkeyB64) =>
        lan != null &&
            (pubkeyB64 != null
                ? lan.pubkeyB64 == pubkeyB64
                : lan.host == host && lan.port == port),
      null => false,
    };
    final awaitingPair = snapshot.awaitingPairConfirmation != null;
    final lookalike =
        lan != null &&
        isLookalikeOfTrusted(
          entry.targetFor(DeviceTransportMode.lan, usbDeviceNames),
          trustedPeers,
          lastTrustedHosts: lastTrustedHosts,
        );
    return _DeviceRow(
      entry: entry,
      usbDeviceNames: usbDeviceNames,
      selected: !isSenderRunning && matchesTarget,
      isReconnecting: _isReconnecting,
      isAwaitingPair: awaitingPair && matchesTarget,
      isSwitching:
          !awaitingPair &&
          ((busyStarting && matchesTarget) ||
              (_isReconnecting && entry.isActive)),
      isPreferred: lan != null && preferredPeerPubkey == lan.pubkeyB64,
      lookalike: lookalike,
      busy: busy || cancellingPair || awaitingPair,
      onConnectUsb: entry.isUsbReady
          ? () => onSelectDevice(entry, DeviceTransportMode.usb)
          : null,
      onConnectLan: lan != null
          ? () => onSelectDevice(entry, DeviceTransportMode.lan)
          : null,
    );
  }
}

/// Primary health metrics (always visible) + secondary diagnostics inside a
/// collapsed-by-default disclosure area.
class _TelemetryCard extends StatefulWidget {
  const _TelemetryCard({
    required this.isAndroid,
    required this.snapshot,
    required this.isStreaming,
    required this.isSwitching,
    required this.isUsbTransport,
    required this.captureMode,
    required this.redundancyMode,
    required this.aaudioText,
    required this.columns,
  });

  final bool isAndroid;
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
    final outLat = DriftlessFormat.ms(
      snapshot.outputLatencyMs,
      active: widget.isStreaming && snapshot.outputLatencyMs > 0,
    );
    final pktCount = DriftlessFormat.count(
      widget.isAndroid ? snapshot.packetsReceived : snapshot.packetsSent,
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
        label: widget.isAndroid ? '已收包' : '已发包',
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
        label: '欠载',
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
              minimum: BoxConstraints(minHeight: widget.isAndroid ? 44 : 36),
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

    if (widget.isAndroid) {
      return [
        KeyValueRow(
          label: '采样率',
          value: rate,
          loading: widget.isSwitching,
          skeletonWidth: 68,
        ),
        KeyValueRow(
          label: 'AAudio',
          value: widget.aaudioText ?? '—',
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
        label: '音源',
        value: DriftlessFormat.captureModeLabel(
          widget.isStreaming ? snapshot.captureMode : widget.captureMode,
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
    final rx = lan!;
    final addr = _lanEndpoint(rx);
    return rx.trusted ? addr : '$addr · 未配对';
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

    final modeSwitch = entry.hasBoth
        ? _TransportModeSwitch(
            entry: entry,
            isReconnecting: isReconnecting,
            busy: busy,
            onTintedSurface: highlighted,
            onSelectUsb: onConnectUsb,
            onSelectLan: onConnectLan,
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
                label: '默认',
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

class _TransportModeSwitch extends StatelessWidget {
  const _TransportModeSwitch({
    required this.entry,
    required this.isReconnecting,
    required this.busy,
    required this.onTintedSurface,
    required this.onSelectUsb,
    required this.onSelectLan,
  });

  final MergedDevice entry;
  final bool isReconnecting;
  final bool busy;
  final bool onTintedSurface;
  final VoidCallback? onSelectUsb;
  final VoidCallback? onSelectLan;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final usb = entry.usb;
    final lan = entry.lan;
    final usbActive = entry.activeMode == DeviceTransportMode.usb;
    final lanActive = entry.activeMode == DeviceTransportMode.lan;
    final usbAvailable = entry.isUsbReady;
    final lanAvailable = lan != null;

    final trackColor = onTintedSurface
        ? cs.surface.withValues(
            alpha: cs.brightness == Brightness.dark ? 0.40 : 0.72,
          )
        : SurfaceLevel.inset.colorOf(cs);

    final usbSemantics = usbActive
        ? '当前正在使用有线 USB 模式'
        : usbAvailable
        ? '切换至有线 USB 模式'
        : (usb != null && usb.state == 'unauthorized'
              ? '有线 USB 未授权'
              : '有线 USB 不可用');

    final lanSemantics = lanActive
        ? '当前正在使用无线模式'
        : lanAvailable
        ? (lan.trusted ? '切换至无线模式' : '配对并连接无线模式')
        : '无线模式不可用';

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: trackColor,
        shape: AppShape.full.copyWith(
          side: BorderSide(
            color: cs.outlineVariant.withValues(alpha: 0.45),
            width: 0.6,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xs - 1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            _ModeSegment(
              glyph: DriftlessGlyphs.usb,
              label: '有线',
              semanticLabel: usbSemantics,
              active: usbActive,
              available: usbAvailable,
              isReconnecting: isReconnecting,
              onPressed: (busy || usbActive || !usbAvailable)
                  ? null
                  : onSelectUsb,
            ),
            _ModeSegment(
              glyph: DriftlessGlyphs.network,
              label: '无线',
              semanticLabel: lanSemantics,
              active: lanActive,
              available: lanAvailable,
              isReconnecting: isReconnecting,
              onPressed: (busy || lanActive || !lanAvailable)
                  ? null
                  : onSelectLan,
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeSegment extends StatelessWidget {
  const _ModeSegment({
    required this.glyph,
    required this.label,
    required this.semanticLabel,
    required this.active,
    required this.available,
    required this.isReconnecting,
    required this.onPressed,
  });

  final Glyph glyph;
  final String label;
  final String semanticLabel;
  final bool active;
  final bool available;
  final bool isReconnecting;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final fill = active
        ? (isReconnecting ? cs.warningContainer : cs.primary)
        : Colors.transparent;
    final fg = active
        ? (isReconnecting ? cs.onWarningContainer : cs.onPrimary)
        : (available ? cs.onSurface : cs.outline);

    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 36),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: AppSpacing.xs,
        children: [
          GlyphIcon(glyph, size: 13, color: fg),
          Text(
            label,
            maxLines: 1,
            style: AppTextStyle.caption1
                .of(context, emphasized: active || available)
                .copyWith(color: fg),
          ),
        ],
      ),
    );
    const pad = EdgeInsets.symmetric(horizontal: AppSpacing.md - 2);

    if (onPressed case final tap?) {
      return Semantics(
        button: true,
        enabled: true,
        selected: active,
        label: semanticLabel,
        excludeSemantics: true,
        onTap: tap,
        child: ElasticPress(
          maxGrowth: 2,
          child: PressSurface(
            fill: fill,
            shape: AppShape.full,
            onPressed: tap,
            padding: pad,
            child: content,
          ),
        ),
      );
    }

    return Semantics(
      button: true,
      enabled: false,
      selected: active,
      label: semanticLabel,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: DecoratedBox(
          decoration: ShapeDecoration(color: fill, shape: AppShape.full),
          child: Padding(padding: pad, child: content),
        ),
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
