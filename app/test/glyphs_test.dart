import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:driftless/src/ui/glyphs.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/icons/icons.dart';

Future<ui.Image> _renderGlyph(Glyph glyph, {required double fill, int size = 96}) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  GlyphPainter(
    glyph: glyph,
    fill: fill,
    color: const Color(0xFFFFFFFF),
  ).paint(canvas, Size.square(size.toDouble()));
  final picture = recorder.endRecording();
  return picture.toImage(size, size);
}

int _alphaAt(ByteData rgba, int width, double gridX, double gridY) {
  final scale = width / Glyph.size;
  final px = (gridX * scale).round().clamp(0, width - 1);
  final py = (gridY * scale).round().clamp(0, width - 1);
  return rgba.getUint8((py * width + px) * 4 + 3);
}

void main() {
  test('DriftlessGlyphs.sliders tracks stop outside knob circles', () {
    final circles = DriftlessGlyphs.sliders.shapes
        .whereType<GlyphCircle>()
        .toList();
    final tracks = DriftlessGlyphs.sliders.shapes
        .whereType<GlyphPolyline>()
        .toList();

    expect(circles, hasLength(2));
    expect(tracks, hasLength(4));

    for (final track in tracks) {
      expect(track.role, GlyphRole.line);
      expect(track.vertices, hasLength(2));
      final a = track.vertices.first;
      final b = track.vertices.last;
      expect(a.y, closeTo(b.y, 1e-6));
      final minX = a.x < b.x ? a.x : b.x;
      final maxX = a.x > b.x ? a.x : b.x;

      for (final knob in circles) {
        if ((knob.y - a.y).abs() < 1e-3) {
          // Track segment must stay completely on one side of the knob circle.
          final leftOfKnob = maxX <= knob.x - knob.radius + 1e-6;
          final rightOfKnob = minX >= knob.x + knob.radius - 1e-6;
          expect(
            leftOfKnob || rightOfKnob,
            isTrue,
            reason:
                'Track [$minX..$maxX] at y=${a.y} crosses knob (${knob.x}, ${knob.y}, r=${knob.radius})',
          );
        }
      }
    }
  });

  testWidgets('DriftlessGlyphs.sliders renders hollow knobs at fill=0 and solid knobs at fill=1', (
    tester,
  ) async {
    const size = 96;

    final outlineImage = await tester.runAsync(
      () => _renderGlyph(DriftlessGlyphs.sliders, fill: 0, size: size),
    );
    final outlineBytes = await tester.runAsync(
      () => outlineImage!.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    outlineImage!.dispose();

    final filledImage = await tester.runAsync(
      () => _renderGlyph(DriftlessGlyphs.sliders, fill: 1, size: size),
    );
    final filledBytes = await tester.runAsync(
      () => filledImage!.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    filledImage!.dispose();

    final circles = DriftlessGlyphs.sliders.shapes
        .whereType<GlyphCircle>()
        .toList();

    for (final knob in circles) {
      // Hollow center at fill=0: track must not pass through the knob interior.
      expect(
        _alphaAt(outlineBytes!, size, knob.x, knob.y),
        equals(0),
        reason: 'Knob center (${knob.x}, ${knob.y}) should be clear at fill=0',
      );
      // Knob stroke top/bottom should be painted at fill=0.
      expect(
        _alphaAt(outlineBytes, size, knob.x, knob.y - knob.radius),
        greaterThan(200),
      );
      expect(
        _alphaAt(outlineBytes, size, knob.x, knob.y + knob.radius),
        greaterThan(200),
      );
      // Filled center at fill=1: body role fills cleanly.
      expect(
        _alphaAt(filledBytes!, size, knob.x, knob.y),
        equals(255),
        reason: 'Knob center (${knob.x}, ${knob.y}) should be filled at fill=1',
      );
    }

    // Tracks on both sides of each knob are painted.
    expect(_alphaAt(outlineBytes!, size, 4.5, 7.5), greaterThan(200));
    expect(_alphaAt(outlineBytes, size, 16.0, 7.5), greaterThan(200));
    expect(_alphaAt(outlineBytes, size, 8.0, 16.5), greaterThan(200));
    expect(_alphaAt(outlineBytes, size, 19.5, 16.5), greaterThan(200));
  });
}
