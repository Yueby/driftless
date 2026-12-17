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
String dashboardRoleDescription(String role) => switch (role) {
  'receive' => '接收附近设备发来的声音并在本机播放',
  _ => '将本机声音发送到附近设备',
};

/// Short plain-language hint shown in place of the role description while the
/// role switch is temporarily disabled (probe running or start/stop in flight).
String dashboardRoleLockHint(
  FfiEngineSnapshot snapshot, {
  required String role,
  bool busy = false,
  bool cancellingPair = false,
}) {
  if (snapshot.state == 'UdpProbeReceiving') {
    return 'UDP 探针运行中 · 请先停止探针再切换';
  }
  return '${role == 'receive' ? '接收' : '发送'}切换中 · 请稍候';
}

/// Whether role switching must wait: the engine is in an in-flight start/stop
/// transition or the UDP probe owns it. A running session itself does not block
/// switching — it is stopped automatically.
bool isRoleSwitchBlocked(
  FfiEngineSnapshot snapshot, {
  bool busy = false,
  bool cancellingPair = false,
}) => busy || cancellingPair || snapshot.state == 'UdpProbeReceiving';

/// Compact pill-shaped 发送 / 接收 role switcher reusable in both the desktop
/// Dashboard AppBar and the mobile [DashboardRoleBar].
class DashboardRoleSwitch extends StatelessWidget {
  const DashboardRoleSwitch({
    super.key,
    required this.role,
    required this.isAndroid,
    required this.snapshot,
    required this.onRoleChanged,
    this.busy = false,
    this.cancellingPair = false,
    this.compact = false,
  });

  final String role;
  final bool isAndroid;
  final FfiEngineSnapshot snapshot;
  final ValueChanged<String> onRoleChanged;
  final bool busy;
  final bool cancellingPair;

  /// Tighter desktop AppBar sizing when integrated directly inside the top bar.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final isMobile = ViewScope.isMobileOf(context);
    final minSegmentHeight = compact
        ? 34.0
        : ((isAndroid || isMobile) ? 44.0 : 36.0);
    final locked = isEngineSessionActive(
      snapshot,
      busy: busy,
      cancellingPair: cancellingPair,
    );
    final blocked = isRoleSwitchBlocked(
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

    final trackColor = compact
        ? context.raisedSurfaceLevel.colorOf(cs)
        : SurfaceLevel.inset.colorOf(cs);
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
            _RoleSegment(
              glyph: _sendRoleGlyph,
              label: '发送',
              semanticLabel: activeRole == 'send'
                  ? (locked ? '当前角色：发送，运行中' : '当前角色：发送')
                  : (blocked
                        ? '正在处理，请稍候再切换为发送角色'
                        : (locked ? '切换为发送角色，会自动停止当前连接' : '切换为发送角色')),
              active: activeRole == 'send',
              locked: blocked,
              showRunningDot: isRunningSession && activeRole == 'send',
              waitingTone: isWaitingTone,
              minHeight: minSegmentHeight,
              onPressed: (blocked || activeRole == 'send')
                  ? null
                  : () => onRoleChanged('send'),
            ),
            _RoleSegment(
              glyph: DriftlessGlyphs.download,
              label: '接收',
              semanticLabel: activeRole == 'receive'
                  ? (locked ? '当前角色：接收，运行中' : '当前角色：接收')
                  : (blocked
                        ? '正在处理，请稍候再切换为接收角色'
                        : (locked ? '切换为接收角色，会自动停止当前连接并开启接收' : '切换为接收角色')),
              active: activeRole == 'receive',
              locked: blocked,
              showRunningDot: isRunningSession && activeRole == 'receive',
              waitingTone: isWaitingTone,
              minHeight: minSegmentHeight,
              onPressed: (blocked || activeRole == 'receive')
                  ? null
                  : () => onRoleChanged('receive'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact top-of-dashboard 发送 / 接收 role switch paired with its plain-language
/// role description (used on mobile / narrow layouts below the AppBar).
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
    final blocked = isRoleSwitchBlocked(
      snapshot,
      busy: busy,
      cancellingPair: cancellingPair,
    );
    final activeRole = role == 'receive' ? 'receive' : 'send';

    final roleSwitch = DashboardRoleSwitch(
      role: activeRole,
      isAndroid: isAndroid,
      snapshot: snapshot,
      busy: busy,
      cancellingPair: cancellingPair,
      onRoleChanged: onRoleChanged,
    );

    // The hero card already shows the running state, so the text next to the
    // switch is always plain: the role description, or a short wait hint while
    // the switch is temporarily blocked.
    final statusCopy = blocked
        ? dashboardRoleLockHint(
            snapshot,
            role: activeRole,
            busy: busy,
            cancellingPair: cancellingPair,
          )
        : dashboardRoleDescription(activeRole);

    final detailWidget = Text(
      statusCopy,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyle.footnote
          .of(context)
          .copyWith(color: cs.onSurfaceVariant),
    );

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
