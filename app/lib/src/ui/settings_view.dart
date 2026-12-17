import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rust/api.dart';
import '../settings_store.dart';
import 'format.dart';
import 'glyphs.dart';
import 'widgets.dart';

const _settingsDefaultRoleSegments = <(String, String)>[
  ('', '跟随设备'),
  ('send', '发送'),
  ('receive', '接收'),
];

const _settingsMultiDeviceSegments = <(String, String)>[
  ('reject_busy', '拒绝新连接'),
  ('preempt_trusted', '信任设备接管'),
];

const _settingsWindowsCaptureModeSegments = <(String, String)>[
  ('process_loopback', '系统内录'),
  ('endpoint_loopback', '声卡端点'),
  ('test_tone', '测试音'),
];

const _settingsAndroidCaptureModeSegments = <(String, String)>[
  ('android_playback', '本机声音'),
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

/// Unified Settings page shared by Windows and Android:
/// 1) 常规与启动 (launch, tray, default role, auto-enter, reconnect)
/// 2) 本机与设备 (local device name + 已信任设备管理 sub-page entry)
/// 3) 发送设置 / 接收设置 (active role ordered first)
/// 4) 底部统一导航卡 (外观与主题、网络与硬件诊断、关于与更新)
class SettingsView extends StatelessWidget {
  const SettingsView({
    super.key,
    required this.isAndroid,
    required this.snapshot,
    required this.busy,
    required this.isReceiverRunning,
    required this.isSenderRunning,
    this.activeRole,
    this.defaultRole = '',
    required this.autoEnterRole,
    required this.autoReconnect,
    required this.muteLocalOnStream,
    required this.closeToTray,
    required this.launchAtStartup,
    required this.pauseOnNoisy,
    required this.multiDevicePolicy,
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
    this.stopOnAudioDeviceEnabled = false,
    this.stopOnAudioDeviceMode = 'any',
    this.stopOnAudioDevices = const [],
    required this.appearanceSummary,
    this.onDefaultRoleChanged,
    required this.onAutoEnterRoleChanged,
    required this.onAutoReconnectChanged,
    required this.onMuteLocalOnStreamChanged,
    this.onOpenAutoStopSettings,
    required this.onCloseToTrayChanged,
    required this.onLaunchAtStartupChanged,
    required this.onPauseOnNoisyChanged,
    required this.onMultiDevicePolicyChanged,
    required this.onSaveDeviceName,
    this.onOpenTrustedPeers,
    required this.onReceiverPortChanged,
    required this.onBufferPresetChanged,
    required this.onAdaptiveJitterChanged,
    required this.onTryExclusiveChanged,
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
  final bool busy;
  final bool isReceiverRunning;
  final bool isSenderRunning;

  /// Current active Dashboard role (`'send'` or `'receive'`), used to place the
  /// corresponding role settings card first. Defaults to platform default.
  final String? activeRole;

  // Automation & multi-device settings
  final String defaultRole;
  final bool autoEnterRole;
  final bool autoReconnect;
  final bool muteLocalOnStream;
  final bool closeToTray;
  final bool launchAtStartup;
  final bool pauseOnNoisy;
  final String multiDevicePolicy;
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
  final bool stopOnAudioDeviceEnabled;
  final String stopOnAudioDeviceMode;
  final List<FfiStoredAudioDevice> stopOnAudioDevices;

  // Appearance sub-page summary
  final String appearanceSummary;

  // Callbacks
  final ValueChanged<String>? onDefaultRoleChanged;
  final ValueChanged<bool> onAutoEnterRoleChanged;
  final ValueChanged<bool> onAutoReconnectChanged;
  final ValueChanged<bool> onMuteLocalOnStreamChanged;
  final VoidCallback? onOpenAutoStopSettings;
  final ValueChanged<bool> onCloseToTrayChanged;
  final ValueChanged<bool> onLaunchAtStartupChanged;
  final ValueChanged<bool> onPauseOnNoisyChanged;
  final ValueChanged<String> onMultiDevicePolicyChanged;
  final VoidCallback onSaveDeviceName;
  final VoidCallback? onOpenTrustedPeers;
  final ValueChanged<String> onReceiverPortChanged;
  final ValueChanged<double> onBufferPresetChanged;
  final ValueChanged<bool> onAdaptiveJitterChanged;
  final ValueChanged<bool> onTryExclusiveChanged;
  final ValueChanged<String> onCaptureModeChanged;
  final ValueChanged<String?> onDeviceChanged;
  final VoidCallback onRefreshEndpoints;
  final ValueChanged<String> onSampleFormatChanged;
  final ValueChanged<String> onRedundancyModeChanged;
  final VoidCallback onOpenAppearance;
  final VoidCallback onOpenDiagnostics;
  final String aboutSummary;
  final VoidCallback onOpenAbout;

  bool get _senderLocked => isSenderRunning || busy;

  bool get _receiverLocked => isReceiverRunning || busy;

  bool get _isStreaming =>
      snapshot.state == 'Sending' || snapshot.state == 'ReceivingStreaming';

  String get _resolvedActiveRole {
    if (activeRole == 'send' || activeRole == 'receive') return activeRole!;
    return isAndroid ? 'receive' : 'send';
  }

  String get _effectiveCaptureMode {
    if (isAndroid) {
      return captureMode == 'test_tone' ? 'test_tone' : 'android_playback';
    }
    return captureMode == 'endpoint_loopback' || captureMode == 'test_tone'
        ? captureMode
        : 'process_loopback';
  }

  String _captureModeDescription(String mode) => switch (mode) {
    'android_playback' => '采集本机正在播放的声音，开始时需同意录屏授权（仅采集音频）',
    'process_loopback' => '仅采集其他程序的声音，支持发送时静音本机',
    'endpoint_loopback' => '采集所选播放设备的全部声音输出',
    'test_tone' => '发送内置测试音，用于排查连接与播放',
    _ => isAndroid
        ? '采集本机正在播放的声音，开始时需同意录屏授权（仅采集音频）'
        : '仅采集其他程序的声音，支持发送时静音本机',
  };

  double get _minTarget => isAndroid ? 44.0 : 36.0;

  @override
  Widget build(BuildContext context) {
    final isMobile = ViewScope.isMobileOf(context);
    final senderCard = _buildSenderCard(context);
    final receiverCard = _buildReceiverCard(context);
    final receiveFirst = _resolvedActiveRole == 'receive';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: isMobile ? AppSpacing.md : AppSpacing.lg,
      children: [
        _buildGeneralAndStartupCard(context),
        _buildLocalAndDevicesCard(context),
        if (receiveFirst) ...[receiverCard, senderCard] else ...[
          senderCard,
          receiverCard,
        ],
        _buildUtilityNavCard(context),
      ],
    );
  }

  Widget _buildGeneralAndStartupCard(BuildContext context) {
    final normalizedRole = SettingsStore.normalizeDefaultRole(defaultRole);
    final resolvedRole = SettingsStore.resolveRole(
      normalizedRole,
      isAndroid: isAndroid,
    );
    final canAutoEnter = SettingsStore.canAutoEnter(
      isAndroid: isAndroid,
      defaultRole: normalizedRole,
    );
    final autoEnterSubtitle = !canAutoEnter
        ? 'Android 发送每次需要系统授权，不会自动开始'
        : (resolvedRole == 'receive' ? '启动后自动开始接收' : '启动后自动连接已信任设备');

    return SectionCard(
      info: const Info(label: '常规与启动', glyph: DriftlessGlyphs.link),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ListRow(
            title: const Text('开机自动启动'),
            subtitle: const Text('系统启动后自动运行 Driftless'),
            trailing: Switch(
              semanticLabel: '开机自动启动',
              value: launchAtStartup,
              onChanged: onLaunchAtStartupChanged,
            ),
          ),
          if (!isAndroid) ...[
            const CardRowDivider(),
            ListRow(
              title: const Text('关闭窗口最小化到托盘'),
              subtitle: const Text('点击关闭按钮时保持后台运行，而不是退出'),
              trailing: Switch(
                semanticLabel: '关闭窗口最小化到托盘',
                value: closeToTray,
                onChanged: onCloseToTrayChanged,
              ),
            ),
          ],
          const CardRowDivider(),
          SettingControlRow(
            label: Text('默认角色', style: context.listTitleStyle),
            description: '启动时使用的角色；跟随设备：Windows 为发送，Android 为接收',
            controlWidth: 360,
            control: DriftlessSegmentedControl<String>(
              segments: _settingsDefaultRoleSegments,
              value: normalizedRole,
              onChanged: onDefaultRoleChanged ?? (_) {},
            ),
          ),
          const CardRowDivider(),
          ListRow(
            title: const Text('启动时自动进入'),
            subtitle: Text(autoEnterSubtitle),
            trailing: Switch(
              semanticLabel: '启动时自动进入',
              value: canAutoEnter && autoEnterRole,
              onChanged: canAutoEnter ? onAutoEnterRoleChanged : null,
            ),
          ),
          const CardRowDivider(),
          ListRow(
            title: const Text('断线自动重连'),
            subtitle: const Text('连接意外中断后自动重新连接'),
            trailing: Switch(
              semanticLabel: '断线自动重连',
              value: autoReconnect,
              onChanged: onAutoReconnectChanged,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocalAndDevicesCard(BuildContext context) {
    final cs = context.colorScheme;
    final onlinePubkeys = discoveredReceivers.map((r) => r.pubkeyB64).toSet();
    final onlineCount = trustedPeers
        .where((p) => onlinePubkeys.contains(p.pubkeyB64))
        .length;
    final fallbackName = snapshot.localDeviceName.isNotEmpty
        ? snapshot.localDeviceName
        : '默认设备名称';
    final rowMinHeight = isAndroid ? 48.0 : 44.0;
    final trustedSubtitle = trustedPeers.isEmpty
        ? '暂无已信任设备'
        : '${trustedPeers.length} 台 · 在线 $onlineCount 台';

    return SectionCard(
      info: const Info(label: '本机与设备', glyph: DriftlessGlyphs.shieldLock),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SettingControlRow(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            label: Text('本机名称', style: context.listTitleStyle),
            description: '附近设备看到的本机名称，留空则使用系统默认名称',
            controlWidth: 360,
            control: Row(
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
          ),
          const CardRowDivider(),
          DriftlessNavRow(
            title: '已信任设备管理',
            subtitle: trustedSubtitle,
            trailing: trustedPeers.isEmpty
                ? null
                : DriftlessChip(
                    label: '${trustedPeers.length} 台',
                    tone: ChipTone.neutral,
                  ),
            minHeight: rowMinHeight,
            onPressed: onOpenTrustedPeers,
          ),
        ],
      ),
    );
  }

  Widget _buildSenderCard(BuildContext context) {
    final cs = context.colorScheme;
    final locked = _senderLocked;
    final effectiveCaptureMode = _effectiveCaptureMode;
    final muteSupported = effectiveCaptureMode == 'process_loopback';
    final effectiveSelectedId =
        endpoints.any((e) => e.deviceId == selectedDeviceId)
        ? selectedDeviceId
        : (endpoints.isNotEmpty ? endpoints.first.deviceId : null);
    final lockedHint = snapshot.state == 'Reconnecting'
        ? '重连中不可修改'
        : '发送中不可修改';

    return SectionCard(
      info: const Info(label: '发送设置', glyph: DriftlessGlyphs.waveform),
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
          SettingControlRow(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            label: Text('采集音源', style: context.listTitleStyle),
            description: _captureModeDescription(effectiveCaptureMode),
            controlWidth: 360,
            control: DriftlessSegmentedControl<String>(
              segments: isAndroid
                  ? _settingsAndroidCaptureModeSegments
                  : _settingsWindowsCaptureModeSegments,
              value: effectiveCaptureMode,
              enabled: !locked,
              onChanged: onCaptureModeChanged,
            ),
          ),
          if (!isAndroid && effectiveCaptureMode == 'endpoint_loopback')
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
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
                        child: Text(
                          '播放设备',
                          style: AppTextStyle.caption1
                              .of(context, emphasized: true)
                              .copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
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
                  if (endpoints.isEmpty)
                    Text(
                      loadingEndpoints ? '正在查找播放设备…' : '未找到可用播放设备',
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
              ),
            ),
          const CardRowDivider(),
          SettingControlRow(
            label: Text('传输格式', style: context.listTitleStyle),
            description: '位深越高音质余量越大，占用带宽也越高，一般保持默认即可',
            controlWidth: 360,
            control: DriftlessSegmentedControl<String>(
              segments: _settingsFormatSegments,
              value: sampleFormat,
              enabled: !locked,
              onChanged: onSampleFormatChanged,
            ),
          ),
          const CardRowDivider(),
          SettingControlRow(
            label: Row(
              spacing: AppSpacing.sm,
              children: [
                Flexible(
                  child: Text('抗丢包冗余', style: context.listTitleStyle),
                ),
                if (_isStreaming && snapshot.redundancyActive)
                  const DriftlessChip(label: '生效中', tone: ChipTone.accent),
              ],
            ),
            description: '丢包时用冗余数据补齐声音，会略增带宽；自动：仅在网络不稳时启用',
            controlWidth: 360,
            control: DriftlessSegmentedControl<String>(
              segments: _settingsRedundancySegments,
              value: redundancyMode,
              enabled: !locked,
              onChanged: onRedundancyModeChanged,
            ),
          ),
          if (!isAndroid) ...[
            const CardRowDivider(),
            ListRow(
              title: const Text('发送时自动静音本机'),
              subtitle: Text(
                muteSupported
                    ? '发送期间本机不出声，对方正常接收'
                    : '仅在「系统内录」模式下生效',
              ),
              trailing: Switch(
                semanticLabel: '发送时自动静音本机',
                value: muteSupported && muteLocalOnStream,
                onChanged: muteSupported ? onMuteLocalOnStreamChanged : null,
              ),
            ),
            const CardRowDivider(),
            _buildAutoStopNavRow(context),
          ],
        ],
      ),
    );
  }

  Widget _buildAutoStopNavRow(BuildContext context) {
    final count = stopOnAudioDevices.length;
    final modeLabel = stopOnAudioDeviceMode == 'default_only'
        ? '仅切为默认'
        : '上线或切换默认';

    final String deviceSummary;
    if (count > 0) {
      final first = stopOnAudioDevices.first.name.trim().isNotEmpty
          ? stopOnAudioDevices.first.name.trim()
          : stopOnAudioDevices.first.deviceId;
      deviceSummary = count == 1 ? first : '$first 等 $count 台';
    } else {
      deviceSummary = '';
    }

    final String subtitle;
    final Widget? trailing;
    if (stopOnAudioDeviceEnabled && count > 0) {
      subtitle = '已开启 · $deviceSummary · $modeLabel';
      trailing = const DriftlessChip(label: '已开启', tone: ChipTone.accent);
    } else if (stopOnAudioDeviceEnabled) {
      subtitle = '已开启 · 尚未选择目标设备';
      trailing = const DriftlessChip(label: '待选设备', tone: ChipTone.warning);
    } else if (count > 0) {
      final muteActive =
          muteLocalOnStream && _effectiveCaptureMode == 'process_loopback';
      subtitle = muteActive
          ? '已暂停 · 已选 $count 台（本机已静音）'
          : '已暂停 · 可同时出声 · 已选 $count 台';
      trailing = null;
    } else {
      subtitle = '未配置 · 点击选择耳机或播放设备';
      trailing = null;
    }

    return DriftlessNavRow(
      title: '连入耳机时自动断开',
      subtitle: subtitle,
      trailing: trailing,
      minHeight: isAndroid ? 48.0 : 44.0,
      onPressed: onOpenAutoStopSettings,
    );
  }

  Widget _buildReceiverCard(BuildContext context) {
    final cs = context.colorScheme;
    final locked = _receiverLocked;
    final effectivePolicy = multiDevicePolicy == 'preempt_trusted'
        ? 'preempt_trusted'
        : 'reject_busy';

    return SectionCard(
      info: const Info(label: '接收设置', glyph: DriftlessGlyphs.sliders),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: receiverPortController,
            builder: (context, value, _) {
              final portError = locked
                  ? null
                  : SettingsStore.validateReceiverPort(value.text);
              return ListRow(
                title: const Text('监听端口'),
                subtitle: locked
                    ? const Text('接收中不可修改')
                    : (portError != null
                          ? Text(
                              portError,
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(color: cs.error),
                            )
                          : const Text('对方连接本机时使用的端口，默认 19480')),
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
                        borderRadius: AppRadius.md,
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
          SettingControlRow(
            label: Text('目标缓冲', style: context.listTitleStyle),
            description: '缓冲越大越抗网络抖动，接收中修改会实时生效',
            controlWidth: 360,
            control: DriftlessSegmentedControl<double>(
              segments: DriftlessFormat.bufferSegments,
              value: DriftlessFormat.nearestBufferPreset(targetBufferMs),
              onChanged: (ms) {
                onBufferPresetChanged(ms);
                if (isReceiverRunning) {
                  BannerHost.maybeOf(context)?.show(
                    '目标缓冲已切换至 ${ms.toInt()} ms',
                    level: BannerLevel.info,
                  );
                }
              },
            ),
          ),
          const CardRowDivider(),
          ListRow(
            title: const Text('自适应抗抖动'),
            subtitle: const Text('根据网络抖动自动调整缓冲大小'),
            trailing: Switch(
              semanticLabel: '自适应抗抖动',
              value: adaptiveJitterEnabled,
              onChanged: onAdaptiveJitterChanged,
            ),
          ),
          const CardRowDivider(),
          SettingControlRow(
            label: Text('接收端被占用时', style: context.listTitleStyle),
            description: '已有设备连接时：拒绝新连接，或让已信任设备接管',
            controlWidth: 360,
            control: DriftlessSegmentedControl<String>(
              segments: _settingsMultiDeviceSegments,
              value: effectivePolicy,
              onChanged: onMultiDevicePolicyChanged,
            ),
          ),
          if (isAndroid) ...[
            const CardRowDivider(),
            ListRow(
              title: const Text('AAudio 独占'),
              subtitle: Text(
                locked ? '接收中不可修改' : '独占音频设备以降低延迟，部分设备可能不支持',
              ),
              trailing: Switch(
                semanticLabel: 'AAudio 独占',
                value: receiverTryExclusive,
                onChanged: locked ? null : onTryExclusiveChanged,
              ),
            ),
            const CardRowDivider(),
            ListRow(
              title: const Text('断开耳机时自动停止'),
              subtitle: const Text('耳机拔出或蓝牙断开时停止接收，避免声音外放'),
              trailing: Switch(
                semanticLabel: '断开耳机时自动停止',
                value: pauseOnNoisy,
                onChanged: onPauseOnNoisyChanged,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildUtilityNavCard(BuildContext context) {
    final rowMinHeight = isAndroid ? 48.0 : 44.0;
    final hasUpdate = aboutSummary.contains('新版本');
    final diagnosticsSubtitle = isAndroid
        ? '延迟构成、硬件探测与 UDP 探针'
        : '延迟构成、防火墙与硬件探测';

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          DriftlessNavRow(
            glyph: DriftlessGlyphs.appearance,
            title: '外观与主题',
            subtitle: appearanceSummary,
            minHeight: rowMinHeight,
            onPressed: onOpenAppearance,
          ),
          const CardRowDivider(),
          DriftlessNavRow(
            glyph: DriftlessGlyphs.diagnostics,
            title: '网络与硬件诊断',
            subtitle: diagnosticsSubtitle,
            minHeight: rowMinHeight,
            onPressed: onOpenDiagnostics,
          ),
          const CardRowDivider(),
          DriftlessNavRow(
            glyph: DriftlessGlyphs.info,
            title: '关于与更新',
            trailing: aboutSummary.isEmpty
                ? null
                : DriftlessChip(
                    label: aboutSummary,
                    tone: hasUpdate ? ChipTone.accent : ChipTone.neutral,
                    showDot: hasUpdate,
                  ),
            minHeight: rowMinHeight,
            onPressed: onOpenAbout,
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
