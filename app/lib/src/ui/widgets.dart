import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:prism_ui/shapes/shapes.dart' as shapes;

import 'format.dart';
import 'glyphs.dart';

/// Shared spacing scale used across all Driftless views (4 / 8 / 12 / 16 / 24).
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
}

/// Responsive scrollable page host shared across top-level tabs and settings
/// sub-pages.
///
/// Preserves [PrismScaffold]'s floating [AppBar] clearance (`contentTopPadding`)
/// and mobile [NavigationDock] inset. Pages with `maxWidth == null` span the
/// full available width (minus horizontal page padding); pages with a bounded
/// [maxWidth] stay horizontally centered rather than hugging the left edge.
class AdaptivePageScrollView extends StatelessWidget {
  const AdaptivePageScrollView({
    super.key,
    required this.isMobile,
    this.maxWidth,
    required this.child,
  });

  /// Shared maximum content width for centered single-column pages
  /// (Settings, Diagnostics, Appearance, About).
  static const double singleColumnMaxWidth = 880.0;

  final bool isMobile;
  final double? maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bottomPad = isMobile
        ? NavigationDock.insetOf(context) + AppSpacing.xl
        : 32.0;
    final horizontalPad = isMobile ? AppSpacing.lg : AppSpacing.xl;

    final Widget body = maxWidth == null
        ? child
        : Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth!),
              child: SizedBox(width: double.infinity, child: child),
            ),
          );

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        horizontalPad,
        context.contentTopPadding,
        horizontalPad,
        bottomPad,
      ),
      child: body,
    );
  }
}

/// Floating page [AppBar] paired with [AdaptivePageScrollView].
///
/// Always renders a full-width [FloatingBarScrim] across the top of the
/// scaffold. When [isMobile] is true or [maxWidth] is null (full-width pages
/// such as Dashboard), uses the standard full-width [AppBar] layout.
///
/// When [maxWidth] is set on desktop/wide surfaces (`!isMobile`), aligns the
/// page title with the centered content column's left edge and trailing
/// [actions] with the column's right edge. When a [leading] back button is
/// present, it sits in the left margin whenever there is enough room so the
/// title stays aligned with the column's left edge, falling back inline at the
/// column's left edge on narrower desktop widths.
class AdaptivePageAppBar extends StatelessWidget {
  const AdaptivePageAppBar({
    super.key,
    required this.isMobile,
    required this.title,
    this.maxWidth,
    this.leading,
    this.actions = const [],
  });

  final bool isMobile;
  final String title;
  final double? maxWidth;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final titleWidget = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyle.pageTitle
          .of(context, emphasized: true)
          .copyWith(color: cs.onSurface),
    );

    if (isMobile || maxWidth == null) {
      return FloatingBarScrim(
        child: AppBar(
          leading: leading,
          titleSpacing: leading != null
              ? 0
              : (isMobile ? AppSpacing.lg : AppSpacing.xl),
          title: titleWidget,
          actions: actions.isEmpty
              ? const []
              : genActions(actions, edge: AppBarActionEdge.container),
        ),
      );
    }

    final columnMaxWidth = maxWidth!;
    final trailingActions = actions.isEmpty
        ? const <Widget>[]
        : <Widget>[
            const SizedBox(width: AppSpacing.md),
            ...separatedBy(
              actions,
              SizedBox(width: AppBarActionEdge.container.gap),
            ),
          ];

    return FloatingBarScrim(
      child: SafeArea(
        top: false,
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final availableWidth = constraints.maxWidth;
            final innerWidth = math.max(0.0, availableWidth - AppSpacing.xl * 2);
            final columnWidth = math.min(innerWidth, columnMaxWidth);
            final columnInset = (availableWidth - columnWidth) / 2;

            final double startPad;
            if (leading == null) {
              startPad = columnInset;
            } else {
              final compact = isCompactBar(context, false);
              final leadingWidth = appBarLeadingWidth(compact);
              final leadingInset = appBarActionInset(compact);
              if (columnInset >= leadingWidth) {
                startPad = columnInset - leadingWidth;
              } else {
                startPad = math.max(0.0, columnInset - leadingInset);
              }
            }

            return Padding(
              padding: EdgeInsetsDirectional.only(
                start: startPad,
                end: columnInset,
              ),
              child: AppBar(
                leading: leading,
                titleSpacing: 0,
                clipBehavior: Clip.none,
                title: titleWidget,
                actions: trailingActions,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Setting row that aligns [label] on the left and a bounded [control] on the
/// right on desktop/wide surfaces, while stacking vertically on mobile or
/// narrow widths so controls never stretch awkwardly or clip.
class SettingControlRow extends StatelessWidget {
  const SettingControlRow({
    super.key,
    required this.label,
    required this.control,
    this.description,
    this.controlWidth = 360.0,
    this.minLabelWidth = 200.0,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.lg,
      AppSpacing.md,
      AppSpacing.lg,
      AppSpacing.md,
    ),
  });

  final Widget label;
  final Widget control;

  /// Optional plain-language explanation shown under [label] (same style as
  /// [ListRow] subtitles) so segmented-control rows read like switch rows.
  final String? description;
  final double controlWidth;
  final double minLabelWidth;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final isMobile = ViewScope.isMobileOf(context);
    final label = description == null
        ? this.label
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: 2,
            children: [
              this.label,
              Text(
                description!,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: context.colorScheme.onSurfaceVariant),
              ),
            ],
          );
    return Padding(
      padding: padding,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final inline =
              !isMobile &&
              constraints.maxWidth >=
                  controlWidth + minLabelWidth + AppSpacing.lg;
          if (inline) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              spacing: AppSpacing.lg,
              children: [
                Expanded(child: label),
                SizedBox(width: controlWidth, child: control),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.sm,
            children: [label, control],
          );
        },
      ),
    );
  }
}

enum StatusTone { idle, waiting, active, error }

enum ChipTone { neutral, accent, success, warning, error }

(Color fill, Color foreground, Color dot) _chipColors(
  BuildContext context,
  ChipTone tone,
) {
  final cs = context.colorScheme;
  return switch (tone) {
    ChipTone.neutral => (
      context.raisedSurfaceLevel.colorOf(cs),
      cs.onSurfaceVariant,
      cs.outline,
    ),
    ChipTone.accent => (cs.primaryContainer, cs.onPrimaryContainer, cs.primary),
    ChipTone.success => (
      cs.successContainer,
      cs.onSuccessContainer,
      cs.success,
    ),
    ChipTone.warning => (
      cs.warningContainer,
      cs.onWarningContainer,
      cs.warning,
    ),
    ChipTone.error => (cs.errorContainer, cs.onErrorContainer, cs.error),
  };
}

/// Unified pill chip across Driftless (neutral / accent / success / warning /
/// error), supporting optional status dot, glyph, and accessible press target.
class DriftlessChip extends StatelessWidget {
  const DriftlessChip({
    super.key,
    required this.label,
    this.tone = ChipTone.neutral,
    this.glyph,
    this.glyphFilled = false,
    this.showDot = false,
    this.onPressed,
    this.tapTarget = Size.zero,
  });

  final String label;
  final ChipTone tone;
  final Glyph? glyph;
  final bool glyphFilled;
  final bool showDot;
  final VoidCallback? onPressed;
  final Size tapTarget;

  static const _padding = EdgeInsets.symmetric(
    horizontal: AppSpacing.md - 2,
    vertical: AppSpacing.xs,
  );

  @override
  Widget build(BuildContext context) {
    final (fill, fg, dot) = _chipColors(context, tone);
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: AppSpacing.xs + 2,
      children: [
        if (showDot)
          DecoratedBox(
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            child: const SizedBox.square(dimension: 6),
          ),
        if (glyph case final icon?)
          GlyphIcon(icon, size: 12, fill: glyphFilled ? 1 : 0, color: fg),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DriftlessFormat.tabular(
              AppTextStyle.caption1
                  .of(context, emphasized: true)
                  .copyWith(color: fg),
            ),
          ),
        ),
      ],
    );

    if (onPressed case final tap?) {
      return ElasticPress(
        maxGrowth: 2,
        child: PressSurface(
          fill: fill,
          shape: AppShape.full,
          inkColor: fg,
          padding: _padding,
          tapTarget: tapTarget,
          onPressed: tap,
          child: content,
        ),
      );
    }

    return DecoratedBox(
      decoration: ShapeDecoration(color: fill, shape: AppShape.full),
      child: Padding(padding: _padding, child: content),
    );
  }
}

/// Compact status pill with leading indicator dot, built on [DriftlessChip].
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.tone,
  });

  final String label;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final chipTone = switch (tone) {
      StatusTone.idle => ChipTone.neutral,
      StatusTone.waiting => ChipTone.warning,
      StatusTone.active => ChipTone.success,
      StatusTone.error => ChipTone.error,
    };
    return DriftlessChip(label: label, tone: chipTone, showDot: true);
  }
}

/// Iconic M3E Scalloped Hero Start/Stop Button:
/// Morphs smoothly between `cookie9Sided` (idle) and `cookie12Sided` (active)
/// with gentle ambient glow, slow active rotation, and `ElasticPress` physics.
class ScallopedHeroButton extends StatefulWidget {
  const ScallopedHeroButton({
    super.key,
    required this.isRunning,
    required this.busy,
    required this.semanticLabel,
    required this.onPressed,
    this.enabled = true,
    this.size = 76,
  });

  final bool isRunning;
  final bool busy;
  final String semanticLabel;
  final VoidCallback onPressed;
  final bool enabled;
  final double size;

  @override
  State<ScallopedHeroButton> createState() => _ScallopedHeroButtonState();
}

class _ScallopedHeroButtonState extends State<ScallopedHeroButton>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static final _morph = shapes.Morph(
    shapes.MaterialShapes.cookie9Sided,
    shapes.MaterialShapes.cookie12Sided,
  );

  late final AnimationController _morphController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: widget.isRunning ? 1.0 : 0.0,
  );
  late final CurvedAnimation _morphCurve = CurvedAnimation(
    parent: _morphController,
    curve: Easing.emphasizedDecelerate,
    reverseCurve: Easing.standard,
  );

  late final AnimationController _spinController = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );

  late final Listenable _repaint = Listenable.merge([
    _morphCurve,
    _spinController,
  ]);
  final _ScallopedPathCache _pathCache = _ScallopedPathCache();

  bool _disableMotion = false;
  bool _tickerEnabled = true;
  bool _appVisible = true;

  static bool _isLifecycleVisible(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  bool get _shouldSpin =>
      widget.isRunning && !_disableMotion && _tickerEnabled && _appVisible;

  void _syncSpin() {
    if (_shouldSpin) {
      if (!_spinController.isAnimating) {
        _spinController.repeat();
      }
    } else if (_spinController.isAnimating) {
      _spinController.stop();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appVisible = _isLifecycleVisible(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableMotion = context.disableAnimations;
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    if (disableMotion != _disableMotion) {
      _disableMotion = disableMotion;
      if (_disableMotion) {
        _morphController.value = widget.isRunning ? 1.0 : 0.0;
      }
    }
    _tickerEnabled = tickerEnabled;
    _syncSpin();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = _isLifecycleVisible(state);
    if (visible == _appVisible) return;
    _appVisible = visible;
    _syncSpin();
  }

  @override
  void didUpdateWidget(ScallopedHeroButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isRunning != oldWidget.isRunning) {
      if (_disableMotion || !_tickerEnabled) {
        _morphController.value = widget.isRunning ? 1.0 : 0.0;
      } else if (widget.isRunning) {
        _morphController.forward();
      } else {
        _morphController.reverse();
      }
      _syncSpin();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _morphCurve.dispose();
    _morphController.dispose();
    _spinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final disableMotion = _disableMotion;
    final interactive = widget.enabled && !widget.busy;
    final fillColor = widget.enabled
        ? cs.primary
        : SurfaceLevel.inset.colorOf(cs);
    final iconColor = widget.enabled
        ? cs.onPrimary
        : cs.onSurfaceVariant.opacity60;
    final glowColor = !widget.enabled
        ? const Color(0x00000000)
        : widget.isRunning
        ? cs.primary.withValues(
            alpha: cs.brightness == Brightness.dark ? 0.34 : 0.22,
          )
        : cs.primary.withValues(
            alpha: cs.brightness == Brightness.dark ? 0.14 : 0.08,
          );
    final highlightColor = widget.enabled
        ? Colors.white.withValues(
            alpha: cs.brightness == Brightness.dark ? 0.14 : 0.22,
          )
        : const Color(0x00000000);

    return RepaintBoundary(
      child: Semantics(
        button: true,
        enabled: interactive,
        label: widget.semanticLabel,
        child: ElasticPress(
          enabled: interactive,
          maxGrowth: 10,
          child: ElasticHover(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: interactive ? widget.onPressed : null,
              child: MouseRegion(
                cursor: interactive
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.basic,
                child: SizedBox.square(
                  dimension: widget.size,
                  child: Stack(
                    alignment: Alignment.center,
                    clipBehavior: Clip.none,
                    children: [
                      AnimatedContainer(
                        duration: disableMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 320),
                        curve: Easing.standard,
                        width: widget.size * (widget.isRunning ? 0.96 : 0.82),
                        height: widget.size * (widget.isRunning ? 0.96 : 0.82),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: glowColor,
                              blurRadius: widget.isRunning ? 24 : 14,
                              spreadRadius: widget.isRunning ? 3 : 0,
                            ),
                          ],
                        ),
                      ),
                      RepaintBoundary(
                        child: CustomPaint(
                          size: Size.square(widget.size),
                          willChange: _shouldSpin,
                          painter: _ScallopedPolygonPainter(
                            morph: _morph,
                            progress: _morphCurve,
                            spin: _spinController,
                            disableMotion: disableMotion,
                            color: fillColor,
                            highlight: highlightColor,
                            cache: _pathCache,
                            repaint: _repaint,
                          ),
                        ),
                      ),
                      AnimatedSwitcher(
                        duration: disableMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 220),
                        switchInCurve: Easing.emphasizedDecelerate,
                        switchOutCurve: Easing.standardAccelerate,
                        layoutBuilder: (currentChild, previousChildren) {
                          final seenKeys = <Key?>{currentChild?.key};
                          final dedupedPrevious = <Widget>[];
                          for (final child in previousChildren.reversed) {
                            if (seenKeys.add(child.key)) {
                              dedupedPrevious.add(child);
                            }
                          }
                          return Stack(
                            alignment: Alignment.center,
                            children: [
                              ...dedupedPrevious.reversed,
                              ?currentChild,
                            ],
                          );
                        },
                        child: widget.busy
                            ? ActivityIndicator(
                                key: const ValueKey('busy'),
                                size: 26,
                                color: iconColor,
                              )
                            : GlyphIcon(
                                widget.isRunning
                                    ? DriftlessGlyphs.stop
                                    : DriftlessGlyphs.play,
                                key: ValueKey(widget.isRunning),
                                fill: 1,
                                size: 28,
                                color: iconColor,
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScallopedPathCache {
  Size? _endpointSize;
  Path? _idlePath;
  Path? _activePath;

  Size? _morphSize;
  double? _morphProgress;
  final Path _morphPath = Path();

  final Paint _fillPaint = Paint()..style = PaintingStyle.fill;
  final Paint _rimPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.4;
  Color? _rimHighlight;
  Size? _rimSize;

  Path pathFor(shapes.Morph morph, double progress, Size size) {
    final p = progress.clamp(0.0, 1.0);
    if (_endpointSize != size) {
      _endpointSize = size;
      _idlePath = null;
      _activePath = null;
    }
    if (p <= 0.0) {
      return _idlePath ??= _buildScaledCubics(
        shapes.MaterialShapes.cookie9Sided.cubics,
        size,
      );
    }
    if (p >= 1.0) {
      return _activePath ??= _buildScaledCubics(
        shapes.MaterialShapes.cookie12Sided.cubics,
        size,
      );
    }
    if (_morphSize != size || _morphProgress != p) {
      _morphSize = size;
      _morphProgress = p;
      _writeScaledCubics(_morphPath, morph.asCubics(p), size);
    }
    return _morphPath;
  }

  Paint fillPaintFor(Color color) {
    if (_fillPaint.color != color) {
      _fillPaint.color = color;
    }
    return _fillPaint;
  }

  Paint rimPaintFor(Color highlight, Size size) {
    if (_rimHighlight != highlight || _rimSize != size) {
      _rimHighlight = highlight;
      _rimSize = size;
      _rimPaint.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [highlight, const Color(0x00FFFFFF)],
      ).createShader(Offset.zero & size);
    }
    return _rimPaint;
  }

  static Path _buildScaledCubics(List<shapes.Cubic> cubics, Size size) {
    final path = Path();
    _writeScaledCubics(path, cubics, size);
    return path;
  }

  static void _writeScaledCubics(
    Path target,
    List<shapes.Cubic> cubics,
    Size size,
  ) {
    target.reset();
    if (cubics.isEmpty) return;
    final sx = size.width;
    final sy = size.height;
    target.moveTo(cubics.first.anchor0X * sx, cubics.first.anchor0Y * sy);
    for (final c in cubics) {
      target.cubicTo(
        c.control0X * sx,
        c.control0Y * sy,
        c.control1X * sx,
        c.control1Y * sy,
        c.anchor1X * sx,
        c.anchor1Y * sy,
      );
    }
    target.close();
  }
}

class _ScallopedPolygonPainter extends CustomPainter {
  const _ScallopedPolygonPainter({
    required this.morph,
    required this.progress,
    required this.spin,
    required this.disableMotion,
    required this.color,
    required this.highlight,
    required this.cache,
    required super.repaint,
  });

  final shapes.Morph morph;
  final Animation<double> progress;
  final Animation<double> spin;
  final bool disableMotion;
  final Color color;
  final Color highlight;
  final _ScallopedPathCache cache;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final path = cache.pathFor(morph, progress.value, size);
    final fillPaint = cache.fillPaintFor(color);
    final rimPaint = cache.rimPaintFor(highlight, size);
    final angle = disableMotion ? 0.0 : spin.value * math.pi * 2;

    if (angle != 0.0) {
      canvas.save();
      canvas.translate(size.width / 2, size.height / 2);
      canvas.rotate(angle);
      canvas.translate(-size.width / 2, -size.height / 2);
      canvas.drawPath(path, fillPaint);
      canvas.drawPath(path, rimPaint);
      canvas.restore();
    } else {
      canvas.drawPath(path, fillPaint);
      canvas.drawPath(path, rimPaint);
    }
  }

  @override
  bool shouldRepaint(_ScallopedPolygonPainter oldDelegate) =>
      oldDelegate.morph != morph ||
      oldDelegate.progress != progress ||
      oldDelegate.spin != spin ||
      oldDelegate.disableMotion != disableMotion ||
      oldDelegate.color != color ||
      oldDelegate.highlight != highlight ||
      oldDelegate.cache != cache;
}

/// Soft tonal right-side wave backdrop inside the Hero Status Card.
class HeroStatusBackdrop extends StatelessWidget {
  const HeroStatusBackdrop({
    super.key,
    required this.active,
    required this.child,
  });

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    return ClipRSuperellipse(
      borderRadius: AppRadius.xl,
      child: Stack(
        fit: StackFit.passthrough,
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _HeroWavePainter(
                accent: cs.primary,
                container: cs.primaryContainer,
                active: active,
                dark: dark,
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _HeroWavePainter extends CustomPainter {
  const _HeroWavePainter({
    required this.accent,
    required this.container,
    required this.active,
    required this.dark,
  });

  final Color accent;
  final Color container;
  final bool active;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final center = Offset(size.width * 0.85, size.height * 0.50);
    final radius = math.max(size.width * 0.52, size.height * 1.1);
    final auraAlpha = active ? (dark ? 0.22 : 0.14) : (dark ? 0.10 : 0.07);
    final auraPaint = Paint()
      ..shader = RadialGradient(
        center: Alignment.center,
        radius: 0.72,
        colors: [
          accent.withValues(alpha: auraAlpha),
          container.withValues(alpha: auraAlpha * 0.45),
          const Color(0x00000000),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawRect(Offset.zero & size, auraPaint);

    final wavePath = Path()
      ..moveTo(size.width * 0.36, size.height)
      ..cubicTo(
        size.width * 0.54,
        size.height * 0.64,
        size.width * 0.74,
        size.height * 0.84,
        size.width,
        size.height * 0.24,
      )
      ..lineTo(size.width, size.height)
      ..close();

    final waveAlpha = active ? (dark ? 0.12 : 0.10) : (dark ? 0.06 : 0.05);
    canvas.drawPath(
      wavePath,
      Paint()..color = accent.withValues(alpha: waveAlpha),
    );
  }

  @override
  bool shouldRepaint(_HeroWavePainter oldDelegate) =>
      oldDelegate.accent != accent ||
      oldDelegate.container != container ||
      oldDelegate.active != active ||
      oldDelegate.dark != dark;
}

/// Cross-fades smoothly between a pulsing skeleton placeholder and live content
/// without changing the slot's layout size.
class SkeletonSwap extends StatelessWidget {
  const SkeletonSwap({
    super.key,
    required this.loading,
    required this.skeleton,
    required this.child,
    this.alignment = Alignment.centerLeft,
  });

  final bool loading;
  final Widget skeleton;
  final Widget child;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    final duration = context.disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Easing.emphasizedDecelerate,
      switchOutCurve: Easing.standardAccelerate,
      layoutBuilder: (currentChild, previousChildren) {
        final seenKeys = <Key?>{currentChild?.key};
        final dedupedPrevious = <Widget>[];
        for (final child in previousChildren.reversed) {
          if (seenKeys.add(child.key)) {
            dedupedPrevious.add(child);
          }
        }
        return Stack(
          alignment: alignment,
          children: [
            ...dedupedPrevious.reversed,
            ?currentChild,
          ],
        );
      },
      child: KeyedSubtree(
        key: ValueKey(loading),
        child: loading ? skeleton : child,
      ),
    );
  }
}

/// Live Sparkline telemetry card with flush `LineChart` and fixed vertical slots.
class SparklineCard extends StatelessWidget {
  const SparklineCard({
    super.key,
    required this.title,
    required this.glyph,
    required this.value,
    required this.unit,
    required this.subtitle,
    required this.values,
    required this.revision,
    required this.capacity,
    required this.minScale,
    required this.chartColor,
    required this.active,
    this.loading = false,
    this.skeletonValueWidth = 76,
    this.skeletonSubtitleWidth = 128,
  });

  final String title;
  final Glyph glyph;
  final String value;
  final String unit;
  final String subtitle;
  final List<double> values;
  final int revision;
  final int capacity;
  final double minScale;
  final Color chartColor;
  final bool active;
  final bool loading;
  final double skeletonValueWidth;
  final double skeletonSubtitleWidth;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final textScaler = MediaQuery.textScalerOf(context);
    final valueColor = active ? cs.onSurface : cs.onSurfaceVariant;
    final valueStyle = DriftlessFormat.tabular(
      AppTextStyle.title1
          .of(context, emphasized: true)
          .copyWith(color: valueColor, letterSpacing: -0.6),
    );
    final subtitleStyle = DriftlessFormat.tabular(
      AppTextStyle.caption1.of(context).copyWith(color: cs.onSurfaceVariant),
    );
    final valueSlotHeight = textScaler.scale(AppTextStyle.title1.leading);
    final subtitleSlotHeight = textScaler.scale(AppTextStyle.caption1.leading);

    return Card(
      inert: true,
      radius: AppCorner.xl,
      child: ClipRSuperellipse(
        borderRadius: AppRadius.xl,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    spacing: AppSpacing.sm,
                    children: [
                      GlyphIcon(glyph, size: 16, color: cs.onSurfaceVariant),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.footnote
                              .of(context, emphasized: true)
                              .copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  SizedBox(
                    height: valueSlotHeight,
                    width: double.infinity,
                    child: SkeletonSwap(
                      loading: loading,
                      alignment: Alignment.centerLeft,
                      skeleton: Align(
                        alignment: Alignment.centerLeft,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: skeletonValueWidth,
                          ),
                          child: SkeletonText(
                            width: double.infinity,
                            style: valueStyle,
                          ),
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(value, maxLines: 1, style: valueStyle),
                            if (unit.isNotEmpty) ...[
                              const SizedBox(width: AppSpacing.xs),
                              Text(
                                unit,
                                style: DriftlessFormat.tabular(
                                  AppTextStyle.footnote
                                      .of(context, emphasized: true)
                                      .copyWith(color: cs.onSurfaceVariant),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  SizedBox(
                    height: subtitleSlotHeight,
                    width: double.infinity,
                    child: SkeletonSwap(
                      loading: loading,
                      alignment: Alignment.centerLeft,
                      skeleton: Align(
                        alignment: Alignment.centerLeft,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: skeletonSubtitleWidth,
                          ),
                          child: SkeletonText(
                            width: double.infinity,
                            style: subtitleStyle,
                          ),
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          subtitle,
                          maxLines: 1,
                          style: subtitleStyle,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 52,
              child: LineChart(
                values: values,
                revision: revision,
                capacity: capacity,
                minScale: minScale,
                color: active ? chartColor : chartColor.opacity38,
                baselineRatio: 0.90,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Superellipse grouped section card with optional `InfoHeader`.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    this.info,
    this.actions,
    this.padding = EdgeInsets.zero,
    required this.child,
  });

  final Info? info;
  final List<Widget>? actions;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Card(
      inert: true,
      radius: AppCorner.xl,
      child: IconTheme.merge(
        data: IconThemeData(color: cs.onSurfaceVariant),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (info case final headerInfo?)
              InfoHeader(
                info: headerInfo,
                actions: actions,
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.lg,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
              ),
            Padding(padding: padding, child: child),
          ],
        ),
      ),
    );
  }
}

/// Fixed-height inset metric cell with optional skeleton placeholder.
class MetricTile extends StatelessWidget {
  const MetricTile({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.loading = false,
    this.skeletonWidth = 64,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final bool loading;
  final double skeletonWidth;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final valueStyle = DriftlessFormat.tabular(
      AppTextStyle.subheadline
          .of(context, emphasized: true)
          .copyWith(color: valueColor ?? cs.onSurface),
    );
    final valueSlotHeight = MediaQuery.textScalerOf(context)
        .scale(AppTextStyle.subheadline.leading);

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: SurfaceLevel.block.colorOf(cs),
        shape: AppShape.md,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.xs),
            SizedBox(
              height: valueSlotHeight,
              width: double.infinity,
              child: SkeletonSwap(
                loading: loading,
                alignment: Alignment.centerLeft,
                skeleton: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: skeletonWidth),
                    child: SkeletonText(
                      width: double.infinity,
                      style: valueStyle,
                    ),
                  ),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(value, maxLines: 1, style: valueStyle),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact key-value row for secondary diagnostics and detail lists.
class KeyValueRow extends StatelessWidget {
  const KeyValueRow({
    super.key,
    required this.label,
    this.value = '',
    this.trailing,
    this.valueColor,
    this.mono = false,
    this.loading = false,
    this.skeletonWidth = 72,
  });

  final String label;
  final String value;
  final Widget? trailing;
  final Color? valueColor;
  final bool mono;
  final bool loading;
  final double skeletonWidth;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final baseValueStyle = AppTextStyle.footnote
        .of(context, emphasized: true)
        .copyWith(color: valueColor ?? cs.onSurface);
    final valueStyle = mono
        ? DriftlessFormat.mono(baseValueStyle)
        : DriftlessFormat.tabular(baseValueStyle);
    final valueSlotHeight = MediaQuery.textScalerOf(context)
        .scale(AppTextStyle.footnote.leading);

    final Widget rightContent;
    if (trailing case final customTrailing?) {
      rightContent = Align(
        alignment: Alignment.centerRight,
        child: value.isEmpty
            ? customTrailing
            : Row(
                mainAxisSize: MainAxisSize.min,
                spacing: AppSpacing.sm,
                children: [
                  Flexible(
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: valueStyle,
                    ),
                  ),
                  customTrailing,
                ],
              ),
      );
    } else {
      rightContent = SizedBox(
        height: valueSlotHeight,
        child: SkeletonSwap(
          loading: loading,
          alignment: Alignment.centerRight,
          skeleton: Align(
            alignment: Alignment.centerRight,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: skeletonWidth),
              child: SkeletonText(width: double.infinity, style: valueStyle),
            ),
          ),
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: valueStyle,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          spacing: AppSpacing.md,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.max(0.0, constraints.maxWidth * 0.55),
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            Expanded(child: rightContent),
          ],
        ),
      ),
    );
  }
}

/// Unified segmented control matching `prism_ui`'s [SegmentedControl] geometry,
/// expressing a locked/disabled state via semantic surface and text colors
/// rather than [Opacity].
class DriftlessSegmentedControl<T> extends StatelessWidget {
  const DriftlessSegmentedControl({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  static const double _height = 44;
  static const double _inset = 4;

  final List<(T, String)> segments;
  final T value;
  final ValueChanged<T> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (enabled) {
      return SegmentedControl<T>(
        segments: segments,
        value: value,
        onChanged: onChanged,
      );
    }

    final cs = context.colorScheme;
    final count = segments.length;
    final index = segments.indexWhere((segment) => segment.$1 == value);

    return Semantics(
      enabled: false,
      child: Container(
        height: _height,
        padding: const EdgeInsets.all(_inset),
        decoration: ShapeDecoration(
          color: context.raisedSurfaceLevel.colorOf(cs),
          shape: AppShape.full,
        ),
        child: Stack(
          children: [
            if (index >= 0)
              Align(
                alignment: AlignmentDirectional(
                  count == 1 ? 0 : index * 2 / (count - 1) - 1,
                  0,
                ),
                child: FractionallySizedBox(
                  widthFactor: 1 / count,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: SurfaceLevel.inset.colorOf(cs),
                      shape: AppShape.full,
                    ),
                  ),
                ),
              ),
            Row(
              children: [
                for (final (option, label) in segments)
                  Expanded(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                        ),
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.subheadline
                              .of(context, emphasized: option == value)
                              .copyWith(
                                color: option == value
                                    ? cs.onSurfaceVariant
                                    : cs.onSurfaceVariant.opacity60,
                              ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Solid-to-transparent page-surface backdrop behind a floating [AppBar].
/// Keeps scrolled content from showing through page titles while easing out
/// cleanly across the top content gap.
class FloatingBarScrim extends StatelessWidget {
  const FloatingBarScrim({
    super.key,
    required this.child,
    this.overhang = 12,
  });

  final Widget child;
  final double overhang;

  static const _fadeSteps = 8;

  Gradient _scrimOf(Color pageColor, double height) {
    final solidEnd = ((height - overhang - 8) / height).clamp(0.0, 0.92);
    final stops = <double>[0.0];
    final colors = <Color>[pageColor];
    for (var i = 0; i <= _fadeSteps; i++) {
      final t = i / _fadeSteps;
      stops.add(solidEnd + (1.0 - solidEnd) * t);
      colors.add(
        pageColor.withValues(alpha: 1.0 - Curves.easeInOut.transform(t)),
      );
    }
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: stops,
      colors: colors,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pageColor = SurfaceLevel.page.colorOf(context.colorScheme);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          bottom: -overhang,
          child: IgnorePointer(
            child: LayoutBuilder(
              builder: (_, constraints) {
                final height = constraints.maxHeight;
                if (height <= 0) return const SizedBox.shrink();
                return DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: _scrimOf(pageColor, height),
                  ),
                );
              },
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// Floating overlay banner for persistent error/warning notices that never
/// shift the underlying page layout.
class FloatingNoticeBanner extends StatelessWidget {
  const FloatingNoticeBanner({
    super.key,
    required this.message,
    this.onDismiss,
    this.warning = false,
  });

  final String message;
  final VoidCallback? onDismiss;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final fill = warning ? cs.warningContainer : cs.errorContainer;
    final foreground = warning ? cs.onWarningContainer : cs.onErrorContainer;
    final dotColor = warning ? cs.warning : cs.error;

    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.sm,
          onDismiss != null ? AppSpacing.sm : AppSpacing.lg,
          AppSpacing.sm,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          spacing: AppSpacing.md,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
              child: const SizedBox.square(dimension: 8),
            ),
            Expanded(
              child: Text(
                message,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.footnote
                    .of(context, emphasized: true)
                    .copyWith(color: foreground),
              ),
            ),
            if (onDismiss case final dismiss?)
              IconButton(
                tooltip: UiLocalizations.of(context).close,
                onPressed: dismiss,
                iconSize: 16,
                padding: const EdgeInsets.all(AppSpacing.sm),
                style: ButtonStyle.from(
                  foregroundColor: foreground,
                  minimumSize: const Size.square(44),
                ),
                icon: const GlyphIcon(Glyphs.close, size: 16),
              ),
          ],
        ),
      ),
    );

    if (LiquidGlassScope.of(context)) {
      return LiquidGlass(
        style: LiquidGlassStyle.banner(cs, fill: fill),
        borderRadius: AppRadius.xl,
        shadows: [
          BoxShadow(
            color: cs.shadow.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
        child: SurfaceScope(
          level: SurfaceLevel.floatingOf(cs),
          child: content,
        ),
      );
    }

    return Surface(
      color: fill,
      shadowColor: cs.shadow.withValues(alpha: 0.45),
      elevation: 3,
      shape: AppShape.xl,
      child: SurfaceScope(
        level: SurfaceLevel.floatingOf(cs),
        child: content,
      ),
    );
  }
}

/// Inline connection or diagnostic notice (used on non-dashboard views).
class InlineErrorCard extends StatelessWidget {
  const InlineErrorCard({
    super.key,
    required this.message,
    this.onDismiss,
    this.warning = false,
  });

  final String message;
  final VoidCallback? onDismiss;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final foreground = warning ? cs.onWarningContainer : cs.onErrorContainer;
    const padding = EdgeInsets.symmetric(
      horizontal: AppSpacing.lg,
      vertical: AppSpacing.md,
    );
    final content = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      spacing: AppSpacing.md,
      children: [
        Expanded(
          child: Text(
            message,
            style: AppTextStyle.footnote
                .of(context, emphasized: true)
                .copyWith(color: foreground),
          ),
        ),
        if (onDismiss case final dismiss?)
          IconButton(
            tooltip: UiLocalizations.of(context).close,
            onPressed: dismiss,
            iconSize: 16,
            padding: const EdgeInsets.all(AppSpacing.sm),
            style: ButtonStyle.from(
              foregroundColor: foreground,
              minimumSize: const Size.square(44),
            ),
            icon: const GlyphIcon(Glyphs.close, size: 16),
          ),
      ],
    );
    return warning
        ? DecoratedBox(
            decoration: ShapeDecoration(
              color: cs.warningContainer,
              shape: AppShape.xl,
            ),
            child: Padding(padding: padding, child: content),
          )
        : Card(
            inert: true,
            isError: true,
            radius: AppCorner.xl,
            padding: padding,
            child: content,
          );
  }
}

/// Hairline inset divider for separating rows inside a `SectionCard`.
class CardRowDivider extends StatelessWidget {
  const CardRowDivider({super.key, this.indent = AppSpacing.lg});

  final double indent;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: indent),
      child: const Divider(height: 1, thickness: 0.6),
    );
  }
}

/// Shared grouped navigation/action row inside a [SectionCard] with an optional
/// neutral leading glyph badge, title, optional subtitle/trailing widget, and
/// optional disclosure chevron.
class DriftlessNavRow extends StatelessWidget {
  const DriftlessNavRow({
    super.key,
    this.glyph,
    required this.title,
    this.subtitle,
    this.trailing,
    this.showChevron = true,
    required this.minHeight,
    required this.onPressed,
  });

  final Glyph? glyph;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool showChevron;
  final double minHeight;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final chevron = showChevron
        ? GlyphIcon(
            Glyphs.chevronForward,
            size: 18,
            color: cs.onSurfaceVariant,
          )
        : null;
    final Widget? rowTrailing = switch ((trailing, chevron)) {
      (null, null) => null,
      (final t?, null) => t,
      (null, final c?) => c,
      (final t?, final c?) => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: AppSpacing.sm,
        children: [Flexible(child: t), c],
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      child: PressSurface(
        fill: Colors.transparent,
        shape: AppShape.md,
        minimum: BoxConstraints(minHeight: minHeight),
        onPressed: onPressed,
        child: ListRow(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          minVerticalPadding: AppSpacing.sm,
          minHeight: minHeight,
          leading: glyph == null
              ? null
              : DecoratedBox(
                  decoration: ShapeDecoration(
                    color: SurfaceLevel.block.colorOf(cs),
                    shape: AppShape.md,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    child: GlyphIcon(
                      glyph!,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: subtitle == null
              ? null
              : Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: rowTrailing,
        ),
      ),
    );
  }
}

/// Compact single-line notice displayed on Android when output is routed over
/// Bluetooth (A2DP / SCO / LE Audio).
class BluetoothRouteWarningCard extends StatelessWidget {
  const BluetoothRouteWarningCard({
    super.key,
    required this.routeName,
  });

  final String routeName;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: cs.warningContainer,
        shape: AppShape.xl,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Row(
          spacing: AppSpacing.md,
          children: [
            GlyphIcon(
              DriftlessGlyphs.bluetooth,
              size: 16,
              color: cs.onWarningContainer,
            ),
            Expanded(
              child: Text(
                '蓝牙输出（$routeName）延迟较高',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.footnote
                    .of(context, emphasized: true)
                    .copyWith(color: cs.onWarningContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum NoticeTone { neutral, warning, success }

/// Quiet inline notice banner with a leading status dot and optional trailing
/// action button. Stacks the action neatly below the message on narrow widths
/// or enlarged text scales so it never overflows.
class QuietNoticeBox extends StatelessWidget {
  const QuietNoticeBox({
    super.key,
    required this.message,
    this.tone = NoticeTone.neutral,
    this.action,
  });

  final String message;
  final NoticeTone tone;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final (bg, fg, dotColor) = switch (tone) {
      NoticeTone.neutral => (
        SurfaceLevel.inset.colorOf(cs),
        cs.onSurface,
        cs.primary,
      ),
      NoticeTone.warning => (
        cs.warningContainer,
        cs.onWarningContainer,
        cs.warning,
      ),
      NoticeTone.success => (
        cs.successContainer,
        cs.onSuccessContainer,
        cs.success,
      ),
    };

    final dot = DecoratedBox(
      decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
      child: const SizedBox.square(dimension: 6),
    );
    final text = Text(
      message,
      style: AppTextStyle.footnote
          .of(context, emphasized: tone == NoticeTone.warning)
          .copyWith(color: fg, height: 1.4),
    );

    final Widget content;
    if (action case final trailingAction?) {
      content = LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(1.0);
          final inlineThreshold = textScale > 1.15 ? 460.0 : 380.0;
          if (constraints.maxWidth >= inlineThreshold) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              spacing: AppSpacing.md,
              children: [
                dot,
                Expanded(child: text),
                trailingAction,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.sm,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.sm,
                children: [
                  Padding(padding: const EdgeInsets.only(top: 6), child: dot),
                  Expanded(child: text),
                ],
              ),
              Align(alignment: Alignment.centerRight, child: trailingAction),
            ],
          );
        },
      );
    } else {
      content = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: AppSpacing.sm,
        children: [
          dot,
          Expanded(child: text),
        ],
      );
    }

    return DecoratedBox(
      decoration: ShapeDecoration(color: bg, shape: AppShape.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm + 2,
        ),
        child: content,
      ),
    );
  }
}
