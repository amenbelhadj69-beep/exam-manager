import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/exam.dart';
import 'sheet_layout.dart';

/// Builds the PDF documents: exam papers (one per version), answer grids
/// (6 per A4 page, with QR code) and the answer key.
class PdfService {
  PdfService._();

  static const _mm = PdfPageFormat.mm;

  /// Loads a Unicode font (accents, symbols). Falls back to the built-in
  /// font when offline.
  static Future<pw.ThemeData?> loadTheme() async {
    try {
      final regular = await PdfGoogleFonts.notoSansRegular().timeout(const Duration(seconds: 6));
      final bold = await PdfGoogleFonts.notoSansBold().timeout(const Duration(seconds: 6));
      return pw.ThemeData.withFont(base: regular, bold: bold);
    } catch (_) {
      return null;
    }
  }

  /// The built-in PDF font only knows Latin-1 characters.
  static String _t(String s, pw.ThemeData? theme) {
    if (theme != null) return s;
    final b = StringBuffer();
    for (final r in s.runes) {
      if (r == 0x2019 || r == 0x2018) {
        b.write("'");
      } else if (r == 0x201C || r == 0x201D) {
        b.write('"');
      } else if (r == 0x2013 || r == 0x2014) {
        b.write('-');
      } else if (r == 0x2022) {
        b.write('-');
      } else if (r == 0x2026) {
        b.write('...');
      } else {
        b.write(r < 256 ? String.fromCharCode(r) : '?');
      }
    }
    return b.toString();
  }

  // ------------------------------------------------------------------------
  // Exam papers

  /// Exam paper for the given versions (all versions when [only] is null).
  static Future<Uint8List> buildExamPapers(Exam exam, {int? only, pw.ThemeData? theme}) {
    final doc = pw.Document(title: exam.title, theme: theme);
    final versions = only == null ? List.generate(exam.versionCount, (i) => i + 1) : [only];
    for (final v in versions) {
      final questions = exam.questionsForVersion(v);
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 32),
        header: (ctx) => ctx.pageNumber == 1
            ? pw.SizedBox()
            : pw.Container(
                alignment: pw.Alignment.centerRight,
                margin: const pw.EdgeInsets.only(bottom: 6),
                child: pw.Text(_t('${exam.title} - Version $v', theme),
                    style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
              ),
        footer: (ctx) => pw.Container(
          alignment: pw.Alignment.center,
          child: pw.Text('Version $v  -  page ${ctx.pageNumber}/${ctx.pagesCount}',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
        ),
        build: (_) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(border: pw.Border.all(width: 1)),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                    pw.Text(_t(exam.title, theme), style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
                    if (exam.subject.isNotEmpty) pw.Text(_t(exam.subject, theme), style: const pw.TextStyle(fontSize: 11)),
                    pw.SizedBox(height: 4),
                    pw.Text('Duration: ${exam.duration} min   -   ${questions.length} questions   -   '
                        'Correction: ${exam.correctionType.label}',
                        style: const pw.TextStyle(fontSize: 9)),
                    pw.SizedBox(height: 8),
                    pw.Text('Name: ............................................   Group: ..............',
                        style: const pw.TextStyle(fontSize: 10)),
                  ]),
                ),
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: pw.BoxDecoration(border: pw.Border.all(width: 2)),
                  child: pw.Column(children: [
                    pw.Text('VERSION', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                    pw.Text('$v', style: pw.TextStyle(fontSize: 26, fontWeight: pw.FontWeight.bold)),
                  ]),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 6),
          pw.Text(
            _t('Tick your answers on the answer grid of VERSION $v only. '
                'One or more answers may be correct for each question.', theme),
            style: pw.TextStyle(fontSize: 9, fontStyle: pw.FontStyle.italic),
          ),
          pw.SizedBox(height: 10),
          for (var i = 0; i < questions.length; i++)
            pw.Container(
              margin: const pw.EdgeInsets.only(bottom: 9),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text(_t('${i + 1}. ${questions[i].text}', theme),
                    style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 2),
                for (var o = 0; o < 4; o++)
                  pw.Padding(
                    padding: const pw.EdgeInsets.only(left: 14, top: 1.5),
                    child: pw.Text(_t('${SheetLayout.letters[o]}.  ${questions[i].options[o]}', theme),
                        style: const pw.TextStyle(fontSize: 10)),
                  ),
              ]),
            ),
        ],
      ));
    }
    return doc.save();
  }

  // ------------------------------------------------------------------------
  // Answer grids

  /// Version printed on grid number [index] (0-based): versions alternate so
  /// that neighbours get different versions.
  static int versionForGrid(Exam exam, int index, {int? only}) =>
      only ?? (index % exam.versionCount) + 1;

  /// [count] answer grids, 6 per A4 page.
  static Future<Uint8List> buildAnswerGrids(Exam exam, int count, {int? only, pw.ThemeData? theme}) {
    final doc = pw.Document(title: '${exam.title} - answer grids', theme: theme);
    final pages = (count / SheetLayout.gridsPerPage).ceil();
    for (var p = 0; p < pages; p++) {
      final children = <pw.Widget>[];
      // Cut lines.
      for (var c = 1; c < SheetLayout.gridsPerRow; c++) {
        children.add(_line(SheetLayout.pageMargin + c * SheetLayout.cellW, 3, 0, SheetLayout.pageH - 6));
      }
      for (var r = 1; r < SheetLayout.gridsPerColumn; r++) {
        children.add(_line(3, SheetLayout.pageMargin + r * SheetLayout.cellH, SheetLayout.pageW - 6, 0));
      }
      for (var k = 0; k < SheetLayout.gridsPerPage; k++) {
        final index = p * SheetLayout.gridsPerPage + k;
        if (index >= count) break;
        final (ox, oy) = SheetLayout.frameOriginOnPage(k);
        children.addAll(_grid(exam, versionForGrid(exam, index, only: only), index + 1, ox, oy, theme));
      }
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(children: children),
      ));
    }
    return doc.save();
  }

  static pw.Widget _line(double x, double y, double w, double h) => pw.Positioned(
        left: x * _mm,
        top: y * _mm,
        child: pw.Container(
          width: w == 0 ? 0.01 : w * _mm,
          height: h == 0 ? 0.01 : h * _mm,
          decoration: pw.BoxDecoration(
            border: w == 0
                ? const pw.Border(left: pw.BorderSide(width: 0.5, color: PdfColors.grey500, style: pw.BorderStyle.dashed))
                : const pw.Border(top: pw.BorderSide(width: 0.5, color: PdfColors.grey500, style: pw.BorderStyle.dashed)),
          ),
        ),
      );

  static pw.Widget _at(double x, double y, pw.Widget child) =>
      pw.Positioned(left: x * _mm, top: y * _mm, child: child);

  /// All widgets of one grid whose frame origin is at (ox, oy) mm on the page.
  static List<pw.Widget> _grid(Exam exam, int version, int number, double ox, double oy, pw.ThemeData? theme) {
    final out = <pw.Widget>[];
    const s = SheetLayout.markerSize;
    for (final (cx, cy) in const [
      (0.0, 0.0),
      (SheetLayout.frameW, 0.0),
      (SheetLayout.frameW, SheetLayout.frameH),
      (0.0, SheetLayout.frameH)
    ]) {
      out.add(_at(ox + cx - s / 2, oy + cy - s / 2,
          pw.Container(width: s * _mm, height: s * _mm, color: PdfColors.black)));
    }

    // Header.
    out.add(_at(
      ox + 4,
      oy + 0.2,
      pw.SizedBox(
        width: 58 * _mm,
        height: 21 * _mm,
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(_t(exam.title, theme),
              maxLines: 1, overflow: pw.TextOverflow.clip,
              style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 1),
          pw.Row(children: [
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              color: PdfColors.black,
              child: pw.Text('VERSION $version',
                  style: pw.TextStyle(fontSize: 8, color: PdfColors.white, fontWeight: pw.FontWeight.bold)),
            ),
            pw.SizedBox(width: 6),
            pw.Text('Grid no. $number', style: const pw.TextStyle(fontSize: 6.5, color: PdfColors.grey700)),
          ]),
          pw.SizedBox(height: 4),
          pw.Text('Name: ......................................................', style: const pw.TextStyle(fontSize: 7.5)),
          pw.SizedBox(height: 3.5),
          pw.Text('Group: ................   Date: ....../....../..........', style: const pw.TextStyle(fontSize: 7.5)),
        ]),
      ),
    ));

    // QR code (white margin keeps it readable).
    out.add(_at(
      ox + SheetLayout.qrLeft + 1,
      oy + SheetLayout.qrTop + 1,
      pw.BarcodeWidget(
        barcode: pw.Barcode.qrCode(errorCorrectLevel: pw.BarcodeQRCorrectionLevel.medium),
        data: SheetLayout.qrPayload(exam.id, version),
        width: (SheetLayout.qrSize - 2) * _mm,
        height: (SheetLayout.qrSize - 2) * _mm,
        drawText: false,
      ),
    ));

    // Column letters.
    for (var block = 0; block < 2; block++) {
      for (var o = 0; o < 4; o++) {
        final (cx, _) = SheetLayout.boxCenter(block * 10, o);
        out.add(_at(ox + cx - 2, oy + SheetLayout.lettersY - 1.6,
            pw.SizedBox(
              width: 4 * _mm,
              child: pw.Text(SheetLayout.letters[o],
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
            )));
      }
    }

    // Question numbers and boxes.
    const b = SheetLayout.boxSize;
    for (var q = 0; q < SheetLayout.questionCount; q++) {
      final (_, cy) = SheetLayout.boxCenter(q, 0);
      out.add(_at(ox + SheetLayout.blockNumberX[q ~/ 10], oy + cy - 1.6,
          pw.SizedBox(
            width: 6 * _mm,
            child: pw.Text('${q + 1}',
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
          )));
      for (var o = 0; o < 4; o++) {
        final (cx, cy2) = SheetLayout.boxCenter(q, o);
        out.add(_at(ox + cx - b / 2, oy + cy2 - b / 2,
            pw.Container(
              width: b * _mm,
              height: b * _mm,
              decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.9)),
            )));
      }
    }

    out.add(_at(
      ox + 5,
      oy + SheetLayout.frameH - 3.2,
      pw.SizedBox(
        width: (SheetLayout.frameW - 10) * _mm,
        child: pw.Text(
          'Tick boxes with a dark pen (X or fill). Do not write on the black squares or the QR code.',
          textAlign: pw.TextAlign.center,
          style: const pw.TextStyle(fontSize: 5.2, color: PdfColors.grey800),
        ),
      ),
    ));
    return out;
  }

  // ------------------------------------------------------------------------
  // Answer key

  static Future<Uint8List> buildAnswerKey(Exam exam, {pw.ThemeData? theme}) {
    final doc = pw.Document(title: '${exam.title} - answer key', theme: theme);
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      build: (_) => [
        pw.Text(_t('Answer key - ${exam.title}', theme),
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
        pw.Text('Correction: ${exam.correctionType.label}'
            '${exam.correctionType == CorrectionType.penalized ? ' (penalty ${exam.penalty})' : ''}'
            '   -   total ${exam.totalPoints} pts',
            style: const pw.TextStyle(fontSize: 10)),
        pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 8),
          cellStyle: const pw.TextStyle(fontSize: 8),
          cellAlignment: pw.Alignment.center,
          headers: ['Q', for (var v = 1; v <= exam.versionCount; v++) 'V$v'],
          data: [
            for (var q = 0; q < exam.questions.length; q++)
              [
                '${q + 1}',
                for (var v = 1; v <= exam.versionCount; v++)
                  (exam.answerKey(v)[q].toList()..sort()).map((i) => SheetLayout.letters[i]).join(''),
              ]
          ],
        ),
      ],
    ));
    return doc.save();
  }

  // ------------------------------------------------------------------------

  /// Opens the system print / save-as-PDF dialog.
  static Future<void> printPdf(FutureOr<Uint8List> Function(pw.ThemeData? theme) build, String name) async {
    final theme = await loadTheme();
    try {
      await Printing.layoutPdf(name: name, onLayout: (_) async => build(theme));
    } on MissingPluginException {
      await _saveFallback(await build(theme), name.endsWith('.pdf') ? name : '$name.pdf');
    }
  }

  /// Opens the share sheet (save to files, send by mail...).
  static Future<void> sharePdf(FutureOr<Uint8List> Function(pw.ThemeData? theme) build, String fileName) async {
    final theme = await loadTheme();
    final bytes = await build(theme);
    try {
      await Printing.sharePdf(bytes: bytes, filename: fileName);
    } on MissingPluginException {
      await _saveFallback(bytes, fileName);
    }
  }

  /// Used when the printing plugin has no native code on this build (iPhone
  /// builds made with xcross): saves the PDF with the system "Save to Files"
  /// screen; it can then be printed or shared from the Files app.
  static Future<void> _saveFallback(Uint8List bytes, String fileName) async {
    await FilePicker.platform.saveFile(
      dialogTitle: 'Save PDF',
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      bytes: bytes,
    );
  }
}
