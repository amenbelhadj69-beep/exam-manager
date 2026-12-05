import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

import '../sheet_layout.dart';
import 'homography.dart';

/// State of one answer box after reading the photo.
enum MarkState { empty, marked, ambiguous }

/// A problem found while reading a photo.
class ScanIssue {
  final String code;
  final String message;
  final String? tip;

  /// 0-based printed position of the question concerned, if any.
  final int? question;

  const ScanIssue(this.code, this.message, {this.tip, this.question});

  Map<String, dynamic> toJson() =>
      {'code': code, 'message': message, 'tip': tip, 'question': question};

  factory ScanIssue.fromJson(Map<String, dynamic> j) => ScanIssue(
        '${j['code']}',
        '${j['message']}',
        tip: j['tip'] as String?,
        question: j['question'] as int?,
      );
}

/// Everything the reader found in one photo.
class ScanResult {
  /// Blocking problems: when not empty the copy cannot be corrected.
  final List<ScanIssue> errors;

  /// Non-blocking problems the professor should check (light marks...).
  final List<ScanIssue> warnings;

  final String? examId;
  final int? version;

  /// fill[q][o]: share of dark pixels inside box o of question q (0..1).
  final List<List<double>> fill;
  final List<List<MarkState>> states;

  /// The photo as analysed (rotated upright, resized), JPEG encoded. All
  /// coordinates below refer to this image.
  final Uint8List? imageJpeg;
  final int imageWidth;
  final int imageHeight;

  /// Centre of every box in image pixels: boxCenters[q][o].
  final List<List<(double, double)>>? boxCenters;

  /// Approximate half size of a box in image pixels (for drawing overlays).
  final double boxHalfPx;

  /// Corner squares found, in image pixels (TL, TR, BR, BL).
  final List<(double, double)>? corners;

  const ScanResult({
    required this.errors,
    required this.warnings,
    this.examId,
    this.version,
    this.fill = const [],
    this.states = const [],
    this.imageJpeg,
    this.imageWidth = 0,
    this.imageHeight = 0,
    this.boxCenters,
    this.boxHalfPx = 0,
    this.corners,
  });

  bool get ok => errors.isEmpty;

  /// Boxes read as ticked for each question (ambiguous boxes excluded).
  List<Set<int>> get ticked => [
        for (final row in states)
          {
            for (var o = 0; o < row.length; o++)
              if (row[o] == MarkState.marked) o
          }
      ];
}

/// Reads a photo of one answer grid: finds the QR code (exam + version), the
/// four black corner squares, then measures every answer box.
///
/// Pure Dart (no Flutter), so it runs in a background isolate and in tests.
class OmrScanner {
  /// Minimum share of dark pixels for a box to count as ticked.
  static const double markedThreshold = 0.17;

  /// Between this and [markedThreshold] a box is "unclear" and must be checked.
  static const double ambiguousThreshold = 0.035;

  static const int maxWorkSize = 1600;

  static ScanResult scan(Uint8List bytes) {
    img.Image? decoded;
    try {
      decoded = img.decodeImage(bytes);
    } catch (_) {
      decoded = null;
    }
    if (decoded == null) {
      return const ScanResult(errors: [
        ScanIssue('decode', 'The picture could not be opened.',
            tip: 'Use a JPG or PNG photo taken with the camera.')
      ], warnings: []);
    }
    return scanImage(decoded);
  }

  static ScanResult scanImage(img.Image source) {
    var image = img.bakeOrientation(source);
    if (image.hasAlpha) image = flattenOnWhite(image);
    final longest = math.max(image.width, image.height);
    if (longest > maxWorkSize) {
      image = image.width >= image.height
          ? img.copyResize(image, width: maxWorkSize, interpolation: img.Interpolation.average)
          : img.copyResize(image, height: maxWorkSize, interpolation: img.Interpolation.average);
    }
    final w = image.width, h = image.height;
    final lum = _luminance(image);
    final jpeg = Uint8List.fromList(img.encodeJpg(image, quality: 85));

    ScanResult fail(List<ScanIssue> errors, {String? examId, int? version, List<(double, double)>? corners}) =>
        ScanResult(
          errors: errors,
          warnings: const [],
          examId: examId,
          version: version,
          imageJpeg: jpeg,
          imageWidth: w,
          imageHeight: h,
          corners: corners,
        );

    if (math.min(w, h) < 300) {
      return fail([
        const ScanIssue('too_small', 'The picture resolution is too low.',
            tip: 'Take the photo with the camera at normal quality, closer to the grid.')
      ]);
    }

    final quality = _qualityProblems(lum, w, h);

    // 1. Corner squares (several candidate sets, best first).
    final markerSearch = _findCorners(lum, w, h);
    final candidates = markerSearch.candidates;

    // 2. QR code: first on the QR area rectified with each candidate set of
    //    corners (also tells the orientation), else on the whole picture.
    String? qrText;
    List<(double, double)>? qrPoints;
    Homography? hom;
    List<(double, double)>? corners;
    var layoutRejected = false;
    for (final quad in candidates) {
      for (var r = 0; r < 4 && hom == null; r++) {
        final candidate = _frameHomography(quad, r);
        if (candidate == null) continue;
        final text = _decodeRectifiedQr(lum, w, h, candidate);
        if (text == null) continue;
        qrText ??= text;
        if (_layoutMatches(lum, w, h, candidate)) {
          qrText = text;
          hom = candidate;
          corners = [for (var i = 0; i < 4; i++) quad[(i + r) % 4]];
        } else {
          layoutRejected = true;
        }
      }
      if (hom != null) break;
    }
    if (qrText == null) {
      final r = _decodeQrWholeImage(lum, w, h);
      if (r != null) {
        qrText = r.$1;
        qrPoints = r.$2;
      }
    }

    if (qrText == null) {
      final issues = <ScanIssue>[
        const ScanIssue('qr_not_found', 'The QR code of the grid could not be read.',
            tip: 'Make sure the whole grid is in the photo, the QR code is sharp, '
                'not folded, not covered by a finger and without light reflection.'),
        ...quality,
      ];
      if (candidates.isEmpty) issues.add(markerSearch.issue!);
      return fail(issues);
    }

    final parsed = SheetLayout.parseQr(qrText);
    if (parsed == null) {
      return fail([
        ScanIssue('qr_foreign', 'This QR code does not come from an Exam Manager answer grid ("${_short(qrText)}").',
            tip: 'Photograph an answer grid printed from this app.')
      ]);
    }

    if (hom == null && qrPoints != null) {
      // QR read on the full picture: use its position to orient each
      // candidate set of corners, then check the printed layout matches.
      final qx = qrPoints.map((p) => p.$1).reduce((a, b) => a + b) / qrPoints.length;
      final qy = qrPoints.map((p) => p.$2).reduce((a, b) => a + b) / qrPoints.length;
      for (final quad in candidates) {
        var best = double.infinity;
        Homography? bestHom;
        var bestRot = 0;
        for (var r = 0; r < 4; r++) {
          final candidate = _frameHomography(quad, r);
          if (candidate == null) continue;
          final (ex, ey) = candidate.map(SheetLayout.qrCenterX, SheetLayout.qrCenterY);
          final d = (ex - qx) * (ex - qx) + (ey - qy) * (ey - qy);
          if (d < best) {
            best = d;
            bestHom = candidate;
            bestRot = r;
          }
        }
        if (bestHom != null &&
            math.sqrt(best) < _dist(quad[0], quad[1]) * 0.25 &&
            _layoutMatches(lum, w, h, bestHom)) {
          hom = bestHom;
          corners = [for (var i = 0; i < 4; i++) quad[(i + bestRot) % 4]];
          break;
        }
        layoutRejected = true;
      }
    }

    if (hom == null || corners == null) {
      final issue = markerSearch.squares >= 8
          ? const ScanIssue('multiple_grids', 'Several grids are visible in the photo.',
              tip: 'Cut the A4 page and photograph one grid at a time.')
          : markerSearch.issue ??
          (layoutRejected
              ? const ScanIssue('markers',
                  'The grid is not complete in the photo: a corner square is cut or hidden.',
                  tip: 'Capture the whole grid with its 4 black corner squares, keep the paper flat.')
              : const ScanIssue('markers', 'The 4 black corner squares of the grid were not all found.',
                  tip: 'Capture the whole grid with its 4 corner squares, keep the paper flat '
                      'and the phone parallel to the sheet.'));
      return fail([issue, ...quality], examId: parsed.examId, version: parsed.version);
    }

    final ordered = corners;

    // 3. Measure every answer box.
    final frame = hom;
    final blackLevel = _blackLevel(lum, w, h, frame);
    final fill = <List<double>>[];
    final centers = <List<(double, double)>>[];
    for (var q = 0; q < SheetLayout.questionCount; q++) {
      final row = <double>[];
      final crow = <(double, double)>[];
      for (var o = 0; o < SheetLayout.optionCount; o++) {
        final (cx, cy) = SheetLayout.boxCenter(q, o);
        row.add(_boxFill(lum, w, h, frame, cx, cy, blackLevel));
        crow.add(frame.map(cx, cy));
      }
      fill.add(row);
      centers.add(crow);
    }

    final warnings = <ScanIssue>[];
    final states = <List<MarkState>>[];
    var markedCount = 0;
    for (var q = 0; q < fill.length; q++) {
      final row = <MarkState>[];
      for (var o = 0; o < fill[q].length; o++) {
        final f = fill[q][o];
        final s = f >= markedThreshold
            ? MarkState.marked
            : (f >= ambiguousThreshold ? MarkState.ambiguous : MarkState.empty);
        if (s == MarkState.marked) markedCount++;
        row.add(s);
      }
      states.add(row);
      final unclear = [
        for (var o = 0; o < row.length; o++)
          if (row[o] == MarkState.ambiguous) SheetLayout.letters[o]
      ];
      if (unclear.isNotEmpty) {
        warnings.add(ScanIssue(
          'ambiguous',
          'Question ${q + 1}: box ${unclear.join(', ')} is not clearly ticked '
              '(light mark, small tick or erased answer).',
          tip: 'Check the copy and set the answer by hand.',
          question: q,
        ));
      }
      if (row.every((s) => s == MarkState.marked)) {
        warnings.add(ScanIssue('all_ticked',
            'Question ${q + 1}: all 4 boxes look ticked (shadow or crossed-out answers?).',
            question: q));
      }
    }
    if (markedCount == 0 && warnings.isEmpty) {
      warnings.add(const ScanIssue('blank', 'No ticked box was detected on this grid.',
          tip: 'If the student answered, the marks may be too light (pencil): check the photo.'));
    }
    if (markedCount > 60) {
      warnings.add(const ScanIssue('too_dark',
          'Many boxes look ticked: the photo may have a shadow or be too dark.',
          tip: 'Retake the photo in even light.'));
    }

    final halfPx = _dist(frame.map(0, 0), frame.map(SheetLayout.boxSize / 2, 0));

    return ScanResult(
      errors: const [],
      warnings: warnings,
      examId: parsed.examId,
      version: parsed.version,
      fill: fill,
      states: states,
      imageJpeg: jpeg,
      imageWidth: w,
      imageHeight: h,
      boxCenters: centers,
      boxHalfPx: halfPx,
      corners: ordered,
    );
  }

  /// Box centres (image pixels) and box half size from the 4 corner squares
  /// (TL, TR, BR, BL) — used to redraw the overlay of a saved copy.
  static (List<List<(double, double)>>, double)? projectBoxes(List<(double, double)> corners) {
    if (corners.length != 4) return null;
    final hom = _frameHomography(corners, 0);
    if (hom == null) return null;
    final centers = [
      for (var q = 0; q < SheetLayout.questionCount; q++)
        [
          for (var o = 0; o < SheetLayout.optionCount; o++)
            () {
              final (x, y) = SheetLayout.boxCenter(q, o);
              return hom.map(x, y);
            }()
        ]
    ];
    final half = _dist(hom.map(0, 0), hom.map(SheetLayout.boxSize / 2, 0));
    return (centers, half);
  }

  /// Transparent pixels (PNG screenshots / exports) become white paper.
  static img.Image flattenOnWhite(img.Image src) {
    final out = img.Image(width: src.width, height: src.height, numChannels: 3);
    img.fill(out, color: img.ColorRgb8(255, 255, 255));
    return img.compositeImage(out, src);
  }

  // ------------------------------------------------------------------------
  // Image helpers

  static Uint8List _luminance(img.Image image) {
    final rgb = image.convert(format: img.Format.uint8, numChannels: 3);
    final bytes = rgb.getBytes(order: img.ChannelOrder.rgb);
    final n = image.width * image.height;
    final out = Uint8List(n);
    for (var i = 0, j = 0; i < n; i++, j += 3) {
      out[i] = (bytes[j] * 299 + bytes[j + 1] * 587 + bytes[j + 2] * 114) ~/ 1000;
    }
    return out;
  }

  static double _sample(Uint8List lum, int w, int h, double x, double y) {
    if (x < 0 || y < 0 || x > w - 1.001 || y > h - 1.001) return 255;
    final x0 = x.floor(), y0 = y.floor();
    final fx = x - x0, fy = y - y0;
    final i = y0 * w + x0;
    final a = lum[i], b = lum[i + 1], c = lum[i + w], d = lum[i + w + 1];
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy;
  }

  static double _dist((double, double) a, (double, double) b) =>
      math.sqrt((a.$1 - b.$1) * (a.$1 - b.$1) + (a.$2 - b.$2) * (a.$2 - b.$2));

  static String _short(String s) => s.length > 30 ? '${s.substring(0, 30)}...' : s;

  /// Explains why a photo may be hard to read.
  static List<ScanIssue> _qualityProblems(Uint8List lum, int w, int h) {
    final issues = <ScanIssue>[];
    final hist = List<int>.filled(256, 0);
    var sum = 0;
    for (final v in lum) {
      hist[v]++;
      sum += v;
    }
    final n = lum.length;
    final mean = sum / n;
    int pct(double p) {
      var acc = 0;
      for (var i = 0; i < 256; i++) {
        acc += hist[i];
        if (acc >= p * n) return i;
      }
      return 255;
    }

    final p5 = pct(0.05), p95 = pct(0.95);
    if (mean < 60) {
      issues.add(const ScanIssue('dark', 'The photo is too dark.',
          tip: 'Turn on the light or the flash and retake the photo.'));
    } else if (p5 > 200) {
      issues.add(const ScanIssue('bright', 'The photo is overexposed (too bright).',
          tip: 'Avoid direct light or flash reflection on the paper.'));
    }
    if (p95 - p5 < 50) {
      issues.add(const ScanIssue('contrast', 'The paper is not clear: the contrast is very low.',
          tip: 'Use a well lit place and make sure the grid was printed dark enough.'));
    }
    // Sharpness: variance of the Laplacian on a sub-sampled picture.
    final step = math.max(1, math.min(w, h) ~/ 600);
    var s1 = 0.0, s2 = 0.0;
    var count = 0;
    for (var y = step; y < h - step; y += step) {
      for (var x = step; x < w - step; x += step) {
        final i = y * w + x;
        final lap = 4 * lum[i] - lum[i - step] - lum[i + step] - lum[i - step * w] - lum[i + step * w];
        s1 += lap;
        s2 += lap * lap;
        count++;
      }
    }
    if (count > 0) {
      final variance = s2 / count - (s1 / count) * (s1 / count);
      if (variance < 60) {
        issues.add(const ScanIssue('blurry', 'The photo looks blurry.',
            tip: 'Hold the phone still, wait for the focus, and keep 15-25 cm from the paper.'));
      }
    }
    return issues;
  }

  // ------------------------------------------------------------------------
  // Corner squares

  static ({List<List<(double, double)>> candidates, ScanIssue? issue, int squares}) _findCorners(
      Uint8List lum, int w, int h) {
    final minDim = math.min(w, h);

    // Adaptive threshold with an integral image.
    final integral = Int64List((w + 1) * (h + 1));
    for (var y = 0; y < h; y++) {
      var rowSum = 0;
      for (var x = 0; x < w; x++) {
        rowSum += lum[y * w + x];
        integral[(y + 1) * (w + 1) + x + 1] = integral[y * (w + 1) + x + 1] + rowSum;
      }
    }
    final half = math.max(8, minDim ~/ 14);
    final dark = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      final y0 = math.max(0, y - half), y1 = math.min(h, y + half + 1);
      for (var x = 0; x < w; x++) {
        final x0 = math.max(0, x - half), x1 = math.min(w, x + half + 1);
        final area = (x1 - x0) * (y1 - y0);
        final s = integral[y1 * (w + 1) + x1] -
            integral[y0 * (w + 1) + x1] -
            integral[y1 * (w + 1) + x0] +
            integral[y0 * (w + 1) + x0];
        final mean = s / area;
        if (lum[y * w + x] < mean * 0.72 && lum[y * w + x] < 170) dark[y * w + x] = 1;
      }
    }

    // Connected components.
    final labels = Int32List(w * h);
    final stack = Int32List(w * h);
    final blobs = <_Blob>[];
    var next = 0;
    final minArea = math.max(30.0, (minDim * 0.008) * (minDim * 0.008));
    final maxSide = minDim * 0.2;
    for (var start = 0; start < w * h; start++) {
      if (dark[start] == 0 || labels[start] != 0) continue;
      next++;
      var sp = 0;
      stack[sp++] = start;
      labels[start] = next;
      var area = 0, minX = w, maxX = 0, minY = h, maxY = 0;
      var sx = 0.0, sy = 0.0;
      while (sp > 0) {
        final p = stack[--sp];
        final x = p % w, y = p ~/ w;
        area++;
        sx += x;
        sy += y;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
        if (x > 0 && dark[p - 1] == 1 && labels[p - 1] == 0) {
          labels[p - 1] = next;
          stack[sp++] = p - 1;
        }
        if (x < w - 1 && dark[p + 1] == 1 && labels[p + 1] == 0) {
          labels[p + 1] = next;
          stack[sp++] = p + 1;
        }
        if (y > 0 && dark[p - w] == 1 && labels[p - w] == 0) {
          labels[p - w] = next;
          stack[sp++] = p - w;
        }
        if (y < h - 1 && dark[p + w] == 1 && labels[p + w] == 0) {
          labels[p + w] = next;
          stack[sp++] = p + w;
        }
      }
      final bw = maxX - minX + 1, bh = maxY - minY + 1;
      if (area < minArea || bw > maxSide || bh > maxSide) continue;
      final aspect = bw / bh;
      if (aspect < 0.5 || aspect > 2) continue;
      final fillRatio = area / (bw * bh);
      if (fillRatio < 0.5) continue;
      blobs.add(_Blob(sx / area, sy / area, area.toDouble(), bw, bh, fillRatio));
    }

    blobs.sort((a, b) => b.area.compareTo(a.area));
    final top = blobs.take(14).toList();
    // Number of solid black squares of the same size (several grids?).
    final solid = blobs.where((b) => b.fill > 0.85 && b.bw / b.bh > 0.75 && b.bw / b.bh < 1.33).toList();
    var squares = 0;
    if (solid.length >= 4) {
      final ref = solid[3].area;
      final same = solid.where((b) => b.area > ref * 0.6 && b.area < ref * 1.6).toList();
      // Filled answer boxes are also solid squares, but they stay inside one
      // grid; squares spread wider than one grid mean several grids.
      final side = math.sqrt(ref);
      final spanX = same.map((b) => b.cx).reduce(math.max) - same.map((b) => b.cx).reduce(math.min);
      final spanY = same.map((b) => b.cy).reduce(math.max) - same.map((b) => b.cy).reduce(math.min);
      const oneGrid = SheetLayout.frameW / SheetLayout.markerSize * 1.4;
      if (math.max(spanX, spanY) > side * oneGrid) squares = same.length;
    }

    final scored = <(double, List<(double, double)>)>[];
    for (var a = 0; a < top.length; a++) {
      for (var b = a + 1; b < top.length; b++) {
        for (var c = b + 1; c < top.length; c++) {
          for (var d = c + 1; d < top.length; d++) {
            final group = [top[a], top[b], top[c], top[d]];
            final score = _quadScore(group);
            if (score > 0) scored.add((score, _orderClockwise(group)));
          }
        }
      }
    }
    scored.sort((x, y) => y.$1.compareTo(x.$1));
    final candidates = scored.take(6).map((s) => s.$2).toList();
    if (candidates.isNotEmpty) {
      // Count other blobs that look like corner squares outside the best
      // grid (filled boxes are inside it): a whole A4 page or several grids.
      final quad = candidates.first;
      final cx = quad.map((p) => p.$1).reduce((a, b) => a + b) / 4;
      final cy = quad.map((p) => p.$2).reduce((a, b) => a + b) / 4;
      final grown = [for (final p in quad) (cx + (p.$1 - cx) * 1.15, cy + (p.$2 - cy) * 1.15)];
      final ref = top.firstWhere((bl) => quad.any((p) => p.$1 == bl.cx && p.$2 == bl.cy)).area;
      final similarMarkers = top
          .where((bl) =>
              bl.fill > 0.8 &&
              bl.area > ref * 0.6 &&
              bl.area < ref * 1.6 &&
              !_insideConvex(grown, bl.cx, bl.cy))
          .length;
      if (similarMarkers >= 4) {
        return (
          squares: squares,
          candidates: <List<(double, double)>>[],
          issue: const ScanIssue('multiple_grids', 'Several grids are visible in the photo.',
              tip: 'Cut the A4 page and photograph one grid at a time.'),
        );
      }
      return (candidates: candidates, issue: null, squares: squares);
    }
    final found = blobs.where((b) => b.fill > 0.75).length.clamp(0, 4);
    return (
      squares: squares,
      candidates: <List<(double, double)>>[],
      issue: ScanIssue('markers',
          'The 4 black corner squares of the grid were not all found ($found/4 visible).',
          tip: 'Capture the whole grid with its 4 corner squares, keep the paper flat '
              'and the phone parallel to the sheet.'),
    );
  }

  /// Checks that the printed box outlines are where the layout says, i.e. the
  /// corners really belong to one complete grid.
  static bool _layoutMatches(Uint8List lum, int w, int h, Homography hom) {
    var found = 0, total = 0;
    for (var q = 0; q < SheetLayout.questionCount; q++) {
      for (var o = 0; o < SheetLayout.optionCount; o++) {
        final (cx, cy) = SheetLayout.boxCenter(q, o);
        // Paper level just outside the box.
        final ring = <double>[];
        for (var k = 0; k < 12; k++) {
          final a = k * math.pi / 6;
          final (x, y) = hom.map(cx + 2.5 * math.cos(a), cy + 2.5 * math.sin(a));
          ring.add(_sample(lum, w, h, x, y));
        }
        ring.sort();
        final white = ring[8];
        // Left and right edges of the box: darkest point across each edge.
        for (final side in const [-1.0, 1.0]) {
          var darkest = 255.0;
          for (var d = 1.55; d <= 2.45; d += 0.15) {
            for (final dy in const [-0.9, 0.0, 0.9]) {
              final (x, y) = hom.map(cx + side * d, cy + dy);
              final v = _sample(lum, w, h, x, y);
              if (v < darkest) darkest = v;
            }
          }
          total++;
          if (darkest < white - 40) found++;
        }
      }
    }
    return found >= total * 0.8;
  }

  /// Higher is better; 0 means "these 4 blobs are not the grid corners".
  static double _quadScore(List<_Blob> g) {
    final areas = g.map((b) => b.area).toList()..sort();
    if (areas.first < areas.last * 0.35) return 0;
    if (g.any((b) => b.fill < 0.55)) return 0;
    final pts = _orderClockwise(g);
    // Convexity.
    double cross((double, double) o, (double, double) a, (double, double) b) =>
        (a.$1 - o.$1) * (b.$2 - o.$2) - (a.$2 - o.$2) * (b.$1 - o.$1);
    var sign = 0;
    for (var i = 0; i < 4; i++) {
      final cr = cross(pts[i], pts[(i + 1) % 4], pts[(i + 2) % 4]);
      final s = cr > 0 ? 1 : -1;
      if (sign == 0) {
        sign = s;
      } else if (s != sign) {
        return 0;
      }
    }
    final s0 = _dist(pts[0], pts[1]), s1 = _dist(pts[1], pts[2]);
    final s2 = _dist(pts[2], pts[3]), s3 = _dist(pts[3], pts[0]);
    // Opposite sides similar (moderate perspective allowed).
    if (math.min(s0, s2) / math.max(s0, s2) < 0.6) return 0;
    if (math.min(s1, s3) / math.max(s1, s3) < 0.6) return 0;
    // Aspect ratio close to the frame's (any orientation).
    final ratio = ((s0 + s2) / (s1 + s3));
    const expected = SheetLayout.frameW / SheetLayout.frameH;
    final r = ratio > 1 ? ratio : 1 / ratio;
    if (r > expected * 1.45) return 0;
    // Diagonals similar.
    final d0 = _dist(pts[0], pts[2]), d1 = _dist(pts[1], pts[3]);
    if (math.min(d0, d1) / math.max(d0, d1) < 0.75) return 0;
    // Marker size consistent with the distance between markers.
    final side = (s0 + s1 + s2 + s3) / 4;
    final markerSide = math.sqrt(areas[2]);
    final rel = markerSide / side;
    const expectedRel = SheetLayout.markerSize / ((SheetLayout.frameW + SheetLayout.frameH) / 2);
    if (rel < expectedRel * 0.45 || rel > expectedRel * 1.9) return 0;
    final areaQuad = 0.5 * d0 * d1;
    final sizeSimilarity = areas.first / areas.last;
    return areaQuad * (0.5 + sizeSimilarity);
  }

  static bool _insideConvex(List<(double, double)> quad, double x, double y) {
    var sign = 0;
    for (var i = 0; i < quad.length; i++) {
      final a = quad[i], b = quad[(i + 1) % quad.length];
      final cr = (b.$1 - a.$1) * (y - a.$2) - (b.$2 - a.$2) * (x - a.$1);
      final s = cr >= 0 ? 1 : -1;
      if (sign == 0) {
        sign = s;
      } else if (s != sign) {
        return false;
      }
    }
    return true;
  }

  static List<(double, double)> _orderClockwise(List<_Blob> g) {
    final cx = g.map((b) => b.cx).reduce((a, b) => a + b) / 4;
    final cy = g.map((b) => b.cy).reduce((a, b) => a + b) / 4;
    final pts = g.map((b) => (b.cx, b.cy)).toList();
    // atan2 grows clockwise on screen because y points down.
    pts.sort((a, b) => math.atan2(a.$2 - cy, a.$1 - cx).compareTo(math.atan2(b.$2 - cy, b.$1 - cx)));
    // Start with the point closest to the top-left of the picture.
    var first = 0;
    for (var i = 1; i < 4; i++) {
      if (pts[i].$1 + pts[i].$2 < pts[first].$1 + pts[first].$2) first = i;
    }
    return [for (var i = 0; i < 4; i++) pts[(first + i) % 4]];
  }

  /// Homography frame(mm) -> image(px), assuming corners[rotation] is the
  /// grid's top-left square.
  static Homography? _frameHomography(List<(double, double)> corners, int rotation) {
    const fw = SheetLayout.frameW, fh = SheetLayout.frameH;
    return Homography.fromPoints(
      const [(0, 0), (fw, 0), (fw, fh), (0, fh)],
      [for (var i = 0; i < 4; i++) corners[(i + rotation) % 4]],
    );
  }

  // ------------------------------------------------------------------------
  // QR code

  static String? _decodeRectifiedQr(Uint8List lum, int w, int h, Homography hom) {
    const size = 240;
    const margin = 2.0;
    final out = img.Image(width: size, height: size, numChannels: 1);
    const span = SheetLayout.qrSize + 2 * margin;
    for (var py = 0; py < size; py++) {
      for (var px = 0; px < size; px++) {
        final fx = SheetLayout.qrLeft - margin + (px + 0.5) / size * span;
        final fy = SheetLayout.qrTop - margin + (py + 0.5) / size * span;
        final (ix, iy) = hom.map(fx, fy);
        final v = _sample(lum, w, h, ix, iy).round();
        out.setPixelRgb(px, py, v, v, v);
      }
    }
    final pixels = Int32List(size * size);
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        final v = out.getPixel(x, y).r.toInt();
        pixels[y * size + x] = (0xff << 24) | (v << 16) | (v << 8) | v;
      }
    }
    return _tryDecode(pixels, size, size)?.text;
  }

  static (String, List<(double, double)>)? _decodeQrWholeImage(Uint8List lum, int w, int h) {
    Int32List toPixels(Uint8List l) {
      final p = Int32List(l.length);
      for (var i = 0; i < l.length; i++) {
        final v = l[i];
        p[i] = (0xff << 24) | (v << 16) | (v << 8) | v;
      }
      return p;
    }

    final r = _tryDecode(toPixels(lum), w, h);
    if (r != null) {
      return (r.text, [for (final p in r.resultPoints) (p.x, p.y)]);
    }
    // Retry on a half size picture (helps with large, noisy photos).
    final hw = w ~/ 2, hh = h ~/ 2;
    final small = Uint8List(hw * hh);
    for (var y = 0; y < hh; y++) {
      for (var x = 0; x < hw; x++) {
        final i = 2 * y * w + 2 * x;
        small[y * hw + x] = (lum[i] + lum[i + 1] + lum[i + w] + lum[i + w + 1]) ~/ 4;
      }
    }
    final r2 = _tryDecode(toPixels(small), hw, hh);
    if (r2 != null) {
      return (r2.text, [for (final p in r2.resultPoints) (p.x * 2, p.y * 2)]);
    }
    return null;
  }

  static Result? _tryDecode(Int32List pixels, int w, int h) {
    final source = RGBLuminanceSource(w, h, pixels);
    final hints = DecodeHints()..put(DecodeHintType.tryHarder);
    for (final binarizer in [
      () => HybridBinarizer(source),
      () => GlobalHistogramBinarizer(source),
    ]) {
      try {
        return QRCodeReader().decode(BinaryBitmap(binarizer()), hints: hints);
      } catch (_) {
        // try next binarizer
      }
    }
    return null;
  }

  // ------------------------------------------------------------------------
  // Boxes

  static double _blackLevel(Uint8List lum, int w, int h, Homography hom) {
    final values = <double>[];
    for (final (cx, cy) in const [
      (0.0, 0.0),
      (SheetLayout.frameW, 0.0),
      (SheetLayout.frameW, SheetLayout.frameH),
      (0.0, SheetLayout.frameH)
    ]) {
      for (var dy = -1.2; dy <= 1.2; dy += 0.6) {
        for (var dx = -1.2; dx <= 1.2; dx += 0.6) {
          final (x, y) = hom.map(cx + dx, cy + dy);
          values.add(_sample(lum, w, h, x, y));
        }
      }
    }
    values.sort();
    return values[values.length ~/ 2];
  }

  static double _boxFill(Uint8List lum, int w, int h, Homography hom, double cx, double cy, double black) {
    // Local paper level, measured on a ring around the box.
    final ring = <double>[];
    const rr = 2.45;
    for (var k = 0; k < 24; k++) {
      final a = k * math.pi / 12;
      final (x, y) = hom.map(cx + rr * math.cos(a), cy + rr * math.sin(a));
      ring.add(_sample(lum, w, h, x, y));
    }
    ring.sort();
    final white = ring[(ring.length * 0.75).floor()];
    final contrast = white - black;
    if (contrast < 25) return 0;
    final threshold = white - 0.38 * contrast;

    // Inside of the box (keeps away from the printed border).
    const inner = 1.25;
    const steps = 12;
    var darkCount = 0, total = 0;
    for (var j = 0; j <= steps; j++) {
      for (var i = 0; i <= steps; i++) {
        final fx = cx - inner + 2 * inner * i / steps;
        final fy = cy - inner + 2 * inner * j / steps;
        final (x, y) = hom.map(fx, fy);
        if (_sample(lum, w, h, x, y) < threshold) darkCount++;
        total++;
      }
    }
    return darkCount / total;
  }
}

class _Blob {
  final double cx, cy, area;
  final int bw, bh;
  final double fill;
  _Blob(this.cx, this.cy, this.area, this.bw, this.bh, this.fill);
}
