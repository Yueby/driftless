import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rust/api.dart';
import 'format.dart';
import 'glyphs.dart';
import 'widgets.dart';

/// Dedicated Settings sub-page for managing paired trusted devices:
/// - Online status dot + mono identity fingerprint
/// - Windows-only `设为优先 / 优先` priority device selector (hidden on Android)
/// - Revoke action with narrow-screen (< 400px) action wrapping
class TrustedPeersView extends StatelessWidget {
  const TrustedPeersView({
    super.key,
    required this.isAndroid,
    required this.trustedPeers,
    required this.discoveredReceivers,
    required this.preferredPeerPubkey,
    required this.onTogglePreferredPeer,
    required this.onRevokeTrustedPeer,
  });

  final bool isAndroid;
  final List<FfiTrustedPeer> trustedPeers;
  final List<FfiDiscoveredReceiver> discoveredReceivers;
  final String? preferredPeerPubkey;
  final ValueChanged<FfiTrustedPeer> onTogglePreferredPeer;
  final ValueChanged<FfiTrustedPeer> onRevokeTrustedPeer;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final isMobile = ViewScope.isMobileOf(context);
    final minTarget = (isAndroid || isMobile) ? 44.0 : 36.0;
    final onlinePubkeys = discoveredReceivers.map((r) => r.pubkeyB64).toSet();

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
        mainAxisSize: MainAxisSize.min,
        children: [
          if (trustedPeers.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xs,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: SurfaceLevel.inset.colorOf(cs),
                  shape: AppShape.md,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.xl,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: AppSpacing.xs,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: AppSpacing.sm,
                        children: [
                          GlyphIcon(
                            DriftlessGlyphs.shieldLock,
                            size: 16,
                            color: cs.onSurfaceVariant,
                          ),
                          Flexible(
                            child: Text(
                              '暂无已信任设备',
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
                        '首次与其他设备连接并确认配对后，会自动记录在这里',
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
              ),
            )
          else ...[
            if (!isAndroid)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  0,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Text(
                  '开启启动自动进入时，多台设备在线会优先连接标为「优先」的设备',
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            for (var i = 0; i < trustedPeers.length; i++) ...[
              if (i > 0) const CardRowDivider(),
              _TrustedPeerRow(
                peer: trustedPeers[i],
                showPreferredAction: !isAndroid,
                isPreferred:
                    !isAndroid &&
                    preferredPeerPubkey != null &&
                    preferredPeerPubkey == trustedPeers[i].pubkeyB64,
                isOnline: onlinePubkeys.contains(trustedPeers[i].pubkeyB64),
                minTarget: minTarget,
                onTogglePreferred: () => onTogglePreferredPeer(trustedPeers[i]),
                onRevoke: () => onRevokeTrustedPeer(trustedPeers[i]),
              ),
            ],
            const SizedBox(height: AppSpacing.xs),
          ],
        ],
      ),
    );
  }
}

class _TrustedPeerRow extends StatelessWidget {
  const _TrustedPeerRow({
    required this.peer,
    required this.showPreferredAction,
    required this.isPreferred,
    required this.isOnline,
    required this.minTarget,
    required this.onTogglePreferred,
    required this.onRevoke,
  });

  final FfiTrustedPeer peer;
  final bool showPreferredAction;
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

    final infoColumn = Column(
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
                .copyWith(color: isOnline ? cs.success : cs.onSurfaceVariant),
          ),
        ),
      ],
    );

    final actions = <Widget>[
      if (showPreferredAction)
        Semantics(
          button: true,
          selected: isPreferred,
          label: isPreferred ? '取消优先设备' : '设为优先设备',
          child: DriftlessChip(
            label: isPreferred ? '优先' : '设为优先',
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
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(1.0);
          final wrapThreshold = showPreferredAction
              ? (textScale > 1.15 ? 460.0 : 400.0)
              : (textScale > 1.15 ? 360.0 : 320.0);
          if (constraints.maxWidth < wrapThreshold) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: AppSpacing.sm,
              children: [
                infoColumn,
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  children: actions,
                ),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: AppSpacing.sm,
            children: [
              Expanded(child: infoColumn),
              ...actions,
            ],
          );
        },
      ),
    );
  }
}
