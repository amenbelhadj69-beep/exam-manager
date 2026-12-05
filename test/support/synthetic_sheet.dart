import 'dart:math' as math;

import 'package:exam_manager_flutter/services/omr/homography.dart';
import 'package:exam_manager_flutter/services/sheet_layout.dart';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

enum TickStyle { fill, cross, light }

/// Draws an answer grid exactly like the printed one (same SheetLayout), then
/// "photographs" it with an optional rotation / perspective / noise.
img.Image drawSyntheticGrid({
  required String examId,
  required int version,
  required Map<int, Map<int, TickStyle>> ticks, // question -> option -> style
  double pxPerMm = 12,
}) {
  const margin = 8.0;
  final w = ((SheetLayout.frameW + 2 * margin) * pxPerMm).round();
  final h = ((SheetLayout.frameH + 2 * margin) * pxPerMm).round();
  final im = img.Image(width: w, height: h, numChannels: 3);
  img.fill(im, color: img.ColorRgb8(245, 245, 240));
  final black = img.ColorRgb8(15, 15, 15);
  final ink = img.ColorRgb8(30, 40, 120); // blue pen
  int X(double mm) => ((mm + margin) * pxPerMm).round();

  // Corner squares.
  for (final (cx, cy) in const [
    (0.0, 0.0),
    (SheetLayout.frameW, 0.0),
    (SheetLayout.frameW, SheetLayout.frameH),
    (0.0, SheetLayout.frameH)
  ]) {
    const s = SheetLayout.markerSize / 2;
    img.fillRect(im, x1: X(cx - s), y1: X(cy - s), x2: X(cx + s), y2: X(cy + s), color: black);
  }

  // QR code.
  final qr = Encoder.encode(SheetLayout.qrPayload(examId, version), ErrorCorrectionLevel.m);
  final m = qr.matrix!;
  const quiet = 1.0; // pdf widget draws modules over the whole size
  final module = (SheetLayout.qrSize - 2 * quiet) / m.width;
  for (var y = 0; y < m.height; y++) {
    for (var x = 0; x < m.width; x++) {
      if (m.get(x, y) == 1) {
        final x0 = SheetLayout.qrLeft + quiet + x * module;
        final y0 = SheetLayout.qrTop + quiet + y * module;
        img.fillRect(im, x1: X(x0), y1: X(y0), x2: X(x0 + module) - 1, y2: X(y0 + module) - 1, color: black);
      }
    }
  }

  // Boxes.
  for (var q = 0; q < 20; q++) {
    for (var o = 0; o < 4; o++) {
      final (cx, cy) = SheetLayout.boxCenter(q, o);
      const s = SheetLayout.boxSize / 2;
      img.drawRect(im, x1: X(cx - s), y1: X(cy - s), x2: X(cx + s), y2: X(cy + s), color: black, thickness: 3);
      final style = ticks[q]?[o];
      if (style == TickStyle.fill) {
        img.fillRect(im, x1: X(cx - s + .3), y1: X(cy - s + .3), x2: X(cx + s - .3), y2: X(cy + s - .3), color: ink);
      } else if (style == TickStyle.cross) {
        img.drawLine(im, x1: X(cx - s + .4), y1: X(cy - s + .4), x2: X(cx + s - .4), y2: X(cy + s - .4), color: ink, thickness: 6);
        img.drawLine(im, x1: X(cx + s - .4), y1: X(cy - s + .4), x2: X(cx - s + .4), y2: X(cy + s - .4), color: ink, thickness: 6);
      } else if (style == TickStyle.light) {
        // A short, light pencil stroke: neither clearly ticked nor empty.
        img.drawLine(im, x1: X(cx - .7), y1: X(cy), x2: X(cx + .5), y2: X(cy + .2), color: img.ColorRgb8(110, 110, 115), thickness: 4);
      }
    }
  }
  return im;
}

/// Simulates a phone photo: perspective, rotation, darker light, noise, blur.
img.Image photograph(img.Image sheet,
    {double rotateDeg = 0, double skew = 0, int seed = 1, double noise = 8, bool blur = true}) {
  final w = sheet.width, h = sheet.height;
  final outW = (w * 1.35).round(), outH = (h * 1.35).round();
  final rnd = math.Random(seed);
  final a = rotateDeg * math.pi / 180;
  final cx = outW / 2, cy = outH / 2;
  (double, double) place(double x, double y) {
    final dx = x - w / 2, dy = y - h / 2;
    return (cx + dx * math.cos(a) - dy * math.sin(a), cy + dx * math.sin(a) + dy * math.cos(a));
  }

  final dst = [
    place(0 + skew * w, 0),
    place(w.toDouble() - skew * w, 0),
    place(w.toDouble(), h.toDouble()),
    place(0, h.toDouble()),
  ];
  final src = [(0.0, 0.0), (w.toDouble(), 0.0), (w.toDouble(), h.toDouble()), (0.0, h.toDouble())];
  final inv = Homography.fromPoints(dst, src)!;
  final out = img.Image(width: outW, height: outH, numChannels: 3);
  for (var y = 0; y < outH; y++) {
    for (var x = 0; x < outW; x++) {
      final (sx, sy) = inv.map(x.toDouble(), y.toDouble());
      // Uneven light: darker towards the right.
      final light = 0.75 + 0.2 * (1 - x / outW);
      int v;
      if (sx < 0 || sy < 0 || sx >= w || sy >= h) {
        v = 90; // table
        out.setPixelRgb(x, y, v, v - 10, v - 20);
        continue;
      }
      final p = sheet.getPixel(sx.toInt(), sy.toInt());
      final n = (rnd.nextDouble() - 0.5) * 2 * noise;
      out.setPixelRgb(x, y, (p.r * light + n).clamp(0, 255).toInt(),
          (p.g * light + n).clamp(0, 255).toInt(), (p.b * light + n).clamp(0, 255).toInt());
    }
  }
  return blur ? img.gaussianBlur(out, radius: 1) : out;
}
