import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rust/api.dart';
import 'format.dart';
import 'glyphs.dart';
import 'latency_breakdown_card.dart';
import 'reverse_transfer_card.dart';
import 'widgets.dart';

/// Technical diagnostics page using Driftless's shared MetricTile / KeyValueRow
/// / DriftlessChip visual language:
/// 1) 延迟构成
/// 2) 引擎与网络
/// 3) 音频硬件探测
/// 4) UDP 抖动探针
/// 5) 实验功能：反向传输
class DiagnosticsView extends StatelessWidget {
  const DiagnosticsView({
    super.key,
    required this.snapshot,
    required this.instanceId,
    required this.localIps,
    required this.networkError,
    required this.probeTryExclusive,
    required this.audioProbeBusy,
    required this.audioProbeError,
    required this.udpPortController,
    required this.udpMessage,
    required this.onRefreshNetwork,
    required this.onProbeTryExclusiveChanged,
    required this.onRunAudioProbe,
    required this.onStartUdpProbe,
    required this.onStopUdpProbe,
    required this.onExportLatencyTrace,
    this.isAndroid,
    this.receiverPortController,
    this.discoveredReceivers = const [],
    this.reverseBusy = false,
    this.reverseBusyStarting = false,
    this.cancellingPair = false,
    this.activeReverseTargetPubkey,
    this.reverseSource,
    this.onReverseSourceChanged,
    this.onReceiverPortChanged,
    this.onToggleReverseReceiver,
    this.onStartReverseSender,
    this.onStopReverseSender,
    this.onRefreshReverseDiscovery,
    this.onEnsureReverseDiscovery,
  });

  final FfiEngineSnapshot snapshot;
  final BigInt instanceId;
  final List<String> localIps;
  final String? networkError;
  final bool probeTryExclusive;
  final bool audioProbeBusy;
  final String? audioProbeError;
  final TextEditingController udpPortController;
  final String? udpMessage;
  final VoidCallback onRefreshNetwork;
  final ValueChanged<bool> onProbeTryExclusiveChanged;
  final VoidCallback onRunAudioProbe;
  final VoidCallback onStartUdpProbe;
  final VoidCallback onStopUdpProbe;
  final Future<String> Function() onExportLatencyTrace;
  final bool? isAndroid;
  final TextEditingController? receiverPortController;
  final List<FfiDiscoveredReceiver> discoveredReceivers;
  final bool reverseBusy;
  final bool reverseBusyStarting;
  final bool cancellingPair;
  final String? activeReverseTargetPubkey;
  final ReverseAudioSource? reverseSource;
  final ValueChanged<ReverseAudioSource>? onReverseSourceChanged;
  final ValueChanged<String>? onReceiverPortChanged;
  final VoidCallback? onToggleReverseReceiver;
  final void Function(
    FfiDiscoveredReceiver receiver,
    ReverseAudioSource source,
  )?
  onStartReverseSender;
  final VoidCallback? onStopReverseSender;
  final VoidCallback? onRefreshReverseDiscovery;
  final VoidCallback? onEnsureReverseDiscovery;

  String? get _formattedProbeOutput {
    if (audioProbeError case final err?) return err;
    final summary = snapshot.lastProbeSummary;
    if (summary == null || summary.isEmpty) return null;
    try {
      return const JsonEncoder.withIndent('  ').convert(jsonDecode(summary));
    } catch (_) {
      return summary;
    }
  }

  Future<void> _copyText(
    BuildContext context,
    String value,
    String toast,
  ) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted) return;
    BannerHost.maybeOf(context)?.show(toast, level: BannerLevel.success);
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final isMobile = ViewScope.isMobileOf(context);
    final sectionGap = isMobile ? AppSpacing.md : AppSpacing.lg;
    final minTarget = isMobile ? 44.0 : 36.0;
    final probeActive = snapshot.state == 'UdpProbeReceiving';
    final skew = snapshot.clockSkewPpm?.toStringAsFixed(2) ?? '—';
    final orderedIps = DriftlessFormat.orderLocalIps(localIps);
    final probeOutput = _formattedProbeOutput;

    final routeName = snapshot.audioRouteName;
    final routeText = routeName != null && routeName.isNotEmpty
        ? (snapshot.isBluetoothRoute ? '$routeName (蓝牙)' : routeName)
        : (snapshot.isBluetoothRoute ? '蓝牙音频' : '默认');
    final sas = snapshot.sasCode;
    final encryptionText = snapshot.encrypted
        ? 'Noise XX · ${sas != null && sas.isNotEmpty ? sas : '已加密'}'
        : '未连接';

    final engineRows = <Widget>[
      KeyValueRow(label: '平台', value: snapshot.platform, mono: true),
      KeyValueRow(
        label: '设备名称',
        value: snapshot.localDeviceName.isNotEmpty
            ? snapshot.localDeviceName
            : '—',
      ),
      KeyValueRow(
        label: '设备指纹',
        value: snapshot.localFingerprint.isNotEmpty
            ? snapshot.localFingerprint
            : '—',
        mono: true,
      ),
      KeyValueRow(
        label: '音频路由',
        value: routeText,
        valueColor: snapshot.isBluetoothRoute ? cs.warning : null,
      ),
      if (snapshot.audioPriorityDenied)
        KeyValueRow(
          label: '音频线程优先级',
          value: '系统拒绝提升，可能增加断音',
          valueColor: cs.warning,
        ),
      KeyValueRow(
        label: '加密状态',
        value: encryptionText,
        valueColor: snapshot.encrypted ? cs.success : null,
      ),
      KeyValueRow(label: 'FRB 单例', value: instanceId.toString(), mono: true),
      KeyValueRow(
        label: '局域网 IP',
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
                      onPressed: () => _copyText(context, ip, '已复制 $ip'),
                    ),
                ],
              ),
      ),
    ];

    final udpMetrics = <Widget>[
      MetricTile(
        label: '收包',
        value: DriftlessFormat.count(snapshot.packetsReceived),
      ),
      MetricTile(
        label: '丢包',
        value: DriftlessFormat.count(snapshot.packetsLost),
        valueColor: snapshot.packetsLost > BigInt.zero ? cs.warning : null,
      ),
      MetricTile(
        label: '乱序',
        value: DriftlessFormat.count(snapshot.outOfOrder),
        valueColor: snapshot.outOfOrder > BigInt.zero ? cs.warning : null,
      ),
      MetricTile(label: '时钟偏斜', value: skew == '—' ? '—' : '$skew ppm'),
    ];

    final udpDetailRows = <Widget>[
      KeyValueRow(label: '监听地址', value: snapshot.bindAddr ?? '—', mono: true),
      KeyValueRow(
        label: '抖动 p50 / p99 / max',
        value:
            '${snapshot.jitterP50Ms.toStringAsFixed(3)} / '
            '${snapshot.jitterP99Ms.toStringAsFixed(3)} / '
            '${snapshot.jitterMaxMs.toStringAsFixed(3)} ms',
        mono: true,
      ),
      KeyValueRow(
        label: '最大间隔',
        value: '${snapshot.maxGapMs.toStringAsFixed(3)} ms',
        mono: true,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final metricColumns = constraints.maxWidth >= 600 ? 4 : 2;
        final metricRows = <Widget>[];
        for (var i = 0; i < udpMetrics.length; i += metricColumns) {
          final slice = udpMetrics.sublist(
            i,
            math.min(i + metricColumns, udpMetrics.length),
          );
          metricRows.add(
            Row(
              spacing: AppSpacing.sm,
              children: [for (final tile in slice) Expanded(child: tile)],
            ),
          );
        }

        // 1. Per-stage Latency Breakdown & Trace Export
        final latencyCard = LatencyBreakdownCard(
          snapshot: snapshot,
          onExportLatencyTrace: onExportLatencyTrace,
        );

        // 2. Engine Singleton & Local Network
        final engineCard = SectionCard(
          info: const Info(label: '引擎与网络', glyph: DriftlessGlyphs.network),
          actions: [
            IconButton(
              tooltip: '刷新网络与单例状态',
              onPressed: onRefreshNetwork,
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
            AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < engineRows.length; i++) ...[
                if (i > 0) const Divider(height: 1, thickness: 0.6),
                engineRows[i],
              ],
            ],
          ),
        );

        // 3. Audio Hardware Probe
        final hardwareProbeCard = SectionCard(
          info: const Info(
            label: '音频硬件探测',
            glyph: DriftlessGlyphs.hardware,
          ),
          actions: [
            if (probeOutput != null)
              IconButton(
                tooltip: '复制探测结果',
                onPressed: () =>
                    _copyText(context, probeOutput, '已复制硬件探测结果'),
                iconSize: 18,
                style: ButtonStyle.from(
                  foregroundColor: cs.onSurfaceVariant,
                  minimumSize: Size.square(minTarget),
                ),
                icon: const GlyphIcon(Glyphs.copy, size: 18),
              ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ListRow(
                title: const Text('尝试独占'),
                trailing: Switch(
                  semanticLabel: '尝试独占',
                  value: probeTryExclusive,
                  onChanged: audioProbeBusy
                      ? null
                      : onProbeTryExclusiveChanged,
                ),
              ),
              const CardRowDivider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.lg,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.md,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ElasticButton(
                        enabled: !audioProbeBusy,
                        child: FilledButton.icon(
                          onPressed: audioProbeBusy
                              ? null
                              : onRunAudioProbe,
                          style: ButtonStyle.from(
                            minimumSize: Size(0, isMobile ? 44 : 40),
                          ),
                          icon: audioProbeBusy
                              ? ActivityIndicator(
                                  size: 16,
                                  color: cs.onPrimary,
                                )
                              : const GlyphIcon(
                                  DriftlessGlyphs.hardware,
                                  size: 18,
                                ),
                          label: Text(audioProbeBusy ? '探测中…' : '运行硬件探测'),
                        ),
                      ),
                    ),
                    if (probeOutput != null)
                      DecoratedBox(
                        decoration: ShapeDecoration(
                          color: SurfaceLevel.inset.colorOf(cs),
                          shape: AppShape.md,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: 64,
                            maxHeight: 240,
                          ),
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            child: SelectableText(
                              probeOutput,
                              style: DriftlessFormat.mono(
                                AppTextStyle.caption1.of(context).copyWith(
                                  color: audioProbeError != null
                                      ? cs.error
                                      : cs.onSurface,
                                  height: 1.45,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );

        final probeActionButton = ElasticButton(
          child: FilledButton(
            onPressed: probeActive ? onStopUdpProbe : onStartUdpProbe,
            style: probeActive
                ? ButtonStyle.from(
                    backgroundColor: cs.errorContainer,
                    foregroundColor: cs.onErrorContainer,
                    minimumSize: Size(
                      isMobile ? double.infinity : 120,
                      isMobile ? 44 : 40,
                    ),
                  )
                : ButtonStyle.from(
                    minimumSize: Size(
                      isMobile ? double.infinity : 120,
                      isMobile ? 44 : 40,
                    ),
                  ),
            child: Text(probeActive ? '停止探针' : '开启探针'),
          ),
        );

        // 4. UDP Jitter & Clock Skew Probe
        final udpProbeCard = SectionCard(
          info: const Info(
            label: 'UDP 抖动探针',
            glyph: DriftlessGlyphs.diagnostics,
          ),
          actions: [
            StatusPill(
              label: probeActive ? '监听中' : '待机',
              tone: probeActive ? StatusTone.active : StatusTone.idle,
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ListRow(
                title: const Text('监听端口'),
                subtitle: probeActive ? const Text('监听中不可修改') : null,
                trailing: SizedBox(
                  width: 96,
                  child: TextField(
                    controller: udpPortController,
                    enabled: !probeActive,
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
                            color: probeActive
                                ? cs.onSurfaceVariant.opacity60
                                : cs.onSurface,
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
                child: isMobile
                    ? probeActionButton
                    : Align(
                        alignment: Alignment.centerLeft,
                        child: probeActionButton,
                      ),
              ),
              const CardRowDivider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Column(
                  spacing: AppSpacing.sm,
                  children: metricRows,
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
                  children: [
                    for (var i = 0; i < udpDetailRows.length; i++) ...[
                      if (i > 0) const Divider(height: 1, thickness: 0.6),
                      udpDetailRows[i],
                    ],
                  ],
                ),
              ),
            ],
          ),
        );

        // 5. Experimental Reverse Transfer (Tablet → PC)
        final reverseTransferCard = ReverseTransferCard(
          isAndroid: isAndroid ?? snapshot.platform.toLowerCase() == 'android',
          snapshot: snapshot,
          localIps: localIps,
          receiverPortController: receiverPortController,
          discoveredReceivers: discoveredReceivers,
          busy: reverseBusy,
          busyStarting: reverseBusyStarting,
          cancellingPair: cancellingPair,
          activeTargetPubkey: activeReverseTargetPubkey,
          selectedSource: reverseSource,
          onSourceChanged: onReverseSourceChanged,
          onReceiverPortChanged: onReceiverPortChanged,
          onToggleReceiver: onToggleReverseReceiver,
          onStartSender: onStartReverseSender,
          onStopSender: onStopReverseSender,
          onRefreshDiscovery: onRefreshReverseDiscovery,
          onEnsureDiscovery: onEnsureReverseDiscovery,
        );

        final trailingErrors = <Widget>[
          if (snapshot.lastError case final err? when err.isNotEmpty)
            InlineErrorCard(message: err),
        ];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: sectionGap,
          children: [
            latencyCard,
            engineCard,
            if (networkError case final err?) InlineErrorCard(message: err),
            hardwareProbeCard,
            udpProbeCard,
            if (udpMessage case final msg?) InlineErrorCard(message: msg),
            reverseTransferCard,
            ...trailingErrors,
          ],
        );
      },
    );
  }
}
