import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rust/api.dart';
import 'glyphs.dart';
import 'widgets.dart';

/// Upward tray-arrow icon paired with [DriftlessGlyphs.download] for the
/// 发送 / 接收 role segmented control.
const _sendRoleGlyph = Glyph([
  GlyphPolyline([
    GlyphVertex(12.0, 14.5),
    GlyphVertex(12.0, 3.8),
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

/// Returns true whenever the singleton engine has an active session,
/// connection, pairing handshake, probe, or in-flight start/stop transition.
bool isEngineSessionActive(
  FfiEngineSnapshot snapshot, {
  bool busy = false,
  bool cancellingPair = false,
}) {
  if (busy || cancellingPair || snapshot.awaitingPairConfirmation != null) {
    return true;
  }
  final state = snapshot.state.trim().toLowerCase();
  return state.isNotEmpty &&
      state != 'idle' &&
      state != 'stopped' &&
      state != 'error';
}

/// Returns the dashboard app bar title that reflects the active role.
String dashboardRoleAppBarTitle(String role) =>
    role == 'receive' ? '仪表盘 · 接收' : '仪表盘 · 发送';

/// Short plain-language subtitle describing what the selected role does.
String dashboardRoleDescription(String role, {required bool isAndroid}) =>
    switch ((isAndroid, role)) {
      (false, 'receive') => '接收附近设备发来的声音并在此电脑播放',
      (false, _) => '将此电脑的声音发送到附近设备',
      (true, 'send') => '将此设备的声音发送到附近电脑',
      (true, _) => '接收附近设备发来的声音并在此设备播放',
    };

/// Short plain-language lock hint shown whenever the role switch is disabled.
String dashboardRoleLockHint(
  FfiEngineSnapshot snapshot, {
  required String role,
  bool busy = false,
  bool cancellingPair = false,
}) {
  if (snapshot.state == 'UdpProbeReceiving') {
    return 'UDP 探针运行中 · 请先停止探针再切换';
  }
  if (snapshot.awaitingPairConfirmation != null) {
    return '等待配对确认 · 请先取消再切换';
  }
  return switch (snapshot.state) {
    'ReceivingStreaming' => '接收运行中 · 请先停止当前连接再切换',
    'ReceivingWaiting' => '等待连接中 · 请先停止当前连接再切换',
    'Sending' => '发送运行中 · 请先停止当前连接再切换',
    'Reconnecting' => '重连中 · 请先停止当前连接再切换',
    _ => (busy || cancellingPair)
        ? '${role == 'receive' ? '接收' : '发送'}切换中 · 请先停止当前连接再切换'
        : '请先停止当前连接再切换',
  };
}

/// Compact top-of-dashboard 发送 / 接收 role switch styled consistently with
/// the dashboard's pill segmented controls.
///
/// Automatically locks with a clear running-role indicator and plain-language
/// hint whenever the singleton engine has an active session or probe.
class DashboardRoleBar extends StatelessWidget {
  const DashboardRoleBar({
    super.key,
    required this.role,
    required this.isAndroid,
    required this.snapshot,
    required this.onRoleChanged,
    this.busy = false,
    this.cancellingPair = false,
  });

  final String role;
  final bool isAndroid;
  final FfiEngineSnapshot snapshot;
  final ValueChanged<String> onRoleChanged;
  final bool busy;
  final bool cancellingPair;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final isMobile = ViewScope.isMobileOf(context);
    final minSegmentHeight = (isAndroid || isMobile) ? 44.0 : 36.0;
    final locked = isEngineSessionActive(
      snapshot,
      busy: busy,
      cancellingPair: cancellingPair,
    );
    final activeRole = role == 'receive' ? 'receive' : 'send';
    final isWaitingTone =
        locked &&
        (snapshot.awaitingPairConfirmation != null ||
            snapshot.state == 'Reconnecting' ||
            snapshot.state == 'ReceivingWaiting' ||
            snapshot.state == 'UdpProbeReceiving');
    final isRunningSession =
        locked &&
        snapshot.state != 'UdpProbeReceiving' &&
        (snapshot.state == 'Sending' ||
            snapshot.state == 'Reconnecting' ||
            snapshot.state == 'ReceivingWaiting' ||
            snapshot.state == 'ReceivingStreaming' ||
            snapshot.awaitingPairConfirmation != null);

    final trackColor = SurfaceLevel.inset.colorOf(cs);
    final roleSwitch = DecoratedBox(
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
            _RoleSegment(
              glyph: _sendRoleGlyph,
              label: '发送',
              semanticLabel: activeRole == 'send'
                  ? (locked ? '当前角色：发送，运行中已锁定' : '当前角色：发送')
                  : (locked ? '发送角色已锁定，请先停止当前连接再切换' : '切换为发送角色'),
              active: activeRole == 'send',
              locked: locked,
              showRunningDot: isRunningSession && activeRole == 'send',
              waitingTone: isWaitingTone,
              minHeight: minSegmentHeight,
              onPressed: (locked || activeRole == 'send')
                  ? null
                  : () => onRoleChanged('send'),
            ),
            _RoleSegment(
              glyph: DriftlessGlyphs.download,
              label: '接收',
              semanticLabel: activeRole == 'receive'
                  ? (locked ? '当前角色：接收，运行中已锁定' : '当前角色：接收')
                  : (locked ? '接收角色已锁定，请先停止当前连接再切换' : '切换为接收角色'),
              active: activeRole == 'receive',
              locked: locked,
              showRunningDot: isRunningSession && activeRole == 'receive',
              waitingTone: isWaitingTone,
              minHeight: minSegmentHeight,
              onPressed: (locked || activeRole == 'receive')
                  ? null
                  : () => onRoleChanged('receive'),
            ),
          ],
        ),
      ),
    );

    final statusCopy = locked
        ? dashboardRoleLockHint(
            snapshot,
            role: activeRole,
            busy: busy,
            cancellingPair: cancellingPair,
          )
        : dashboardRoleDescription(activeRole, isAndroid: isAndroid);

    final Widget detailWidget;
    if (locked) {
      final dotColor = isWaitingTone ? cs.warning : cs.success;
      detailWidget = DecoratedBox(
        decoration: ShapeDecoration(
          color: isWaitingTone
              ? cs.warningContainer.withValues(alpha: 0.72)
              : SurfaceLevel.block.colorOf(cs),
          shape: AppShape.full,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs + 2,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: AppSpacing.sm,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
                child: const SizedBox.square(dimension: 6),
              ),
              Flexible(
                child: Text(
                  statusCopy,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption1
                      .of(context, emphasized: true)
                      .copyWith(
                        color: isWaitingTone
                            ? cs.onWarningContainer
                            : cs.onSurfaceVariant,
                      ),
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      detailWidget = Text(
        statusCopy,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.footnote
            .of(context)
            .copyWith(color: cs.onSurfaceVariant),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1.0);
        final inline = constraints.maxWidth >= (textScale > 1.15 ? 640 : 540);
        if (inline) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: AppSpacing.md,
            children: [
              roleSwitch,
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: detailWidget,
                ),
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: AppSpacing.sm,
          children: [roleSwitch, detailWidget],
        );
      },
    );
  }
}

class _RoleSegment extends StatelessWidget {
  const _RoleSegment({
    required this.glyph,
    required this.label,
    required this.semanticLabel,
    required this.active,
    required this.locked,
    required this.showRunningDot,
    required this.waitingTone,
    required this.minHeight,
    required this.onPressed,
  });

  final Glyph glyph;
  final String label;
  final String semanticLabel;
  final bool active;
  final bool locked;
  final bool showRunningDot;
  final bool waitingTone;
  final double minHeight;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final fill = active
        ? (waitingTone ? cs.warningContainer : cs.primary)
        : Colors.transparent;
    final fg = active
        ? (waitingTone ? cs.onWarningContainer : cs.onPrimary)
        : (locked ? cs.onSurfaceVariant.opacity60 : cs.onSurface);
    final dotColor = waitingTone ? cs.warning : cs.onPrimary;

    final content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight, minWidth: 64),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: AppSpacing.xs + 2,
        children: [
          GlyphIcon(glyph, size: 14, color: fg),
          Text(
            label,
            maxLines: 1,
            style: AppTextStyle.footnote
                .of(context, emphasized: active || !locked)
                .copyWith(color: fg),
          ),
          if (showRunningDot)
            DecoratedBox(
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
              child: const SizedBox.square(dimension: 6),
            ),
        ],
      ),
    );
    const pad = EdgeInsets.symmetric(horizontal: AppSpacing.md + 2);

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
            inkColor: fg,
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
