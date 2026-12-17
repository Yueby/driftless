import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rust/api.dart';
import 'glyphs.dart';
import 'widgets.dart';

const _autoStopModeSegments = <(String, String)>[
  ('any', '上线或切换默认'),
  ('default_only', '仅切为默认'),
];

/// Dedicated Windows secondary settings page for configuring auto-stop when
/// selected headphones or playback endpoints connect / become default:
/// 1) 自动断开规则 (master switch + trigger mode)
/// 2) 目标耳机 / 播放设备 (connected audio endpoints + selected offline/historical devices)
class AudioDeviceAutoStopView extends StatelessWidget {
  const AudioDeviceAutoStopView({
    super.key,
    required this.enabled,
    required this.mode,
    required this.selectedDevices,
    required this.watchableEndpoints,
    required this.loadingWatchableEndpoints,
    required this.onEnabledChanged,
    required this.onModeChanged,
    required this.onToggleDevice,
    required this.onRefreshWatchableEndpoints,
    this.muteLocalOnStream = false,
    this.captureMode = 'process_loopback',
  });

  final bool enabled;
  final String mode;
  final List<FfiStoredAudioDevice> selectedDevices;
  final List<FfiWatchableAudioEndpoint> watchableEndpoints;
  final bool loadingWatchableEndpoints;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<String> onModeChanged;
  final ValueChanged<FfiStoredAudioDevice> onToggleDevice;
  final VoidCallback onRefreshWatchableEndpoints;
  final bool muteLocalOnStream;
  final String captureMode;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final isMobile = ViewScope.isMobileOf(context);
    final sectionGap = isMobile ? AppSpacing.md : AppSpacing.lg;
    final minTarget = isMobile ? 44.0 : 36.0;

    final effectiveMode = mode == 'default_only' ? 'default_only' : 'any';
    final selectedIds = {
      for (final device in selectedDevices) device.deviceId,
    };
    final watchableIds = {
      for (final endpoint in watchableEndpoints) endpoint.deviceId,
    };
    final connectedEndpoints = [
      for (final endpoint in watchableEndpoints)
        if (endpoint.state == 'active') endpoint,
    ];
    final selectedOfflineEndpoints = [
      for (final endpoint in watchableEndpoints)
        if (endpoint.state != 'active' &&
            selectedIds.contains(endpoint.deviceId))
          endpoint,
    ];
    final historicalDevices = [
      for (final device in selectedDevices)
        if (!watchableIds.contains(device.deviceId)) device,
    ];
    final hasVisibleDevices =
        connectedEndpoints.isNotEmpty ||
        selectedOfflineEndpoints.isNotEmpty ||
        historicalDevices.isNotEmpty;

    final String masterSubtitle;
    if (enabled) {
      masterSubtitle = effectiveMode == 'default_only'
          ? '切为默认输出时自动停止并拦截发送'
          : '接入时自动停止并拦截发送';
    } else if (muteLocalOnStream && captureMode == 'process_loopback') {
      masterSubtitle = '已暂停 · 已开启本机静音，关闭后可与本机同时出声';
    } else {
      masterSubtitle = '已暂停 · 接入耳机不会断开，可同时出声';
    }

    final rulesCard = SectionCard(
      info: const Info(label: '自动断开规则', glyph: DriftlessGlyphs.headphones),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ListRow(
            title: const Text('连入耳机时自动断开'),
            subtitle: Text(masterSubtitle),
            trailing: Switch(
              semanticLabel: '连入耳机时自动断开',
              value: enabled,
              onChanged: onEnabledChanged,
            ),
          ),
          const CardRowDivider(),
          AnimatedOpacity(
            opacity: enabled ? 1.0 : 0.68,
            duration: context.motionDuration(const Duration(milliseconds: 180)),
            child: SettingControlRow(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              label: Text('触发方式', style: context.listTitleStyle),
              description: '「仅切为默认」适合 2.4G 无线接收器，或仅在切换输出时断开',
              controlWidth: 360,
              control: DriftlessSegmentedControl<String>(
                segments: _autoStopModeSegments,
                value: effectiveMode,
                enabled: true,
                onChanged: onModeChanged,
              ),
            ),
          ),
        ],
      ),
    );

    final devicesCard = SectionCard(
      info: const Info(label: '目标耳机 / 播放设备', glyph: DriftlessGlyphs.headphones),
      actions: [
        if (selectedDevices.isNotEmpty)
          DriftlessChip(
            label: '已选 ${selectedDevices.length} 台',
            tone: ChipTone.accent,
          ),
        IconButton(
          tooltip: '刷新播放设备',
          onPressed: loadingWatchableEndpoints
              ? null
              : onRefreshWatchableEndpoints,
          iconSize: 18,
          style: ButtonStyle.from(
            foregroundColor: cs.onSurfaceVariant,
            minimumSize: Size.square(minTarget),
          ),
          icon: loadingWatchableEndpoints
              ? const ActivityIndicator(size: 16)
              : const GlyphIcon(DriftlessGlyphs.refresh, size: 18),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: AppSpacing.md,
          children: [
            if (!enabled)
              const QuietNoticeBox(
                message: '自动断开已暂停，可预先勾选目标设备，开启上方开关后立即生效',
                tone: NoticeTone.neutral,
              )
            else if (selectedDevices.isEmpty)
              const QuietNoticeBox(
                message: '请至少勾选一个耳机或播放设备，自动断开才会生效',
                tone: NoticeTone.neutral,
              ),
            if (!hasVisibleDevices)
              DecoratedBox(
                decoration: ShapeDecoration(
                  color: SurfaceLevel.inset.colorOf(cs),
                  shape: AppShape.md,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.xl,
                  ),
                  child: loadingWatchableEndpoints
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          spacing: AppSpacing.sm,
                          children: [
                            const ActivityIndicator(size: 16),
                            Flexible(
                              child: Text(
                                '正在查找播放设备…',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.footnote
                                    .of(context)
                                    .copyWith(color: cs.onSurfaceVariant),
                              ),
                            ),
                          ],
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: AppSpacing.xs,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              spacing: AppSpacing.sm,
                              children: [
                                GlyphIcon(
                                  DriftlessGlyphs.headphones,
                                  size: 16,
                                  color: cs.onSurfaceVariant,
                                ),
                                Flexible(
                                  child: Text(
                                    '未检测到已连接的播放设备',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.subheadline
                                        .of(context)
                                        .copyWith(color: cs.onSurface),
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              '请先连接耳机或播放设备，再点击右上角刷新',
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.footnote
                                  .of(context)
                                  .copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                ),
              )
            else ...[
              Text(
                '仅显示当前已连接的播放设备，连接耳机后点击右上角刷新',
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: cs.onSurfaceVariant),
              ),
              AnimatedOpacity(
                opacity: enabled ? 1.0 : 0.72,
                duration: context.motionDuration(
                  const Duration(milliseconds: 180),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.sm,
                  children: [
                    for (final ep in connectedEndpoints)
                      _WatchableEndpointTile(
                        name: ep.name,
                        state: ep.state,
                        isDefault: ep.isDefault,
                        isHeadphoneHint: ep.isHeadphoneHint,
                        isHistorical: false,
                        selected: selectedIds.contains(ep.deviceId),
                        ruleEnabled: enabled,
                        onPressed: () => onToggleDevice(
                          FfiStoredAudioDevice(
                            deviceId: ep.deviceId,
                            name: ep.name,
                          ),
                        ),
                      ),
                    for (final ep in selectedOfflineEndpoints)
                      _WatchableEndpointTile(
                        name: ep.name,
                        state: ep.state,
                        isDefault: ep.isDefault,
                        isHeadphoneHint: ep.isHeadphoneHint,
                        isHistorical: false,
                        selected: true,
                        ruleEnabled: enabled,
                        onPressed: () => onToggleDevice(
                          FfiStoredAudioDevice(
                            deviceId: ep.deviceId,
                            name: ep.name,
                          ),
                        ),
                      ),
                    for (final saved in historicalDevices)
                      _WatchableEndpointTile(
                        name: saved.name.isNotEmpty
                            ? saved.name
                            : saved.deviceId,
                        state: 'historical',
                        isDefault: false,
                        isHeadphoneHint: false,
                        isHistorical: true,
                        selected: true,
                        ruleEnabled: enabled,
                        onPressed: () => onToggleDevice(saved),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: sectionGap,
      children: [rulesCard, devicesCard],
    );
  }
}

class _WatchableEndpointTile extends StatelessWidget {
  const _WatchableEndpointTile({
    required this.name,
    required this.state,
    required this.isDefault,
    required this.isHeadphoneHint,
    required this.isHistorical,
    required this.selected,
    required this.ruleEnabled,
    required this.onPressed,
  });

  final String name;
  final String state;
  final bool isDefault;
  final bool isHeadphoneHint;
  final bool isHistorical;
  final bool selected;
  final bool ruleEnabled;
  final VoidCallback? onPressed;

  String get _stateLabel {
    if (isHistorical) return '历史设备';
    return switch (state) {
      'active' => '已连接',
      'unplugged' => '未插入',
      _ => '未连接',
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final isActive = !isHistorical && state == 'active';
    final fill = selected
        ? cs.primary.withValues(alpha: dark ? 0.14 : 0.08)
        : SurfaceLevel.block.colorOf(cs);
    final shape = selected
        ? AppShape.md.copyWith(
            side: BorderSide(
              color: cs.primary.withValues(alpha: ruleEnabled ? 0.65 : 0.35),
              width: 1.2,
            ),
          )
        : AppShape.md;
    final fg = cs.onSurface;
    final sub = cs.onSurfaceVariant;

    return Semantics(
      button: true,
      checked: selected,
      label: '$name，$_stateLabel${isDefault ? '，当前默认' : ''}',
      child: PressSurface(
        fill: fill,
        shape: shape,
        selected: selected,
        minimum: const BoxConstraints(minHeight: 44),
        onPressed: onPressed,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm + 2,
        ),
        child: Row(
          spacing: AppSpacing.md,
          children: [
            DecoratedBox(
              decoration: ShapeDecoration(
                color: selected ? cs.primary : Colors.transparent,
                shape: RoundedSuperellipseBorder(
                  borderRadius: const BorderRadius.all(Radius.circular(6)),
                  side: selected
                      ? BorderSide.none
                      : BorderSide(color: cs.outline, width: 1.5),
                ),
              ),
              child: SizedBox.square(
                dimension: 20,
                child: selected
                    ? Center(
                        child: GlyphIcon(
                          Glyphs.check,
                          size: 13,
                          color: cs.onPrimary,
                        ),
                      )
                    : null,
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  Row(
                    spacing: AppSpacing.xs + 2,
                    children: [
                      if (isHeadphoneHint)
                        GlyphIcon(
                          DriftlessGlyphs.headphones,
                          size: 15,
                          color: selected ? cs.primary : cs.onSurfaceVariant,
                        ),
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.subheadline
                              .of(context, emphasized: selected)
                              .copyWith(color: fg),
                        ),
                      ),
                    ],
                  ),
                  if (!isActive)
                    Text(
                      _stateLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: sub),
                    ),
                ],
              ),
            ),
            if (isDefault)
              DecoratedBox(
                decoration: ShapeDecoration(
                  color: cs.primaryContainer,
                  shape: AppShape.full,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm + 2,
                    vertical: 3,
                  ),
                  child: Text(
                    '当前默认',
                    maxLines: 1,
                    style: AppTextStyle.caption1
                        .of(context, emphasized: true)
                        .copyWith(color: cs.onPrimaryContainer),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
