import 'package:flutter/widgets.dart';

/// Background-less Driftless product logo (Concept S: Faceted Monogram D).
///
/// Built from a 90-degree straight vertical stem, a crisp vertical gap, and a
/// 45-degree double-chamfered zero-radius D-shell in a single dual-surface
/// blue palette ("Indigo Cobalt & Arctic Cerulean", WCAG >= 3:1 on both
/// `#FFFFFF` and `#161B24` without a plate):
/// - **Stem**: `#4B6EE0` -> `#4162CE` (indigo cobalt)
/// - **Shell**: `#229CD6` -> `#197FBA` (arctic cerulean)
///
/// Geometry and stops mirror `assets/brand/driftless-logo.svg` and
/// `scripts/generate-icons.ps1` 1:1 on the normalized 1024×1024 master grid.
class DriftlessLogo extends StatelessWidget {
  const DriftlessLogo({super.key, this.size = 24});

  final double size;

  static const List<Color> stemGradient = [
    Color(0xFF4B6EE0),
    Color(0xFF4162CE),
  ];

  static const List<Color> shellGradient = [
    Color(0xFF229CD6),
    Color(0xFF197FBA),
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: const CustomPaint(painter: _DriftlessLogoPainter()),
    );
  }
}

class _DriftlessLogoPainter extends CustomPainter {
  const _DriftlessLogoPainter();

  static const double _master = 1024.0;
  static const double _markTop = 98.0 / _master;
  static const double _markBot = 926.0 / _master;

  static const double _stemLeft = 125.0 / _master;
  static const double _stemRight = 314.0 / _master;

  static const double _shellLeft = 395.0 / _master;
  static const double _shellRight = 899.0 / _master;

  static const List<(double x, double y)> _shellPoints = [
    (395.0 / _master, 98.0 / _master),
    (633.5 / _master, 98.0 / _master),
    (899.0 / _master, 363.5 / _master),
    (899.0 / _master, 660.5 / _master),
    (633.5 / _master, 926.0 / _master),
    (395.0 / _master, 926.0 / _master),
    (395.0 / _master, 741.5 / _master),
    (557.0 / _master, 741.5 / _master),
    (714.5 / _master, 584.0 / _master),
    (714.5 / _master, 440.0 / _master),
    (557.0 / _master, 282.5 / _master),
    (395.0 / _master, 282.5 / _master),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final dim = size.shortestSide;
    if (dim <= 0) return;

    final dx = (size.width - dim) / 2;
    final dy = (size.height - dim) / 2;

    final paint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.fill;

    // 1. 90-degree straight left stem (indigo cobalt vertical gradient)
    final stemRect = Rect.fromLTRB(
      dx + _stemLeft * dim,
      dy + _markTop * dim,
      dx + _stemRight * dim,
      dy + _markBot * dim,
    );
    paint.shader = const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: DriftlessLogo.stemGradient,
    ).createShader(stemRect);
    canvas.drawRect(stemRect, paint);

    // 2. 45-degree double-chamfered zero-radius D-shell (arctic cerulean gradient)
    final shellPath = Path();
    for (var i = 0; i < _shellPoints.length; i++) {
      final (nx, ny) = _shellPoints[i];
      final px = dx + nx * dim;
      final py = dy + ny * dim;
      if (i == 0) {
        shellPath.moveTo(px, py);
      } else {
        shellPath.lineTo(px, py);
      }
    }
    shellPath.close();

    final shellBounds = Rect.fromLTRB(
      dx + _shellLeft * dim,
      dy + _markTop * dim,
      dx + _shellRight * dim,
      dy + _markBot * dim,
    );
    paint.shader = const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: DriftlessLogo.shellGradient,
    ).createShader(shellBounds);
    canvas.drawPath(shellPath, paint);
  }

  @override
  bool shouldRepaint(covariant _DriftlessLogoPainter oldDelegate) => false;
}
