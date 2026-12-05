import 'dart:typed_data';

import 'package:flutter/material.dart';

/// Shows the photo of a copy with a coloured frame on every answer box:
/// green = ticked and correct, red = ticked but wrong, dashed green = correct
/// answer not ticked, amber = unclear mark. Tapping a box toggles it.
class SheetPhotoView extends StatelessWidget {
  final Uint8List image;
  final int imageWidth;
  final int imageHeight;
  final List<List<(double, double)>>? centers;
  final double halfPx;
  final List<Set<int>> ticked;
  final List<Set<int>>? correct;
  final List<Set<int>> unclear;
  final void Function(int question, int option)? onTapBox;

  const SheetPhotoView({
    super.key,
    required this.image,
    required this.imageWidth,
    required this.imageHeight,
    required this.centers,
    required this.halfPx,
    required this.ticked,
    this.correct,
    this.unclear = const [],
    this.onTapBox,
  });

  @override
  Widget build(BuildContext context) {
    if (imageWidth == 0 || imageHeight == 0) {
      return Image.memory(image, fit: BoxFit.contain);
    }
    return InteractiveViewer(
      maxScale: 6,
      child: Center(
        child: AspectRatio(
          aspectRatio: imageWidth / imageHeight,
          child: LayoutBuilder(builder: (context, c) {
            final scale = c.maxWidth / imageWidth;
            return GestureDetector(
              onTapUp: onTapBox == null || centers == null
                  ? null
                  : (d) {
                      final x = d.localPosition.dx / scale, y = d.localPosition.dy / scale;
                      for (var q = 0; q < centers!.length; q++) {
                        for (var o = 0; o < centers![q].length; o++) {
                          final (cx, cy) = centers![q][o];
                          if ((x - cx).abs() <= halfPx * 1.3 && (y - cy).abs() <= halfPx * 1.3) {
                            onTapBox!(q, o);
                            return;
                          }
                        }
                      }
                    },
              child: Stack(fit: StackFit.expand, children: [
                Image.memory(image, fit: BoxFit.fill, gaplessPlayback: true),
                if (centers != null)
                  CustomPaint(
                    painter: _OverlayPainter(
                      scale: scale,
                      centers: centers!,
                      half: halfPx,
                      ticked: ticked,
                      correct: correct,
                      unclear: unclear,
                    ),
                  ),
              ]),
            );
          }),
        ),
      ),
    );
  }
}

class _OverlayPainter extends CustomPainter {
  final double scale;
  final List<List<(double, double)>> centers;
  final double half;
  final List<Set<int>> ticked;
  final List<Set<int>>? correct;
  final List<Set<int>> unclear;

  _OverlayPainter({
    required this.scale,
    required this.centers,
    required this.half,
    required this.ticked,
    required this.correct,
    required this.unclear,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final h = half * scale * 1.25;
    for (var q = 0; q < centers.length; q++) {
      for (var o = 0; o < centers[q].length; o++) {
        final (x, y) = centers[q][o];
        final rect = Rect.fromCenter(center: Offset(x * scale, y * scale), width: 2 * h, height: 2 * h);
        final isTicked = q < ticked.length && ticked[q].contains(o);
        final isCorrect = correct != null && q < correct!.length && correct![q].contains(o);
        final isUnclear = q < unclear.length && unclear[q].contains(o);
        Color? color;
        var dashed = false;
        if (isTicked) {
          color = correct == null ? Colors.blue : (isCorrect ? Colors.green : Colors.red);
        } else if (isCorrect) {
          color = Colors.green;
          dashed = true;
        }
        if (isUnclear) color = Colors.amber.shade700;
        if (color == null) continue;
        final paint = Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = dashed ? 1.5 : 2.5;
        if (isTicked) {
          canvas.drawRect(rect, Paint()..color = color.withOpacity(0.18));
        }
        if (dashed) {
          _dashedRect(canvas, rect, paint);
        } else {
          canvas.drawRect(rect, paint);
        }
      }
    }
  }

  void _dashedRect(Canvas canvas, Rect r, Paint p) {
    const dash = 3.0;
    for (final (a, b) in [
      (r.topLeft, r.topRight),
      (r.topRight, r.bottomRight),
      (r.bottomRight, r.bottomLeft),
      (r.bottomLeft, r.topLeft)
    ]) {
      final len = (b - a).distance;
      final dir = (b - a) / len;
      for (var d = 0.0; d < len; d += dash * 2) {
        canvas.drawLine(a + dir * d, a + dir * (d + dash).clamp(0, len), p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _OverlayPainter old) => true;
}
