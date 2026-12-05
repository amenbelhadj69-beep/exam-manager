// Makes files for checking the app by hand on a phone or emulator:
//   tool/out/demo/android_check_exam.json   exam to import (Exams > Import a JSON file)
//   tool/out/demo/copy_v2_good.jpg          photo of a student's grid (version 2)
//   tool/out/demo/copy_v2_blurry.jpg        same copy, too blurry/dark -> error screen
//   tool/out/demo/expected.txt              what the app should find
//
// Run: flutter test tool/make_demo_photos_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:exam_manager_flutter/models/exam.dart';
import 'package:exam_manager_flutter/services/grading.dart';
import 'package:exam_manager_flutter/services/omr/omr_scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../test/support/synthetic_sheet.dart';

void main() {
  test('make demo exam + photos', () {
    final map = Map<String, dynamic>.from(jsonDecode(File('assets/sample_exam.json').readAsStringSync()) as Map)
      ..['id'] = 'android-check'
      ..['title'] = 'Android check exam';
    final exam = Exam.fromJson(map);
    const version = 2;
    final key = exam.answerKey(version);

    // Student: right everywhere except Q3 and Q7 (wrong box) and Q10 (blank).
    final ticks = <int, Map<int, TickStyle>>{};
    final ticked = <Set<int>>[];
    for (var q = 0; q < 20; q++) {
      Set<int> t;
      if (q == 9) {
        t = {};
      } else if (q == 2 || q == 6) {
        t = {(key[q].first + 1) % 4};
      } else {
        t = key[q];
      }
      ticked.add(t);
      ticks[q] = {for (final o in t) o: q.isEven ? TickStyle.fill : TickStyle.cross};
    }
    final grade = gradeCopy(exam: exam, version: version, ticked: ticked);

    final sheet = drawSyntheticGrid(examId: exam.id, version: version, ticks: ticks, pxPerMm: 14);
    final good = photograph(sheet, rotateDeg: 6, skew: 0.03, seed: 3);
    final bad = img.adjustColor(
        img.gaussianBlur(photograph(sheet, rotateDeg: -4, seed: 4), radius: 9),
        brightness: 0.35);

    final out = Directory('tool/out/demo')..createSync(recursive: true);
    File('${out.path}/android_check_exam.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert(exam.toJson()));
    final goodJpg = img.encodeJpg(good, quality: 88);
    final badJpg = img.encodeJpg(bad, quality: 88);
    File('${out.path}/copy_v2_good.jpg').writeAsBytesSync(goodJpg);
    File('${out.path}/copy_v2_blurry.jpg').writeAsBytesSync(badJpg);

    // Sanity check with the real reader before using them on the phone.
    final r = OmrScanner.scan(goodJpg);
    expect(r.errors, isEmpty, reason: r.errors.map((e) => e.message).join());
    expect(r.examId, exam.id);
    expect(r.version, version);
    for (var q = 0; q < 20; q++) {
      expect(r.ticked[q], ticked[q], reason: 'Q${q + 1}');
    }
    final rb = OmrScanner.scan(badJpg);
    expect(rb.ok, isFalse);

    File('${out.path}/expected.txt').writeAsStringSync([
      'Exam: ${exam.title} (id ${exam.id}), version $version, ${exam.correctionType.label}',
      'Expected score: ${grade.score} / ${grade.total}  (${grade.scoreOn20.toStringAsFixed(2)}/20)',
      'Wrong: Q3, Q7 - blank: Q10',
      'Blurry photo errors: ${rb.errors.map((e) => e.code).join(', ')}',
    ].join('\n'));
  });
}
