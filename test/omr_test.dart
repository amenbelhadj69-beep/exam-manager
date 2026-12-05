import 'dart:typed_data';

import 'package:exam_manager_flutter/services/omr/omr_scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/synthetic_sheet.dart';

void main() {
  // Expected answers: question q -> option q % 4, some with crosses.
  final ticks = <int, Map<int, TickStyle>>{
    for (var q = 0; q < 20; q++)
      if (q != 7) q: {q % 4: q.isEven ? TickStyle.fill : TickStyle.cross},
  };
  ticks[12] = {0: TickStyle.cross, 2: TickStyle.cross}; // two boxes ticked
  ticks[15] = {3: TickStyle.light}; // unclear mark

  void expectAnswers(ScanResult r) {
    expect(r.errors.map((e) => e.message), isEmpty);
    expect(r.examId, 'exam42');
    expect(r.version, 3);
    final t = r.ticked;
    for (var q = 0; q < 20; q++) {
      if (q == 7 || q == 15) {
        expect(t[q], isEmpty, reason: 'Q${q + 1} should be blank');
      } else if (q == 12) {
        expect(t[q], {0, 2});
      } else {
        expect(t[q], {q % 4}, reason: 'Q${q + 1} fill=${r.fill[q]}');
      }
    }
    final markedFills = [for (var q = 0; q < 20; q++) for (var o = 0; o < 4; o++) if (r.states[q][o] == MarkState.marked) r.fill[q][o]]..sort();
    // ignore: avoid_print
    print('lowest ticked fill: ${markedFills.first.toStringAsFixed(2)}');
    expect(r.states[15][3], MarkState.ambiguous, reason: 'fill=${r.fill[15]}');
    expect(r.warnings.any((w) => w.code == 'ambiguous' && w.question == 15), isTrue);
  }

  final sheet = drawSyntheticGrid(examId: 'exam42', version: 3, ticks: ticks);

  test('reads a straight, clean grid', () {
    final r = OmrScanner.scanImage(sheet);
    expectAnswers(r);
  });

  for (final (rot, skew) in [(8.0, 0.0), (-12.0, 0.04), (180.0, 0.0), (90.0, 0.03), (-90.0, 0.0), (175.0, 0.05)]) {
    test('reads a photographed grid (rotation $rot deg, skew $skew)', () {
      final photo = photograph(sheet, rotateDeg: rot, skew: skew, seed: rot.toInt());
      // Go through JPEG like a real camera picture.
      final r = OmrScanner.scan(Uint8List.fromList(img.encodeJpg(photo, quality: 80)));
      expectAnswers(r);
    });
  }

  test('explains a missing QR code / corners', () {
    final blank = img.Image(width: 900, height: 900, numChannels: 3);
    img.fill(blank, color: img.ColorRgb8(240, 240, 240));
    final r = OmrScanner.scanImage(blank);
    expect(r.ok, isFalse);
    expect(r.errors.first.code, 'qr_not_found');
    expect(r.errors.any((e) => e.code == 'markers'), isTrue);
    expect(r.errors.any((e) => e.code == 'contrast'), isTrue);
  });

  test('explains a cut grid (one corner missing)', () {
    final cut = img.copyCrop(sheet, x: 0, y: 0, width: sheet.width, height: (sheet.height * 0.86).round());
    final r = OmrScanner.scanImage(cut);
    expect(r.ok, isFalse);
    expect(r.errors.any((e) => e.code == 'markers'), isTrue, reason: r.errors.map((e) => e.code).join(','));
    expect(r.version, 3, reason: 'QR is still readable so the version is known');
  });

  test('rejects garbage bytes', () {
    final r = OmrScanner.scan(Uint8List.fromList([1, 2, 3, 4]));
    expect(r.errors.single.code, 'decode');
  });
}
