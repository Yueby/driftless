import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rust/api.dart';
import 'format.dart';
import 'glyphs.dart';
import 'widgets.dart';

const _settingsMultiDeviceSegments = <(String, String)>[
  ('reject_busy', '拒绝新连接'),
  ('preempt_trusted', '信任设备接管'),
];

const _settingsCaptureModeSegments = <(String, String)>[
  ('process_loopback', '系统内录'),
  ('endpoint_loopback', '声卡端点'),
  ('test_tone', '测试音'),
];

const _settingsFormatSegments = <(String, String)>[
  ('s16', '16-bit'),
  ('s24', '24-bit'),
  ('f32', '32-bit（默认）'),
];

const _settingsRedundancySegments = <(String, String)>[
  ('off', '关闭'),
  ('auto', '自动'),
  ('always', '开启'),
];

/// Unified Settings page shared by Windows sender and Android receiver:
/// 1) 连接与自动化
/// 2) 设备与信任
/// 3) 音频与传输
/// 4) 桌面与托盘 (Windows)
/// 5) 外观与工具
class SettingsView extends StatelessWidget {
  const SettingsView({
    super.key,
    required this.isAndroid,
    required this.snapshot,
    required this.localIps,
    required this.busy,
    required this.isReceiverRunning,
    required this.isSenderRunning,
    required this.autoConnectTrusted,
    required this.autoStartReceiverOnLaunch,
    required this.autoReconnect,
    required this.muteLocalOnStream,
    required this.closeToTray,
    required this.launchAtStartup,
    required this.pauseOnNoisy,
    required this.multiDevicePolicy,
    required this.preferredPeerPubkey,
    required this.deviceNameController,
    required this.trustedPeers,
    required this.discoveredReceivers,
    required this.receiverPortController,
    required this.targetBufferMs,
    required this.adaptiveJitterEnabled,
    required this.receiverTryExclusive,
    required this.captureMode,
    required this.sampleFormat,
    required this.redundancyMode,
    required this.endpoints,
    required this.selectedDeviceId,
    required this.loadingEndpoints,
    required this.appearanceSummary,
    required this.onAutoConnectTrustedChanged,
    required this.onAutoStartReceiverOnLaunchChanged,
    required this.onAutoReconnectChanged,
    required this.onMuteLocalOnStreamChanged,
    required this.onCloseToTrayChanged,
    required this.onLaunchAtStartupChanged,
    required this.onPauseOnNoisyChanged,
    required this.onMultiDevicePolicyChanged,
    required this.onSaveDeviceName,
    required this.onTogglePreferredPeer,
    required this.onRevokeTrustedPeer,
    required this.onReceiverPortChanged,
    required this.onBufferPresetChanged,
    required this.onAdaptiveJitterChanged,
    required this.onTryExclusiveChanged,
    required this.onRefreshIps,
    required this.onCaptureModeChanged,
    required this.onDeviceChanged,
    required this.onRefreshEndpoints,
    required this.onSampleFormatChanged,
    required this.onRedundancyModeChanged,
    required this.onOpenAppearance,
    required this.onOpenDiagnostics,
    required this.aboutSummary,
    required this.onOpenAbout,
  });

  final bool isAndroid;
  final FfiEngineSnapshot snapshot;
  final List<String> localIps;
  final bool busy;
  final bool isReceiverRunning;
  final bool isSenderRunning;

  // Automation & multi-device settings
  final bool autoConnectTrusted;
  final bool autoStartReceiverOnLaunch;
  final bool autoReconnect;
  final bool muteLocalOnStream;
  final bool closeToTray;
  final bool launchAtStartup;
  final bool pauseOnNoisy;
  final String multiDevicePolicy;
  final String? preferredPeerPubkey;
  final TextEditingController deviceNameController;
  final List<FfiTrustedPeer> trustedPeers;
  final List<FfiDiscoveredReceiver> discoveredReceivers;

  // Audio & transport settings
  final TextEditingController receiverPortController;
  final double targetBufferMs;
  final bool adaptiveJitterEnabled;
  final bool receiverTryExclusive;
  final String captureMode;
  final String sampleFormat;
  final String redundancyMode;
  final List<FfiAudioEndpoint> endpoints;
  final String? selectedDeviceId;
  final bool loadingEndpoints;

  // Appearance sub-page summary
  final String appearanceSummary;

  // Callbacks
  final ValueChanged<bool> onAutoConnectTrustedChanged;
  final ValueChanged<bool> onAutoStartReceiverOnLaunchChanged;
  final ValueChanged<bool> onAutoReconnectChanged;
  final ValueChanged<bool> onMuteLocalOnStreamChanged;
  final ValueChanged<bool> onCloseToTrayChanged;
  final ValueChanged<bool> onLaunchAtStartupChanged;
  final ValueChanged<bool> onPauseOnNoisyChanged;
  final ValueChanged<String> onMultiDevicePolicyChanged;
  final VoidCallback onSaveDeviceName;
  final ValueChanged<FfiTrustedPeer> onTogglePreferredPeer;
  final ValueChanged<FfiTrustedPeer> onRevokeTrustedPeer;
  final ValueChanged<String> onReceiverPortChanged;
  final ValueChanged<double> onBufferPresetChanged;
  final ValueChanged<bool> onAdaptiveJitterChanged;
  final ValueChanged<bool> onTryExclusiveChanged;
  final VoidCallback onRefreshIps;
  final ValueChanged<String> onCaptureModeChanged;
  final ValueChanged<String?> onDeviceChanged;
  final VoidCallback onRefreshEndpoints;
  final ValueChanged<String> onSampleFormatChanged;
  final ValueChanged<String> onRedundancyModeChanged;
  final VoidCallback onOpenAppearance;
  final VoidCallback onOpenDiagnostics;
  final String aboutSummary;
  final VoidCallback onOpenAbout;

  bool get _isRunning => isAndroid ? isReceiverRunning : isSenderRunning;

  bool get _isStreaming =>
      snapshot.state == 'Sending' || snapshot.state == 'ReceivingStreaming';

  String get _receiverDisplayPort =>
      DriftlessFormat.receiverDisplayPort(receiverPortController.text);

  double get _minTarget => isAndroid ? 44.0 : 36.0;

  @override
  Widget build(BuildContext context) {
    final sectionGap = ViewScope.isMobileOf(context)
        ? AppSpacing.md
        : AppSpacing.lg;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: sectionGap,
      children: [
        _buildAutomationCard(context),
        _buildDeviceAndTrustCard(context),
        _buildAudioTransportCard(context),
        if (!isAndroid) _buildDesktopTrayCard(context),
        _buildAppearanceAndToolsCard(context),
      ],
    );
  }

  Widget _buildAutomationCard(BuildContext context) {
    return SectionCard(
      info: const Info(label: '连接与自动化', glyph: DriftlessGlyphs.link),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Shared by both roles, same order: start with the device, start the
          // role's work on its own, then recover from drops.
          ListRow(
            title: const Text('开机自动启动'),
            trailing: Switch(
              semanticLabel: '开机自动启动',
              value: launchAtStartup,
              onChanged: onLaunchAtStartupChanged,
            ),
          ),
          const CardRowDivider(),
          if (isAndroid)
            ListRow(
              title: const Text('启动时自动开启接收'),
              trailing: Switch(
                semanticLabel: '启动时自动开启接收',
                value: autoStartReceiverOnLaunch,
                onChanged: onAutoStartReceiverOnLaunchChanged,
              ),
            )
          else ...[
            ListRow(
              title: const Text('自动连接已信任设备'),
              trailing: Switch(
                semanticLabel: '自动连接已信任设备',
                value: autoConnectTrusted,
                onChanged: onAutoConnectTrustedChanged,
              ),
            ),
            const CardRowDivider(),
            ListRow(
              title: const Text('断线自动重连'),
              trailing: Switch(
                semanticLabel: '断线自动重连',
                value: autoReconnect,
                onChanged: onAutoReconnectChanged,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
        ],
      ),
    );
  }

  Widget _buildDeviceAndTrustCard(BuildContext context) {
    final cs = context.colorScheme;
    final onlinePubkeys = !isAndroid
        ? discoveredReceivers.map((r) => r.pubkeyB64).toSet()
        : const <String>{};
    final effectivePolicy = multiDevicePolicy == 'preempt_trusted'
        ? 'preempt_trusted'
        : 'reject_busy';
    final fallbackName = snapshot.localDeviceName.isNotEmpty
        ? snapshot.localDeviceName
        : '默认设备名称';

    return SectionCard(
      info: const Info(label: '设备与信任', glyph: DriftlessGlyphs.shieldLock),
      actions: [
        if (trustedPeers.isNotEmpty)
          DriftlessChip(
            label: '${trustedPeers.length} 台',
            tone: ChipTone.neutral,
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.lg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppSpacing.sm,
              children: [
                Text('本机显示名称', style: context.listTitleStyle),
                Row(
                  spacing: AppSpacing.sm,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: deviceNameController,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => onSaveDeviceName(),
                        inputFormatters: [LengthLimitingTextInputFormatter(40)],
                        style: AppTextStyle.body
                            .of(context, emphasized: true)
                            .copyWith(color: cs.onSurface),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: true,
                          fillColor: SurfaceLevel.inset.colorOf(cs),
                          border: const AppInputBorder(
                            borderSide: BorderSide.none,
                            borderRadius: AppRadius.md,
                          ),
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: isAndroid ? 11 : 9,
                          ),
                          hintText: fallbackName,
                          hintStyle: AppTextStyle.subheadline
                              .of(context)
                              .copyWith(
                                fontWeight: FontWeight.w400,
                                color: cs.onSurfaceVariant.opacity60,
                              ),
                        ),
                      ),
                    ),
                    ElasticPress(
                      maxGrowth: 4,
                      child: PressSurface(
                        fill: cs.primaryContainer,
                        shape: AppShape.md,
                        inkColor: cs.onPrimaryContainer,
                        minimum: BoxConstraints(
                          minWidth: 64,
                          minHeight: isAndroid ? 44 : 40,
                        ),
                        onPressed: onSaveDeviceName,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.lg,
                          vertical: AppSpacing.sm,
                        ),
                        child: Center(
                          child: Text(
                            '保存',
                            maxLines: 1,
                            style: AppTextStyle.footnote
                                .of(context, emphasized: true)
                                .copyWith(color: cs.onPrimaryContainer),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (isAndroid) ...[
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
                spacing: AppSpacing.sm,
                children: [
                  Text('接收端被占用时', style: context.listTitleStyle),
                  DriftlessSegmentedControl<String>(
                    segments: _settingsMultiDeviceSegments,
                    value: effectivePolicy,
                    onChanged: onMultiDevicePolicyChanged,
                  ),
                ],
              ),
            ),
          ],
          const CardRowDivider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              AppSpacing.xs,
            ),
            child: Text(
              '已信任设备',
              style: AppTextStyle.caption1
                  .of(context, emphasized: true)
                  .copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          if (trustedPeers.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xs,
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
            for (var i = 0; i < trustedPeers.length; i++) ...[
              if (i > 0) const CardRowDivider(),
              _SettingsTrustedPeerRow(
                peer: trustedPeers[i],
                showPreferredToggle: !isAndroid,
                isPreferred:
                    preferredPeerPubkey != null &&
                    preferredPeerPubkey == trustedPeers[i].pubkeyB64,
                isOnline: onlinePubkeys.contains(trustedPeers[i].pubkeyB64),
                minTarget: _minTarget,
                onTogglePreferred: () => onTogglePreferredPeer(trustedPeers[i]),
                onRevoke: () => onRevokeTrustedPeer(trustedPeers[i]),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
      ),
    );
  }

  Widget _buildAudioTransportCard(BuildContext context) {
    final cs = context.colorScheme;
    final locked = _isRunning || busy;

    if (isAndroid) {
      final orderedIps = DriftlessFormat.orderLocalIps(localIps);
      return SectionCard(
        info: const Info(label: '音频与传输', glyph: DriftlessGlyphs.sliders),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            ListRow(
              title: const Text('监听端口'),
              subtitle: locked ? const Text('接收中不可修改') : null,
              trailing: SizedBox(
                width: 96,
                child: TextField(
                  controller: receiverPortController,
                  enabled: !locked,
                  textAlign: TextAlign.right,
                  keyboardType: TextInputType.number,
                  onChanged: onReceiverPortChanged,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(5),
                  ],
                  style: DriftlessFormat.tabular(
                    AppTextStyle.body
                        .of(context, emphasized: true)
                        .copyWith(
                          color: locked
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
                spacing: AppSpacing.sm,
                children: [
                  Text('默认缓冲档位', style: context.listTitleStyle),
                  DriftlessSegmentedControl<double>(
                    segments: DriftlessFormat.bufferSegments,
                    value: DriftlessFormat.nearestBufferPreset(targetBufferMs),
                    onChanged: (ms) {
                      onBufferPresetChanged(ms);
                      if (_isRunning) {
                        BannerHost.maybeOf(context)?.show(
                          '目标缓冲已切换至 ${ms.toInt()} ms',
                          level: BannerLevel.info,
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
            const CardRowDivider(),
            ListRow(
              title: const Text('自适应抗抖动'),
              trailing: Switch(
                semanticLabel: '自适应抗抖动',
                value: adaptiveJitterEnabled,
                onChanged: onAdaptiveJitterChanged,
              ),
            ),
            const CardRowDivider(),
            ListRow(
              title: const Text('AAudio 独占'),
              subtitle: locked ? const Text('接收中不可修改') : null,
              trailing: Switch(
                semanticLabel: 'AAudio 独占',
                value: receiverTryExclusive,
                onChanged: locked ? null : onTryExclusiveChanged,
              ),
            ),
            const CardRowDivider(),
            ListRow(
              title: const Text('断开耳机时自动停止'),
              trailing: Switch(
                semanticLabel: '断开耳机时自动停止',
                value: pauseOnNoisy,
                onChanged: onPauseOnNoisyChanged,
              ),
            ),
            const CardRowDivider(),
            ListRow(
              title: const Text('局域网 IP'),
              subtitle: orderedIps.isEmpty
                  ? const Text('未检测到局域网')
                  : Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.xs),
                      child: Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.sm,
                        children: [
                          for (final ip in orderedIps)
                            DriftlessChip(
                              label: ip,
                              tone: ChipTone.neutral,
                              tapTarget: Size(_minTarget, _minTarget),
                              onPressed: () {
                                final payload = _receiverDisplayPort == '19480'
                                    ? ip
                                    : '$ip:$_receiverDisplayPort';
                                DriftlessFormat.copyText(context, payload);
                              },
                            ),
                        ],
                      ),
                    ),
              trailing: IconButton(
                tooltip: '刷新本机 IP',
                onPressed: onRefreshIps,
                iconSize: 18,
                style: ButtonStyle.from(
                  foregroundColor: cs.onSurfaceVariant,
                  minimumSize: Size.square(_minTarget),
                ),
                icon: const GlyphIcon(DriftlessGlyphs.refresh, size: 18),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      );
    }

    // Windows Sender Audio & Transport settings
    final effectiveSelectedId =
        endpoints.any((e) => e.deviceId == selectedDeviceId)
        ? selectedDeviceId
        : (endpoints.isNotEmpty ? endpoints.first.deviceId : null);
    final lockedHint = snapshot.state == 'Reconnecting'
        ? '重连中不可修改'
        : '推流中不可修改';

    return SectionCard(
      info: const Info(label: '音频与传输', glyph: DriftlessGlyphs.sliders),
      actions: [
        if (locked)
          Center(
            child: Text(
              lockedHint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: cs.onSurfaceVariant),
            ),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.lg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppSpacing.sm,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('采集音源', style: context.listTitleStyle),
                    ),
                    if (captureMode == 'endpoint_loopback')
                      IconButton(
                        tooltip: '刷新播放设备',
                        onPressed: locked || loadingEndpoints
                            ? null
                            : onRefreshEndpoints,
                        iconSize: 18,
                        style: ButtonStyle.from(
                          foregroundColor: cs.onSurfaceVariant,
                          minimumSize: Size.square(_minTarget),
                        ),
                        icon: loadingEndpoints
                            ? const ActivityIndicator(size: 16)
                            : const GlyphIcon(
                                DriftlessGlyphs.refresh,
                                size: 18,
                              ),
                      ),
                  ],
                ),
                DriftlessSegmentedControl<String>(
                  segments: _settingsCaptureModeSegments,
                  value: captureMode,
                  enabled: !locked,
                  onChanged: onCaptureModeChanged,
                ),
                if (captureMode == 'endpoint_loopback') ...[
                  const SizedBox(height: AppSpacing.xs),
                  if (endpoints.isEmpty)
                    Text(
                      loadingEndpoints ? '正在枚举播放设备…' : '未找到可用播放设备',
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: cs.onSurfaceVariant),
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AppSpacing.sm,
                      children: [
                        for (final ep in endpoints)
                          _SettingsEndpointTile(
                            endpoint: ep,
                            selected: ep.deviceId == effectiveSelectedId,
                            locked: locked,
                            onPressed: locked
                                ? null
                                : () => onDeviceChanged(ep.deviceId),
                          ),
                      ],
                    ),
                ],
              ],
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
              spacing: AppSpacing.sm,
              children: [
                Text('传输格式', style: context.listTitleStyle),
                DriftlessSegmentedControl<String>(
                  segments: _settingsFormatSegments,
                  value: sampleFormat,
                  enabled: !locked,
                  onChanged: onSampleFormatChanged,
                ),
              ],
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
              spacing: AppSpacing.sm,
              children: [
                Row(
                  spacing: AppSpacing.sm,
                  children: [
                    Flexible(
                      child: Text('抗丢包冗余', style: context.listTitleStyle),
                    ),
                    if (_isStreaming && snapshot.redundancyActive)
                      const DriftlessChip(label: '生效中', tone: ChipTone.accent),
                  ],
                ),
                DriftlessSegmentedControl<String>(
                  segments: _settingsRedundancySegments,
                  value: redundancyMode,
                  enabled: !locked,
                  onChanged: onRedundancyModeChanged,
                ),
              ],
            ),
          ),
          const CardRowDivider(),
          ListRow(
            title: const Text('推流时自动静音本机'),
            subtitle: captureMode == 'process_loopback'
                ? null
                : const Text('仅系统内录生效'),
            trailing: Switch(
              semanticLabel: '推流时自动静音本机',
              value: muteLocalOnStream,
              onChanged: onMuteLocalOnStreamChanged,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
      ),
    );
  }

  Widget _buildDesktopTrayCard(BuildContext context) {
    return SectionCard(
      info: const Info(label: '桌面与托盘', glyph: DriftlessGlyphs.desktopTray),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ListRow(
            title: const Text('关闭窗口最小化到托盘'),
            trailing: Switch(
              semanticLabel: '关闭窗口最小化到托盘',
              value: closeToTray,
              onChanged: onCloseToTrayChanged,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
      ),
    );
  }

  Widget _buildAppearanceAndToolsCard(BuildContext context) {
    return SectionCard(
      info: const Info(label: '外观与工具', glyph: DriftlessGlyphs.appearance),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _SettingsNavRow(
            glyph: DriftlessGlyphs.appearance,
            title: '外观与主题',
            subtitle: appearanceSummary,
            minHeight: isAndroid ? 48 : 44,
            onPressed: onOpenAppearance,
          ),
          const CardRowDivider(),
          _SettingsNavRow(
            glyph: DriftlessGlyphs.diagnostics,
            title: '网络与硬件诊断',
            minHeight: isAndroid ? 48 : 44,
            onPressed: onOpenDiagnostics,
          ),
          const CardRowDivider(),
          _SettingsNavRow(
            glyph: DriftlessGlyphs.waveform,
            title: '关于',
            subtitle: aboutSummary,
            minHeight: isAndroid ? 48 : 44,
            onPressed: onOpenAbout,
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
      ),
    );
  }
}

class _SettingsNavRow extends StatelessWidget {
  const _SettingsNavRow({
    required this.glyph,
    required this.title,
    this.subtitle,
    required this.minHeight,
    required this.onPressed,
  });

  final Glyph glyph;
  final String title;
  final String? subtitle;
  final double minHeight;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs / 2,
      ),
      child: PressSurface(
        fill: Colors.transparent,
        shape: AppShape.md,
        minimum: BoxConstraints(minHeight: minHeight),
        onPressed: onPressed,
        child: ListRow(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          leading: DecoratedBox(
            decoration: ShapeDecoration(
              color: SurfaceLevel.block.colorOf(cs),
              shape: AppShape.md,
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: GlyphIcon(glyph, size: 18, color: cs.primary),
            ),
          ),
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: subtitle == null
              ? null
              : Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: GlyphIcon(
            Glyphs.chevronForward,
            size: 18,
            color: cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _SettingsTrustedPeerRow extends StatelessWidget {
  const _SettingsTrustedPeerRow({
    required this.peer,
    required this.showPreferredToggle,
    required this.isPreferred,
    required this.isOnline,
    required this.minTarget,
    required this.onTogglePreferred,
    required this.onRevoke,
  });

  final FfiTrustedPeer peer;
  final bool showPreferredToggle;
  final bool isPreferred;
  final bool isOnline;
  final double minTarget;
  final VoidCallback onTogglePreferred;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final displayName = peer.name.isNotEmpty ? peer.name : '已信任设备';
    final tapTarget = Size(minTarget, minTarget);

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        spacing: AppSpacing.sm,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                Row(
                  spacing: AppSpacing.xs + 2,
                  children: [
                    if (isOnline)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: cs.success,
                          shape: BoxShape.circle,
                        ),
                        child: const SizedBox.square(dimension: 6),
                      ),
                    Flexible(
                      child: Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.listTitleStyle,
                      ),
                    ),
                  ],
                ),
                Text(
                  isOnline ? '${peer.fingerprint} · 在线' : peer.fingerprint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DriftlessFormat.mono(
                    AppTextStyle.caption1
                        .of(context)
                        .copyWith(
                          color: isOnline ? cs.success : cs.onSurfaceVariant,
                        ),
                  ),
                ),
              ],
            ),
          ),
          if (showPreferredToggle)
            Semantics(
              button: true,
              selected: isPreferred,
              label: isPreferred ? '取消默认设备' : '设为默认设备',
              child: DriftlessChip(
                label: isPreferred ? '默认' : '设为默认',
                glyph: DriftlessGlyphs.star,
                glyphFilled: isPreferred,
                tone: isPreferred ? ChipTone.accent : ChipTone.neutral,
                tapTarget: tapTarget,
                onPressed: onTogglePreferred,
              ),
            ),
          DriftlessChip(
            label: '移除',
            tone: ChipTone.error,
            tapTarget: tapTarget,
            onPressed: onRevoke,
          ),
        ],
      ),
    );
  }
}

class _SettingsEndpointTile extends StatelessWidget {
  const _SettingsEndpointTile({
    required this.endpoint,
    required this.selected,
    required this.locked,
    required this.onPressed,
  });

  final FfiAudioEndpoint endpoint;
  final bool selected;
  final bool locked;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final Color fill;
    final Color fg;
    final Color sub;
    final Color checkColor;

    if (locked) {
      fill = selected
          ? SurfaceLevel.inset.colorOf(cs)
          : SurfaceLevel.block.colorOf(cs);
      fg = selected ? cs.onSurfaceVariant : cs.onSurfaceVariant.opacity60;
      sub = cs.onSurfaceVariant.opacity60;
      checkColor = cs.onSurfaceVariant;
    } else {
      fill = selected ? cs.primaryContainer : SurfaceLevel.block.colorOf(cs);
      fg = selected ? cs.onPrimaryContainer : cs.onSurface;
      sub = selected ? cs.onPrimaryContainer.opacity80 : cs.onSurfaceVariant;
      checkColor = cs.primary;
    }

    return PressSurface(
      fill: fill,
      shape: AppShape.md,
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
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${endpoint.name}${endpoint.isDefault ? ' (默认)' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.subheadline
                      .of(context, emphasized: selected)
                      .copyWith(color: fg),
                ),
                Text(
                  '${DriftlessFormat.sampleRate(endpoint.sampleRate)} · ${endpoint.channels} ch',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DriftlessFormat.tabular(
                    AppTextStyle.caption1.of(context).copyWith(color: sub),
                  ),
                ),
              ],
            ),
          ),
          if (selected) GlyphIcon(Glyphs.check, size: 18, color: checkColor),
        ],
      ),
    );
  }
}
