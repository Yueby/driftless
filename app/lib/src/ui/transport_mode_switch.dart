import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'device_merge.dart';
import 'glyphs.dart';
import 'widgets.dart';

/// Shared pill-shaped wired (USB) / wireless (LAN) transport selector used on
/// sender device rows on both Windows and Android.
///
/// Supports two interaction patterns with one cohesive visual language:
/// - **Immediate switch** (Windows dashboard): [active] marks the live stream
///   transport (`null` when idle); tapping an available non-active segment
///   immediately triggers [onUsb]/[onLan] or [onChanged].
/// - **Pre-start selection** (Android send panel): [selected] marks the chosen
///   mode before starting, while [active] marks the live transport once
///   streaming with [enabled] set to `false` to lock switching mid-stream.
class TransportModeSwitch extends StatelessWidget {
  const TransportModeSwitch({
    super.key,
    required this.usbAvailable,
    required this.lanAvailable,
    this.active,
    this.selected,
    this.enabled = true,
    this.isReconnecting = false,
    this.onTintedSurface = false,
    this.minHeight = 36.0,
    this.usbLabel = '有线',
    this.lanLabel = '无线',
    this.usbSemanticLabel,
    this.lanSemanticLabel,
    this.onChanged,
    this.onUsb,
    this.onLan,
  });

  final bool usbAvailable;
  final bool lanAvailable;

  /// Currently active live transport, if a stream is running on this row.
  final DeviceTransportMode? active;

  /// Selected transport before streaming starts (ignored when [active] is set).
  final DeviceTransportMode? selected;

  /// Whether non-highlighted available segments can be tapped.
  final bool enabled;

  /// Applies the waiting/warning highlight to the [active] segment.
  final bool isReconnecting;

  /// Adjusts track contrast when placed over a tinted active/selected card.
  final bool onTintedSurface;

  /// Minimum segment touch height (`36` desktop, `44` Android/mobile).
  final double minHeight;

  final String usbLabel;
  final String lanLabel;
  final String? usbSemanticLabel;
  final String? lanSemanticLabel;

  final ValueChanged<DeviceTransportMode>? onChanged;
  final VoidCallback? onUsb;
  final VoidCallback? onLan;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final usbActive = active == DeviceTransportMode.usb;
    final lanActive = active == DeviceTransportMode.lan;
    final usbSelected = active == null && selected == DeviceTransportMode.usb;
    final lanSelected = active == null && selected == DeviceTransportMode.lan;

    final trackColor = onTintedSurface
        ? cs.surface.withValues(
            alpha: cs.brightness == Brightness.dark ? 0.40 : 0.72,
          )
        : SurfaceLevel.inset.colorOf(cs);

    final usbSemantics =
        usbSemanticLabel ??
        (usbActive
            ? '当前正在使用有线 USB 模式'
            : usbSelected
            ? (enabled ? '已选择有线 USB 模式' : '当前使用有线 USB 模式，发送中已锁定')
            : !usbAvailable
            ? '有线 USB 不可用'
            : !enabled
            ? '有线 USB 已锁定'
            : '切换至有线 USB 模式');

    final lanSemantics =
        lanSemanticLabel ??
        (lanActive
            ? '当前正在使用无线模式'
            : lanSelected
            ? (enabled ? '已选择无线模式' : '当前使用无线模式，发送中已锁定')
            : !lanAvailable
            ? '无线模式不可用'
            : !enabled
            ? '无线模式已锁定'
            : '切换至无线模式');

    final VoidCallback? usbCallback =
        onUsb ??
        (onChanged != null ? () => onChanged!(DeviceTransportMode.usb) : null);
    final VoidCallback? lanCallback =
        onLan ??
        (onChanged != null ? () => onChanged!(DeviceTransportMode.lan) : null);

    final usbOnPressed = (!enabled || usbActive || usbSelected || !usbAvailable)
        ? null
        : usbCallback;
    final lanOnPressed = (!enabled || lanActive || lanSelected || !lanAvailable)
        ? null
        : lanCallback;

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
            _TransportModeSegment(
              glyph: DriftlessGlyphs.usb,
              label: usbLabel,
              semanticLabel: usbSemantics,
              highlighted: usbActive || usbSelected,
              available: usbAvailable,
              enabled: enabled,
              isReconnecting: usbActive && isReconnecting,
              minHeight: minHeight,
              onPressed: usbOnPressed,
            ),
            _TransportModeSegment(
              glyph: DriftlessGlyphs.network,
              label: lanLabel,
              semanticLabel: lanSemantics,
              highlighted: lanActive || lanSelected,
              available: lanAvailable,
              enabled: enabled,
              isReconnecting: lanActive && isReconnecting,
              minHeight: minHeight,
              onPressed: lanOnPressed,
            ),
          ],
        ),
      ),
    );
  }
}

class _TransportModeSegment extends StatelessWidget {
  const _TransportModeSegment({
    required this.glyph,
    required this.label,
    required this.semanticLabel,
    required this.highlighted,
    required this.available,
    required this.enabled,
    required this.isReconnecting,
    required this.minHeight,
    required this.onPressed,
  });

  final Glyph glyph;
  final String label;
  final String semanticLabel;
  final bool highlighted;
  final bool available;
  final bool enabled;
  final bool isReconnecting;
  final double minHeight;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final fill = highlighted
        ? (isReconnecting ? cs.warningContainer : cs.primary)
        : Colors.transparent;
    final fg = highlighted
        ? (isReconnecting ? cs.onWarningContainer : cs.onPrimary)
        : (!available
              ? cs.outline
              : (enabled ? cs.onSurface : cs.onSurfaceVariant.opacity60));

    final content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: AppSpacing.xs,
        children: [
          GlyphIcon(glyph, size: 13, color: fg),
          Text(
            label,
            maxLines: 1,
            style: AppTextStyle.caption1
                .of(context, emphasized: highlighted || (available && enabled))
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
        selected: highlighted,
        label: semanticLabel,
        excludeSemantics: true,
        onTap: tap,
        child: ElasticPress(
          enabled: !context.disableAnimations,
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
      selected: highlighted,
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
