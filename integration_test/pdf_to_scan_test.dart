// End-to-end check: the REAL answer-grid PDF is rendered to an image, boxes are
// ticked like a student would, the "photo" is distorted, then read back.
//
// Run on the desktop:  flutter test integration_test -d windows
import 'dart:io';
import 'dart:typed_data';

import 'package:exam_manager_flutter/models/exam.dart';
import 'package:exam_manager_flutter/services/omr/omr_scanner.dart';
import 'package:exam_manager_flutter/services/pdf_service.dart';
import 'package:exam_manager_flutter/services/sheet_layout.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:printing/printing.dart';

import '../test/support/synthetic_sheet.dart' show photograph;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const dpi = 200.0;
  double px(double mm) => mm * dpi / 25.4;

  final exam = Exam(
    id: '1733240000000000',
    title: 'Examen final - Réseaux',
    subject: 'Networks',
    versionCount: 4,
    questions: [
      for (var i = 0; i < 20; i++)
        ExamQuestion(id: '$i', text: 'Q$i', options: ['a', 'b', 'c', 'd'], correct: {i % 4}),
    ],
  );

  /// Keeps a copy of the images for a human look, on the desktop only (a phone
  /// has no project folder to write to).
  void saveDebug(String name, List<int> bytes) {
    if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
    Directory('tool/out').createSync(recursive: true);
    File('tool/out/$name').writeAsBytesSync(bytes);
  }

  Future<img.Image> renderPage() async {
    final pdf = await PdfService.buildAnswerGrids(exam, 6);
    final raster = await Printing.raster(pdf, pages: [0], dpi: dpi).first;
    final png = await raster.toPng();
    saveDebug('answer_grids_page1.png', png);
    return OmrScanner.flattenOnWhite(img.decodePng(png)!);
  }

  /// Ticks boxes on the grid at [index] of the rendered page, in pixels.
  void tick(img.Image page, int index, Map<int, int> answers, {bool cross = false}) {
    final (ox, oy) = SheetLayout.frameOriginOnPage(index);
    final ink = img.ColorRgb8(20, 30, 110);
    answers.forEach((q, o) {
      final (cx, cy) = SheetLayout.boxCenter(q, o);
      final x = px(ox + cx), y = px(oy + cy), s = px(1.5);
      if (cross) {
        img.drawLine(page, x1: (x - s).round(), y1: (y - s).round(), x2: (x + s).round(), y2: (y + s).round(), color: ink, thickness: 4);
        img.drawLine(page, x1: (x + s).round(), y1: (y - s).round(), x2: (x - s).round(), y2: (y + s).round(), color: ink, thickness: 4);
      } else {
        img.fillRect(page, x1: (x - s).round(), y1: (y - s).round(), x2: (x + s).round(), y2: (y + s).round(), color: ink);
      }
    });
  }

  img.Image cutGrid(img.Image page, int index) {
    final col = index % SheetLayout.gridsPerRow, row = index ~/ SheetLayout.gridsPerRow;
    return img.copyCrop(page,
        x: px(SheetLayout.pageMargin + col * SheetLayout.cellW).round(),
        y: px(SheetLayout.pageMargin + row * SheetLayout.cellH).round(),
        width: px(SheetLayout.cellW).round(),
        height: px(SheetLayout.cellH).round());
  }

  testWidgets('printed grid -> photo -> correct answers, exam and version', (tester) async {
    final page = await tester.runAsync(renderPage);
    expect(page, isNotNull);
    final answers = {for (var q = 0; q < 20; q++) q: (q * 3) % 4};
    for (var k = 0; k < 6; k++) {
      tick(page!, k, answers, cross: k.isOdd);
    }
    for (var k = 0; k < 6; k++) {
      final photo = photograph(cutGrid(page!, k), rotateDeg: [3.0, -7.0, 180.0, 90.0, 12.0, -2.0][k], skew: k == 4 ? 0.04 : 0, seed: k);
      final jpeg = Uint8List.fromList(img.encodeJpg(photo, quality: 85));
      if (k == 0) saveDebug('simulated_photo.jpg', jpeg);
      final r = OmrScanner.scan(jpeg);
      expect(r.errors.map((e) => e.message), isEmpty, reason: 'grid $k');
      expect(r.examId, exam.id);
      expect(r.version, PdfService.versionForGrid(exam, k), reason: 'grid $k');
      for (var q = 0; q < 20; q++) {
        expect(r.ticked[q], {answers[q]}, reason: 'grid $k Q${q + 1} fill=${r.fill[q]}');
      }
      expect(r.warnings, isEmpty, reason: r.warnings.map((w) => w.message).join('\n'));
    }

    // A photo of the whole A4 page is refused with a clear reason.
    final whole = OmrScanner.scan(Uint8List.fromList(img.encodeJpg(page!, quality: 85)));
    expect(whole.ok, isFalse);
    expect(whole.errors.map((e) => e.code), contains('multiple_grids'));
  });
}
