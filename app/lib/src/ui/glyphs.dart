import 'dart:math' as math;

import 'package:prism_ui/icons/icons.dart';

/// Custom stroke glyphs crafted on prism_ui's 24×24 grid (1.8px stroke,
/// rounded caps/joins, animated fill & detail cutouts).
abstract final class DriftlessGlyphs {
  /// Dashboard bento grid (3 superellipse tiles + 1 live status circle).
  static const dashboard = Glyph([
    GlyphBox(3.5, 3.5, 10.75, 10.75, 2.2),
    GlyphCircle(17.1, 7.1, 3.65),
    GlyphBox(3.5, 13.25, 10.75, 20.5, 2.2),
    GlyphBox(13.25, 13.25, 20.5, 20.5, 2.2),
  ]);

  /// Diagnostics monitor with live pulse waveform cutout.
  static const diagnostics = Glyph([
    GlyphBox(3.2, 4.2, 20.8, 19.8, 4.0),
    GlyphPolyline([
      GlyphVertex(6.2, 12.2),
      GlyphVertex(8.9, 12.2),
      GlyphVertex(10.6, 8.2, 0.5),
      GlyphVertex(13.3, 15.8, 0.5),
      GlyphVertex(15.1, 12.2),
      GlyphVertex(17.8, 12.2),
    ], role: GlyphRole.detail),
  ]);

  /// Appearance palette card with pigment dots.
  static const appearance = Glyph([
    GlyphPath(
      'M12 21A1 1 0 0 1 12 3A9 8.1 0 0 1 21 11.1A4.5 4.5 0 0 1 16.5 15.6H14.475'
      'A1.575 1.575 0 0 0 13.215 18.12L13.485 18.48A1.575 1.575 0 0 1 12.225 21Z',
    ),
    GlyphCircle(13.35, 7.05, 0.9, role: GlyphRole.detail, solid: true),
    GlyphCircle(16.95, 10.65, 0.9, role: GlyphRole.detail, solid: true),
    GlyphCircle(7.05, 12.45, 0.9, role: GlyphRole.detail, solid: true),
    GlyphCircle(8.85, 7.95, 0.9, role: GlyphRole.detail, solid: true),
  ]);

  /// Rounded play triangle for hero start action.
  static const play = Glyph([
    GlyphPolyline([
      GlyphVertex(7.4, 5.2, 1.6),
      GlyphVertex(19.2, 12.0, 1.6),
      GlyphVertex(7.4, 18.8, 1.6),
    ], closed: true),
  ]);

  /// Rounded stop square for hero stop action.
  static const stop = Glyph([GlyphBox(6.2, 6.2, 17.8, 17.8, 2.8)]);

  /// Refresh circular arrow.
  static const refresh = Glyph([
    // 270° clockwise arc that sweeps into a short tail, ending at the arrowhead's corner.
    // Open strokes: `line` role so a filled icon theme (tonal buttons) never fills them.
    GlyphPath(
      'M20.1 12A8.1 8.1 0 1 1 12 3.9C14.268 3.9 16.437 4.8 18.066 6.366L20.1 8.4',
      role: GlyphRole.line,
    ),
    // L-shaped arrowhead (corner at the tail end, legs up and left).
    GlyphPath('M20.1 3.9V8.4H15.6', role: GlyphRole.line),
  ]);

  /// End-to-end latency gauge / stopwatch.
  static const latency = Glyph([
    GlyphCircle(12, 12.6, 7.8, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9.4, 2.8),
      GlyphVertex(14.6, 2.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12, 12.6),
      GlyphVertex(15.6, 9.4),
    ], role: GlyphRole.line),
    GlyphCircle(12, 12.6, 1.1, role: GlyphRole.line, solid: true),
  ]);

  /// Audio level waveform bars.
  static const waveform = Glyph([
    GlyphPolyline([
      GlyphVertex(4.5, 10.0),
      GlyphVertex(4.5, 14.0),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(8.25, 6.5),
      GlyphVertex(8.25, 17.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.0, 4.0),
      GlyphVertex(12.0, 20.0),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(15.75, 7.5),
      GlyphVertex(15.75, 16.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(19.5, 10.0),
      GlyphVertex(19.5, 14.0),
    ], role: GlyphRole.line),
  ]);

  /// Buffer / tuning horizontal sliders.
  /// Track segments terminate cleanly at each knob's stroke centerline so the
  /// horizontal rails never cross through the hollow knob circles.
  static const sliders = Glyph([
    GlyphPolyline([
      GlyphVertex(3.8, 7.5),
      GlyphVertex(6.7, 7.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(11.7, 7.5),
      GlyphVertex(20.2, 7.5),
    ], role: GlyphRole.line),
    GlyphCircle(9.2, 7.5, 2.5, role: GlyphRole.body),
    GlyphPolyline([
      GlyphVertex(3.8, 16.5),
      GlyphVertex(12.3, 16.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(17.3, 16.5),
      GlyphVertex(20.2, 16.5),
    ], role: GlyphRole.line),
    GlyphCircle(14.8, 16.5, 2.5, role: GlyphRole.body),
  ]);

  /// Network / LAN broadcast arcs.
  static const network = Glyph([
    GlyphCircle(12, 17.5, 1.5, role: GlyphRole.line, solid: true),
    GlyphArc(12, 17.5, 5.2, -math.pi * 0.78, math.pi * 0.56, role: GlyphRole.line),
    GlyphArc(12, 17.5, 9.2, -math.pi * 0.80, math.pi * 0.60, role: GlyphRole.line),
    GlyphArc(12, 17.5, 13.2, -math.pi * 0.76, math.pi * 0.52, role: GlyphRole.line),
  ]);

  /// Link / target endpoint.
  static const link = Glyph([
    GlyphPath(
      'M10 13A5 5 0 0 0 17.54 13.54L20.54 10.54A5 5 0 0 0 13.47 3.47L11.75 5.18',
      role: GlyphRole.line,
    ),
    GlyphPath(
      'M14 11A5 5 0 0 0 6.46 10.46L3.46 13.46A5 5 0 0 0 10.53 20.53L12.24 18.82',
      role: GlyphRole.line,
    ),
  ]);

  /// Hardware / audio chip probe.
  static const hardware = Glyph([
    GlyphBox(6.2, 6.2, 17.8, 17.8, 2.6),
    GlyphBox(9.8, 9.8, 14.2, 14.2, 1.0, role: GlyphRole.detail),
    GlyphPolyline([GlyphVertex(9.5, 3.2), GlyphVertex(9.5, 6.2)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(14.5, 3.2), GlyphVertex(14.5, 6.2)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(9.5, 17.8), GlyphVertex(9.5, 20.8)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(14.5, 17.8), GlyphVertex(14.5, 20.8)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(3.2, 9.5), GlyphVertex(6.2, 9.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(3.2, 14.5), GlyphVertex(6.2, 14.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(17.8, 9.5), GlyphVertex(20.8, 9.5)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(17.8, 14.5), GlyphVertex(20.8, 14.5)], role: GlyphRole.line),
  ]);

  /// Sparkle for dynamic Material You color & Liquid Glass.
  static const sparkle = Glyph([
    GlyphPath(
      'M12 3.2C12.6 8.2 15.8 11.4 20.8 12C15.8 12.6 12.6 15.8 12 20.8'
      'C11.4 15.8 8.2 12.6 3.2 12C8.2 11.4 11.4 8.2 12 3.2Z',
    ),
  ]);

  /// Sun / brightness / theme mode icon.
  static const brightness = Glyph([
    GlyphCircle(12, 12, 4.2),
    GlyphPolyline([GlyphVertex(12, 3.2), GlyphVertex(12, 5.2)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(12, 18.8), GlyphVertex(12, 20.8)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(3.2, 12), GlyphVertex(5.2, 12)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(18.8, 12), GlyphVertex(20.8, 12)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(5.8, 5.8), GlyphVertex(7.2, 7.2)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(16.8, 16.8), GlyphVertex(18.2, 18.2)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(18.2, 5.8), GlyphVertex(16.8, 7.2)], role: GlyphRole.line),
    GlyphPolyline([GlyphVertex(7.2, 16.8), GlyphVertex(5.8, 18.2)], role: GlyphRole.line),
  ]);

  /// Telemetry / gauge summary icon.
  static const telemetry = Glyph([
    GlyphBox(3.5, 4.5, 20.5, 19.5, 3.2),
    GlyphPolyline([
      GlyphVertex(7.5, 15.5),
      GlyphVertex(7.5, 12.0),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(12.0, 15.5),
      GlyphVertex(12.0, 8.8),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(16.5, 15.5),
      GlyphVertex(16.5, 10.6),
    ], role: GlyphRole.detail),
  ]);

  /// Shield with inner lock for Noise XX encryption & pairing security.
  static const shieldLock = Glyph([
    GlyphPath(
      'M12 3.2L19.2 5.9V11.5C19.2 15.9 16.2 19.5 12 20.8'
      'C7.8 19.5 4.8 15.9 4.8 11.5V5.9L12 3.2Z',
    ),
    GlyphBox(9.4, 11.6, 14.6, 15.6, 1.0, role: GlyphRole.detail),
    GlyphPath(
      'M10.4 11.6V10.1A1.6 1.6 0 0 1 13.6 10.1V11.6',
      role: GlyphRole.detail,
    ),
  ]);

  /// Bluetooth rune for Android audio route latency warning.
  static const bluetooth = Glyph([
    GlyphPolyline([
      GlyphVertex(7.4, 7.6),
      GlyphVertex(16.6, 16.4),
      GlyphVertex(12.0, 20.4),
      GlyphVertex(12.0, 3.6),
      GlyphVertex(16.6, 7.6),
      GlyphVertex(7.4, 16.4),
    ], role: GlyphRole.line),
  ]);

  /// Concentric scan rings with a centre dot for LAN discovery.
  static const radar = Glyph([
    GlyphCircle(12, 12, 8.6, role: GlyphRole.line),
    GlyphCircle(12, 12, 4.4, role: GlyphRole.line),
    GlyphCircle(12, 12, 1.3, role: GlyphRole.line, solid: true),
  ]);

  /// Minimal trash bin for revoking a trusted peer.
  static const trash = Glyph([
    GlyphPolyline([
      GlyphVertex(4.4, 6.6),
      GlyphVertex(19.6, 6.6),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9.4, 6.6),
      GlyphVertex(9.4, 4.8, 0.8),
      GlyphVertex(14.6, 4.8, 0.8),
      GlyphVertex(14.6, 6.6),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(6.4, 6.6),
      GlyphVertex(7.3, 19.0, 1.6),
      GlyphVertex(16.7, 19.0, 1.6),
      GlyphVertex(17.6, 6.6),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(10.2, 10.6),
      GlyphVertex(10.2, 15.4),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(13.8, 10.6),
      GlyphVertex(13.8, 15.4),
    ], role: GlyphRole.line),
  ]);

  /// Minimalist 6-tooth gear cog for the top-level Settings tab.
  static const settings = Glyph([
    GlyphPolyline([
      GlyphVertex(10.3, 3.4, 0.9),
      GlyphVertex(13.7, 3.4, 0.9),
      GlyphVertex(14.4, 6.2, 0.7),
      GlyphVertex(15.9, 7.0, 0.7),
      GlyphVertex(18.6, 6.2, 0.9),
      GlyphVertex(20.3, 9.1, 0.9),
      GlyphVertex(18.2, 11.1, 0.7),
      GlyphVertex(18.2, 12.9, 0.7),
      GlyphVertex(20.3, 14.9, 0.9),
      GlyphVertex(18.6, 17.8, 0.9),
      GlyphVertex(15.9, 17.0, 0.7),
      GlyphVertex(14.4, 17.8, 0.7),
      GlyphVertex(13.7, 20.6, 0.9),
      GlyphVertex(10.3, 20.6, 0.9),
      GlyphVertex(9.6, 17.8, 0.7),
      GlyphVertex(8.1, 17.0, 0.7),
      GlyphVertex(5.4, 17.8, 0.9),
      GlyphVertex(3.7, 14.9, 0.9),
      GlyphVertex(5.8, 12.9, 0.7),
      GlyphVertex(5.8, 11.1, 0.7),
      GlyphVertex(3.7, 9.1, 0.9),
      GlyphVertex(5.4, 6.2, 0.9),
      GlyphVertex(8.1, 7.0, 0.7),
      GlyphVertex(9.6, 6.2, 0.7),
    ], closed: true),
    GlyphCircle(12.0, 12.0, 2.8, role: GlyphRole.detail),
  ]);

  /// Five-pointed star for preferred default trusted device badge/toggle.
  static const star = Glyph([
    GlyphPolyline([
      GlyphVertex(12.0, 3.7, 0.9),
      GlyphVertex(14.2, 9.2, 0.4),
      GlyphVertex(20.2, 9.6, 0.9),
      GlyphVertex(15.6, 13.5, 0.4),
      GlyphVertex(17.1, 19.3, 0.9),
      GlyphVertex(12.0, 16.1, 0.4),
      GlyphVertex(6.9, 19.3, 0.9),
      GlyphVertex(8.4, 13.5, 0.4),
      GlyphVertex(3.8, 9.6, 0.9),
      GlyphVertex(9.8, 9.2, 0.4),
    ], closed: true),
  ]);

  /// Disclosure chevron for Settings sub-page navigation rows.
  static const chevronRight = Glyph([
    GlyphPolyline([
      GlyphVertex(9.4, 5.8),
      GlyphVertex(15.6, 12.0, 0.8),
      GlyphVertex(9.4, 18.2),
    ], role: GlyphRole.line),
  ]);

  /// AppBar back arrow for secondary Settings sub-pages.
  static const back = Glyph([
    GlyphPolyline([
      GlyphVertex(11.4, 5.8),
      GlyphVertex(5.2, 12.0, 0.8),
      GlyphVertex(11.4, 18.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(6.0, 12.0),
      GlyphVertex(19.0, 12.0),
    ], role: GlyphRole.line),
  ]);

  /// Desktop monitor with bottom tray indicator for Windows desktop & tray settings.
  static const desktopTray = Glyph([
    GlyphBox(3.4, 4.4, 20.6, 16.0, 2.6),
    GlyphPolyline([
      GlyphVertex(7.0, 12.8),
      GlyphVertex(12.8, 12.8),
    ], role: GlyphRole.detail),
    GlyphCircle(16.6, 12.8, 1.05, role: GlyphRole.detail, solid: true),
    GlyphPolyline([
      GlyphVertex(12.0, 16.0),
      GlyphVertex(12.0, 19.6),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(8.0, 19.6),
      GlyphVertex(16.0, 19.6),
    ], role: GlyphRole.line),
  ]);

  /// USB trident glyph for wired ultra-low-latency streaming mode.
  static const usb = Glyph([
    GlyphCircle(12.0, 19.4, 1.6, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.0, 17.8),
      GlyphVertex(12.0, 4.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9.4, 6.8),
      GlyphVertex(12.0, 3.8, 0.4),
      GlyphVertex(14.6, 6.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.0, 15.6),
      GlyphVertex(7.0, 12.8, 1.2),
      GlyphVertex(7.0, 10.4),
    ], role: GlyphRole.line),
    GlyphCircle(7.0, 8.8, 1.6, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.0, 14.0),
      GlyphVertex(17.0, 11.4, 1.2),
      GlyphVertex(17.0, 10.2),
    ], role: GlyphRole.line),
    GlyphBox(15.1, 6.6, 18.9, 10.2, 0.9, role: GlyphRole.line),
  ]);

  /// Info circle for the About entry and app information.
  static const info = Glyph([
    GlyphCircle(12.0, 12.0, 8.6),
    GlyphCircle(12.0, 8.2, 1.0, role: GlyphRole.detail, solid: true),
    GlyphPolyline([
      GlyphVertex(12.0, 11.4),
      GlyphVertex(12.0, 16.0),
    ], role: GlyphRole.detail),
  ]);

  /// Downward tray-arrow icon for downloading updates.
  static const download = Glyph([
    GlyphPolyline([
      GlyphVertex(12.0, 3.8),
      GlyphVertex(12.0, 14.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(8.2, 10.7),
      GlyphVertex(12.0, 14.5, 0.4),
      GlyphVertex(15.8, 10.7),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4.5, 13.8),
      GlyphVertex(4.5, 18.8, 1.8),
      GlyphVertex(19.5, 18.8, 1.8),
      GlyphVertex(19.5, 13.8),
    ], role: GlyphRole.line),
  ]);

  /// Document / release notes page glyph.
  static const document = Glyph([
    GlyphBox(5.2, 3.6, 18.8, 20.4, 2.6),
    GlyphPolyline([
      GlyphVertex(8.8, 8.8),
      GlyphVertex(15.2, 8.8),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(8.8, 12.4),
      GlyphVertex(15.2, 12.4),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(8.8, 16.0),
      GlyphVertex(12.8, 16.0),
    ], role: GlyphRole.detail),
  ]);

  /// Speech bubble glyph for issue reports and feedback.
  static const feedback = Glyph([
    GlyphPath(
      'M5.2 4.6H18.8A2.2 2.2 0 0 1 21 6.8V15.4A2.2 2.2 0 0 1 18.8 17.6'
      'H10.6L6.2 20.8V17.6H5.2A2.2 2.2 0 0 1 3 15.4V6.8A2.2 2.2 0 0 1 5.2 4.6Z',
    ),
    GlyphPolyline([
      GlyphVertex(8.0, 9.6),
      GlyphVertex(16.0, 9.6),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(8.0, 12.8),
      GlyphVertex(13.2, 12.8),
    ], role: GlyphRole.detail),
  ]);

  /// Horizontal bar for the custom desktop title bar minimize button.
  static const windowMinimize = Glyph([
    GlyphPolyline([
      GlyphVertex(6.0, 12.0),
      GlyphVertex(18.0, 12.0),
    ], role: GlyphRole.line),
  ]);

  /// Rounded square for the custom desktop title bar maximize button.
  static const windowMaximize = Glyph([
    GlyphBox(6.0, 6.0, 18.0, 18.0, 2.0, role: GlyphRole.line),
  ]);

  /// Layered window frames for the custom desktop title bar restore button.
  static const windowRestore = Glyph([
    GlyphBox(5.2, 8.8, 15.2, 18.8, 1.8, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(8.8, 7.9),
      GlyphVertex(8.8, 5.2, 1.5),
      GlyphVertex(18.8, 5.2, 1.8),
      GlyphVertex(18.8, 15.2, 1.5),
      GlyphVertex(16.1, 15.2),
    ], role: GlyphRole.line),
  ]);

  /// Over-ear headphones for audio endpoint detection and auto-stop controls.
  static const headphones = Glyph([
    GlyphArc(12.0, 11.8, 7.6, math.pi, math.pi, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4.4, 11.8),
      GlyphVertex(4.4, 14.7),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(19.6, 11.8),
      GlyphVertex(19.6, 14.7),
    ], role: GlyphRole.line),
    GlyphBox(4.4, 13.0, 8.2, 19.4, 1.7, role: GlyphRole.line),
    GlyphBox(15.8, 13.0, 19.6, 19.4, 1.7, role: GlyphRole.line),
  ]);

  /// Speaker with cross mark for local mute quick toggle.
  static const volumeOff = Glyph([
    GlyphPolyline([
      GlyphVertex(3.8, 9.4, 1.0),
      GlyphVertex(7.4, 9.4),
      GlyphVertex(12.2, 5.4, 0.8),
      GlyphVertex(12.2, 18.6, 0.8),
      GlyphVertex(7.4, 14.6),
      GlyphVertex(3.8, 14.6, 1.0),
    ], closed: true, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(15.6, 9.4),
      GlyphVertex(20.4, 14.6),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(20.4, 9.4),
      GlyphVertex(15.6, 14.6),
    ], role: GlyphRole.line),
  ]);
}
