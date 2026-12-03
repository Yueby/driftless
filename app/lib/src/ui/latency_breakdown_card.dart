import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rust/api.dart';
import 'format.dart';
import 'glyphs.dart';
import 'widgets.dart';

/// Outward tray-arrow icon for exporting latency trace CSV files.
const _exportGlyph = Glyph([
  GlyphPolyline([
    GlyphVertex(12.0, 3.8),
    GlyphVertex(12.0, 14.5),
  ], role: GlyphRole.line),
  GlyphPolyline([
    GlyphVertex(8.2, 7.6),
    GlyphVertex(12.0, 3.8, 0.4),
    GlyphVertex(15.8, 7.6),
  ], role: GlyphRole.line),
  GlyphPolyline([
    GlyphVertex(4.5, 13.8),
    GlyphVertex(4.5, 18.8, 1.8),
    GlyphVertex(19.5, 18.8, 1.8),
    GlyphVertex(19.5, 13.8),
  ], role: GlyphRole.line),
]);

class _LatencyStage {
  const _LatencyStage({
    required this.label,
    required this.ms,
    required this.color,
  });

  final String label;
  final double? ms;
  final Color color;
}

/// Per-stage end-to-end latency breakdown card with stacked bar visualization
/// and receiver-side CSV trace exporter.
class LatencyBreakdownCard extends StatefulWidget {
  const LatencyBreakdownCard({
    super.key,
    required this.snapshot,
    required this.onExportLatencyTrace,
    this.activeRole,
  });

  final FfiEngineSnapshot snapshot;
  final Future<String> Function() onExportLatencyTrace;
  final String? activeRole;

  @override
  State<LatencyBreakdownCard> createState() => _LatencyBreakdownCardState();
}

class _LatencyBreakdownCardState extends State<LatencyBreakdownCard> {
  bool _exporting = false;
  String? _exportedPath;
  String? _exportError;

  bool get _isStreaming =>
      widget.snapshot.state == 'ReceivingStreaming' ||
      widget.snapshot.state == 'Sending';

  bool get _isReceiverMode =>
      widget.activeRole == 'receive' ||
      widget.snapshot.role.toLowerCase() == 'receiver' ||
      widget.snapshot.state == 'ReceivingStreaming' ||
      widget.snapshot.state == 'ReceivingWaiting';

  String? get _aaudioLabel {
    final mode = widget.snapshot.aaudioSharingMode;
    if (mode == null || mode.isEmpty) return null;
    final burst = widget.snapshot.aaudioBurstFrames;
    return burst > 0 ? 'AAudio · $mode · ${burst}f' : 'AAudio · $mode';
  }

  double? _stageMs(double raw) {
    if (!_isStreaming || !raw.isFinite || raw <= 0) return null;
    return raw;
  }

  String _formatExportError(Object error) {
    final raw = error.toString().trim();
    final lower = raw.toLowerCase();
    if (lower.contains('no receiver latency trace') ||
        lower.contains('no trace') ||
        lower.contains('nothing recorded') ||
        lower.contains('not found')) {
      return '暂无可导出的延迟记录，请先接收音频。';
    }
    final cleaned = raw
        .replaceFirst(RegExp(r'^AnyhowException\((.*)\)$', dotAll: true), r'$1')
        .replaceFirst(RegExp(r'^Exception:\s*'), '')
        .trim();
    return cleaned.isEmpty ? '导出延迟记录失败，请稍后重试。' : '导出失败：$cleaned';
  }

  Future<void> _handleExport() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _exportError = null;
    });
    try {
      final path = await widget.onExportLatencyTrace();
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _exportedPath = path;
        _exportError = null;
      });
      BannerHost.maybeOf(
        context,
      )?.show('延迟记录已导出', level: BannerLevel.success);
    } catch (error) {
      if (!mounted) return;
      final message = _formatExportError(error);
      setState(() {
        _exporting = false;
        _exportError = message;
      });
      BannerHost.maybeOf(context)?.show(message, level: BannerLevel.warning);
    }
  }

  Future<void> _copyPath(String path) async {
    await Clipboard.setData(ClipboardData(text: path));
    if (!mounted) return;
    BannerHost.maybeOf(
      context,
    )?.show('已复制延迟记录路径', level: BannerLevel.success);
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final isMobile = ViewScope.isMobileOf(context);
    final minTarget = isMobile ? 44.0 : 36.0;
    final snapshot = widget.snapshot;

    final stages = <_LatencyStage>[
      _LatencyStage(
        label: '采集端',
        ms: _stageMs(snapshot.latSenderMs),
        color: cs.tertiary,
      ),
      _LatencyStage(
        label: '网络',
        ms: _stageMs(snapshot.latWireMs),
        color: cs.success,
      ),
      _LatencyStage(
        label: '抖动缓冲',
        ms: _stageMs(snapshot.latJitterBufferMs),
        color: cs.primary,
      ),
      _LatencyStage(
        label: '输出队列',
        ms: _stageMs(snapshot.latSinkQueueMs),
        color: cs.warning,
      ),
      _LatencyStage(
        label: '重采样',
        ms: _stageMs(snapshot.latResamplerMs),
        color: cs.secondary,
      ),
      _LatencyStage(
        label: '输出设备',
        ms: _stageMs(snapshot.latOutputMs),
        color: cs.error,
      ),
    ];

    var stageSum = 0.0;
    int? largestIndex;
    var largestMs = 0.0;
    for (var i = 0; i < stages.length; i++) {
      final ms = stages[i].ms;
      if (ms != null) {
        stageSum += ms;
        if (ms > largestMs) {
          largestMs = ms;
          largestIndex = i;
        }
      }
    }

    final rawTotal = snapshot.estimatedE2ELatencyMs;
    final double? totalMs = !_isStreaming
        ? null
        : (rawTotal.isFinite && rawTotal > 0
              ? rawTotal
              : (stageSum > 0 ? stageSum : null));
    final denomMs = math.max(stageSum, totalMs ?? 0.0);
    final unattributedMs = (totalMs != null && totalMs > stageSum + 0.5)
        ? totalMs - stageSum
        : 0.0;

    final (statusLabel, statusTone) = switch (snapshot.state) {
      'ReceivingStreaming' || 'Sending' => ('实时', StatusTone.active),
      'ReceivingWaiting' || 'Reconnecting' => ('等待连接', StatusTone.waiting),
      _ => ('未连接', StatusTone.idle),
    };
    final aaudioLabel = _aaudioLabel;

    return SectionCard(
      info: const Info(label: '延迟构成', glyph: DriftlessGlyphs.latency),
      actions: [StatusPill(label: statusLabel, tone: statusTone)],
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: AppSpacing.md,
              children: [
                // Total E2E summary + optional AAudio metadata chip
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      spacing: AppSpacing.xs - 2,
                      children: [
                        Text(
                          '预估端到端',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(color: cs.onSurfaceVariant),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          spacing: AppSpacing.xs,
                          children: [
                            Text(
                              totalMs != null
                                  ? totalMs.toStringAsFixed(1)
                                  : '—',
                              style: DriftlessFormat.tabular(
                                AppTextStyle.title2
                                    .of(context, emphasized: true)
                                    .copyWith(
                                      color: totalMs != null
                                          ? cs.onSurface
                                          : cs.onSurfaceVariant,
                                      letterSpacing: -0.4,
                                    ),
                              ),
                            ),
                            if (totalMs != null)
                              Text(
                                'ms',
                                style: DriftlessFormat.tabular(
                                  AppTextStyle.footnote
                                      .of(context, emphasized: true)
                                      .copyWith(color: cs.onSurfaceVariant),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                    if (aaudioLabel != null)
                      DriftlessChip(
                        label: aaudioLabel,
                        tone: ChipTone.neutral,
                      ),
                  ],
                ),

                // Stacked horizontal breakdown bar (decorative; rows provide full semantics)
                ExcludeSemantics(
                  child: _StackedLatencyBar(
                    stages: stages,
                    unattributedMs: unattributedMs,
                    trackColor: SurfaceLevel.inset.colorOf(cs),
                  ),
                ),

                // Per-stage breakdown rows ordered along the audio path
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  spacing: AppSpacing.xs,
                  children: [
                    for (var i = 0; i < stages.length; i++)
                      _LatencyStageRow(
                        stage: stages[i],
                        denomMs: denomMs,
                        isLargest: largestIndex == i,
                        dark: dark,
                      ),
                  ],
                ),
              ],
            ),
          ),

          if (_isReceiverMode) ...[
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
                mainAxisSize: MainAxisSize.min,
                spacing: AppSpacing.md,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ElasticButton(
                      enabled: !_exporting,
                      child: FilledButton.icon(
                        onPressed: _exporting ? null : _handleExport,
                        style: ButtonStyle.from(
                          minimumSize: Size(0, isMobile ? 44 : 40),
                        ),
                        icon: _exporting
                            ? ActivityIndicator(size: 16, color: cs.onPrimary)
                            : const GlyphIcon(_exportGlyph, size: 18),
                        label: Text(_exporting ? '导出中…' : '导出延迟记录'),
                      ),
                    ),
                  ),
                  if (_exportError case final err?)
                    Semantics(
                      liveRegion: true,
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: cs.errorContainer,
                          shape: AppShape.md,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.sm + 2,
                          ),
                          child: Text(
                            err,
                            style: AppTextStyle.footnote
                                .of(context, emphasized: true)
                                .copyWith(color: cs.onErrorContainer),
                          ),
                        ),
                      ),
                    ),
                  if (_exportedPath case final path?)
                    Semantics(
                      liveRegion: true,
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: SurfaceLevel.inset.colorOf(cs),
                          shape: AppShape.md,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.md,
                            AppSpacing.sm,
                            AppSpacing.xs,
                            AppSpacing.md,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            spacing: AppSpacing.xs,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '已导出 CSV',
                                      style: AppTextStyle.caption1
                                          .of(context, emphasized: true)
                                          .copyWith(color: cs.success),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: '复制路径',
                                    onPressed: () => _copyPath(path),
                                    iconSize: 16,
                                    style: ButtonStyle.from(
                                      foregroundColor: cs.onSurfaceVariant,
                                      minimumSize: Size.square(minTarget),
                                    ),
                                    icon: const GlyphIcon(
                                      Glyphs.copy,
                                      size: 16,
                                    ),
                                  ),
                                ],
                              ),
                              Padding(
                                padding: const EdgeInsets.only(
                                  right: AppSpacing.sm,
                                ),
                                child: SelectableText(
                                  path,
                                  style: DriftlessFormat.mono(
                                    AppTextStyle.caption1
                                        .of(context)
                                        .copyWith(
                                          color: cs.onSurface,
                                          height: 1.4,
                                        ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StackedLatencyBar extends StatelessWidget {
  const _StackedLatencyBar({
    required this.stages,
    required this.unattributedMs,
    required this.trackColor,
  });

  final List<_LatencyStage> stages;
  final double unattributedMs;
  final Color trackColor;

  @override
  Widget build(BuildContext context) {
    final activeSegments = [
      for (final stage in stages)
        if (stage.ms != null && stage.ms! > 0) stage,
    ];

    return ClipRSuperellipse(
      borderRadius: AppRadius.full,
      child: DecoratedBox(
        decoration: BoxDecoration(color: trackColor),
        child: SizedBox(
          height: 10,
          child: activeSegments.isEmpty
              ? null
              : Row(
                  spacing: 2,
                  // A childless ColoredBox collapses to zero height unless the row stretches it.
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final segment in activeSegments)
                      Expanded(
                        flex: math.max(1, (segment.ms! * 100).round()),
                        child: ColoredBox(color: segment.color),
                      ),
                    if (unattributedMs > 0)
                      Expanded(
                        flex: math.max(1, (unattributedMs * 100).round()),
                        child: const SizedBox.expand(),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _LatencyStageRow extends StatelessWidget {
  const _LatencyStageRow({
    required this.stage,
    required this.denomMs,
    required this.isLargest,
    required this.dark,
  });

  final _LatencyStage stage;
  final double denomMs;
  final bool isLargest;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final ms = stage.ms;
    final hasValue = ms != null;
    final pct = hasValue && denomMs > 0
        ? ((ms / denomMs) * 100).clamp(0, 100).round()
        : null;

    final valueText = hasValue ? '${ms.toStringAsFixed(1)} ms' : '—';
    final pctText = pct != null ? '$pct%' : null;

    final semanticLabel = hasValue
        ? '${stage.label}${isLargest ? '，最大占比' : ''}，${ms.toStringAsFixed(1)} 毫秒${pct != null ? '，占 $pct%' : ''}'
        : '${stage.label}，暂无数据';

    final rowContent = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isLargest ? AppSpacing.sm + 2 : AppSpacing.xs,
        vertical: isLargest ? AppSpacing.sm : AppSpacing.xs + 2,
      ),
      child: Row(
        spacing: AppSpacing.sm,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: hasValue ? stage.color : cs.outlineVariant,
              shape: BoxShape.circle,
            ),
            child: SizedBox.square(dimension: isLargest ? 9 : 8),
          ),
          Expanded(
            child: Row(
              spacing: AppSpacing.sm,
              children: [
                Flexible(
                  child: Text(
                    stage.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote
                        .of(context, emphasized: isLargest)
                        .copyWith(
                          color: isLargest
                              ? cs.onSurface
                              : (hasValue
                                    ? cs.onSurface
                                    : cs.onSurfaceVariant),
                        ),
                  ),
                ),
                if (isLargest)
                  DecoratedBox(
                    decoration: ShapeDecoration(
                      color: stage.color.withValues(alpha: dark ? 0.24 : 0.14),
                      shape: AppShape.full,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm - 1,
                        vertical: 2,
                      ),
                      child: Text(
                        '最大',
                        maxLines: 1,
                        style: AppTextStyle.caption2
                            .of(context, emphasized: true)
                            .copyWith(color: cs.onSurface),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.sm,
            children: [
              Text(
                valueText,
                maxLines: 1,
                style: DriftlessFormat.tabular(
                  AppTextStyle.footnote
                      .of(context, emphasized: hasValue)
                      .copyWith(
                        color: hasValue ? cs.onSurface : cs.onSurfaceVariant,
                      ),
                ),
              ),
              if (pctText != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 34),
                  child: Text(
                    pctText,
                    maxLines: 1,
                    textAlign: TextAlign.right,
                    style: DriftlessFormat.tabular(
                      AppTextStyle.caption1
                          .of(context, emphasized: isLargest)
                          .copyWith(
                            color: isLargest
                                ? cs.onSurface
                                : cs.onSurfaceVariant,
                          ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );

    final child = isLargest
        ? DecoratedBox(
            decoration: ShapeDecoration(
              color: stage.color.withValues(alpha: dark ? 0.14 : 0.08),
              shape: AppShape.md,
            ),
            child: rowContent,
          )
        : rowContent;

    return Semantics(
      container: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: child,
    );
  }
}
