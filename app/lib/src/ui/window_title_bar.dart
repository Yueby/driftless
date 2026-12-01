import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../window/window_controls.dart';
import 'driftless_logo.dart';
import 'glyphs.dart';

/// Wraps the app shell with a custom desktop window title bar on Windows.
///
/// When [enabled] is false (default on Android and under `flutter test`, via
/// [WindowControls.isSupported]), [child] is returned directly without adding
/// any frame or extra tree layers.
class DriftlessWindowFrame extends StatelessWidget {
  const DriftlessWindowFrame({
    super.key,
    required this.child,
    this.controls,
    this.enabled,
  });

  static const double baseHeight = 40.0;
  static const double maxHeight = 52.0;
  static const double captionButtonWidth = 46.0;

  static const dragRegionKey = ValueKey('window_title_bar_drag_region');
  static const minimizeButtonKey = ValueKey('window_title_bar_minimize');
  static const maximizeButtonKey = ValueKey('window_title_bar_maximize');
  static const closeButtonKey = ValueKey('window_title_bar_close');

  final Widget child;

  /// Window control bridge. Defaults to [WindowControls.instance].
  final WindowControls? controls;

  /// Overrides whether the custom title bar is rendered. Defaults to
  /// [WindowControls.isSupported].
  final bool? enabled;

  /// Scales the title bar height gently with the active text scale while
  /// keeping it compact and predictable for layout insets.
  static double barHeightOf(BuildContext context) {
    final textScale =
        MediaQuery.maybeTextScalerOf(context)?.scale(1) ??
        WidgetsBinding.instance.platformDispatcher.textScaleFactor;
    final adaptiveScale = 1 + (textScale - 1) * 0.5;
    return (baseHeight * adaptiveScale).clamp(baseHeight, maxHeight);
  }

  @override
  Widget build(BuildContext context) {
    final showFrame = enabled ?? WindowControls.isSupported;
    if (!showFrame) {
      return child;
    }

    final windowControls = controls ?? WindowControls.instance;
    final barHeight = barHeightOf(context);
    Widget frame = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _WindowTitleBar(height: barHeight, controls: windowControls),
        Expanded(child: child),
      ],
    );

    // PrismApp.builder sits above Navigator's Overlay, so caption tooltips need
    // a host Overlay covering the full window when none exists above us.
    if (Overlay.maybeOf(context) == null) {
      frame = Overlay.wrap(child: frame);
    }
    return frame;
  }
}

class _WindowTitleBar extends StatelessWidget {
  const _WindowTitleBar({required this.height, required this.controls});

  final double height;
  final WindowControls controls;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final background = Theme.of(context).scaffoldBackgroundColor;

    return Surface(
      color: background,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(bottom: Divider.createBorderSide(context)),
        ),
        child: SizedBox(
          height: height,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: GestureDetector(
                    key: DriftlessWindowFrame.dragRegionKey,
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (_) => unawaited(controls.startDrag()),
                    onDoubleTap: () => unawaited(controls.toggleMaximize()),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(
                        start: 12,
                        end: 8,
                      ),
                      child: Row(
                        children: [
                          const DriftlessLogo(size: 18),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Driftless',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.footnote
                                  .of(context, emphasized: true)
                                  .copyWith(color: cs.onSurface),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                _CaptionButton(
                  key: DriftlessWindowFrame.minimizeButtonKey,
                  glyph: DriftlessGlyphs.windowMinimize,
                  tooltip: '最小化',
                  onPressed: () => unawaited(controls.minimize()),
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: controls.maximized,
                  builder: (context, maximized, _) => _CaptionButton(
                    key: DriftlessWindowFrame.maximizeButtonKey,
                    glyph: maximized
                        ? DriftlessGlyphs.windowRestore
                        : DriftlessGlyphs.windowMaximize,
                    tooltip: maximized ? '还原' : '最大化',
                    onPressed: () => unawaited(controls.toggleMaximize()),
                  ),
                ),
                _CaptionButton(
                  key: DriftlessWindowFrame.closeButtonKey,
                  glyph: Glyphs.close,
                  tooltip: '关闭',
                  isClose: true,
                  onPressed: () => unawaited(controls.close()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CaptionButton extends StatefulWidget {
  const _CaptionButton({
    super.key,
    required this.glyph,
    required this.tooltip,
    required this.onPressed,
    this.isClose = false,
  });

  final Glyph glyph;
  final String tooltip;
  final VoidCallback onPressed;
  final bool isClose;

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  static const _transitionDuration = Duration(milliseconds: 90);
  static const _glyphSize = 18.0;

  bool _hovered = false;
  bool _pressed = false;

  void _setHovered(bool value) {
    if (_hovered != value) {
      setState(() => _hovered = value);
    }
  }

  void _setPressed(bool value) {
    if (_pressed != value) {
      setState(() => _pressed = value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;

    final Color backgroundColor;
    final Color iconColor;
    if (widget.isClose) {
      if (_pressed) {
        backgroundColor = cs.destructive.shiftTone(-6);
        iconColor = Colors.white;
      } else if (_hovered) {
        backgroundColor = cs.destructive;
        iconColor = Colors.white;
      } else {
        backgroundColor = Colors.transparent;
        iconColor = cs.onSurfaceVariant;
      }
    } else {
      if (_pressed) {
        backgroundColor = cs.onSurface.withValues(alpha: 0.11);
        iconColor = cs.onSurface;
      } else if (_hovered) {
        backgroundColor = cs.onSurface.withValues(alpha: 0.06);
        iconColor = cs.onSurface;
      } else {
        backgroundColor = Colors.transparent;
        iconColor = cs.onSurfaceVariant;
      }
    }

    return Semantics(
      button: true,
      label: widget.tooltip,
      onTap: widget.onPressed,
      child: Tooltip(
        message: widget.tooltip,
        preferBelow: true,
        excludeFromSemantics: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.basic,
          onEnter: (_) => _setHovered(true),
          onExit: (_) => _setHovered(false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTapDown: (_) => _setPressed(true),
            onTapUp: (_) => _setPressed(false),
            onTapCancel: () => _setPressed(false),
            onTap: widget.onPressed,
            child: AnimatedContainer(
              duration: _transitionDuration,
              curve: Curves.easeOut,
              width: DriftlessWindowFrame.captionButtonWidth,
              color: backgroundColor,
              alignment: Alignment.center,
              child: GlyphIcon(
                widget.glyph,
                size: _glyphSize,
                fill: 0,
                color: iconColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
