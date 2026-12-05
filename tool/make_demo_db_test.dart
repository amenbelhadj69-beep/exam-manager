// Builds a demo database for screenshots and demos: the sample exam plus a
// second one, and 14 corrected copies with made-up student names. Every copy
// is a simulated photo of a filled answer grid, read by the real scanner, so
// the Results screen shows a real photo with its overlay.
//
// Output: tool/out/demo/exam_manager_demo.db
// Run:    flutter test tool/make_demo_db_test.dart
//
// To load it on an Android emulator with a debug build of the app installed:
//   adb push tool/out/demo/exam_manager_demo.db /data/local/tmp/demo.db
//   adb shell run-as com.example.exam_manager_flutter cp /data/local/tmp/demo.db databases/exam_manager.db
// (this REPLACES the app's data on that device: back it up first)
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:exam_manager_flutter/models/correction.dart';
import 'package:exam_manager_flutter/models/exam.dart';
import 'package:exam_manager_flutter/services/database.dart';
import 'package:exam_manager_flutter/services/grading.dart';
import 'package:exam_manager_flutter/services/omr/omr_scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../test/support/synthetic_sheet.dart';

// Fictional students.
const _students = [
  'Lina Haddad', 'Youssef Mansour', 'Emma Laurent', 'Omar Saidi', 'Ines Garcia',
  'Adam Benali', 'Chloe Martin', 'Rayan Toumi', 'Sofia Rossi', 'Malik Ferhat',
  'Nour Khelifi', 'Lucas Petit', 'Yasmine Amari', 'Hugo Bernard',
];

void main() {
  test('make demo database', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dbPath = p.join(await getDatabasesPath(), 'exam_manager.db');
    await deleteDatabase(dbPath);

    final sample = Map<String, dynamic>.from(jsonDecode(File('assets/sample_exam.json').readAsStringSync()) as Map);
    final exam = Exam.fromJson({...sample, 'id': 'demo-mobile-dev', 'createdAt': DateTime(2026, 11, 20).toIso8601String()});
    final retake = Exam.fromJson({
      ...sample,
      'id': 'demo-mobile-dev-retake',
      'title': 'Mobile development - retake',
      'versionCount': 2,
      'correctionType': 'penalized',
      'createdAt': DateTime(2026, 11, 28).toIso8601String(),
    });
    final db = DatabaseService.instance;
    await db.saveExam(exam);
    await db.saveExam(retake);

    final rnd = Random(2026);
    // Difficulty of each original question: chance a good student misses it.
    final difficulty = List.generate(20, (q) => [5, 12, 17].contains(q) ? 0.55 : 0.12 + rnd.nextDouble() * 0.15);
    final now = DateTime(2026, 12, 4, 16, 30);

    var made = 0;
    for (var i = 0; i < _students.length; i++) {
      final e = i < 11 ? exam : retake;
      final version = 1 + i % e.versionCount;
      final order = e.versions[version - 1];
      final key = e.answerKey(version);
      final skill = 0.35 + rnd.nextDouble() * 0.6;

      final ticks = <int, Map<int, TickStyle>>{};
      for (var pos = 0; pos < 20; pos++) {
        final miss = rnd.nextDouble() < difficulty[order[pos]] + (1 - skill) * 0.6;
        Set<int> t;
        if (!miss) {
          t = key[pos];
        } else if (rnd.nextDouble() < 0.2) {
          t = {}; // left blank
        } else {
          t = {(key[pos].first + 1 + rnd.nextInt(3)) % 4};
        }
        ticks[pos] = {for (final o in t) o: rnd.nextBool() ? TickStyle.fill : TickStyle.cross};
      }

      final sheet = drawSyntheticGrid(examId: e.id, version: version, ticks: ticks, pxPerMm: 12);
      final photo = photograph(sheet, rotateDeg: rnd.nextDouble() * 10 - 5, skew: rnd.nextDouble() * 0.03, seed: i);
      final jpeg = Uint8List.fromList(img.encodeJpg(photo, quality: 85));
      final r = OmrScanner.scan(jpeg);
      expect(r.errors, isEmpty, reason: '${_students[i]}: ${r.errors.map((x) => x.message).join()}');
      expect(r.examId, e.id);
      expect(r.version, version);

      final g = gradeCopy(exam: e, version: version, ticked: r.ticked);
      await db.saveResult(
        CorrectionRecord(
          examId: e.id,
          examTitle: e.title,
          student: _students[i],
          version: version,
          score: g.score,
          total: g.total,
          correctionType: e.correctionType.key,
          date: now.subtract(Duration(days: (13 - i) ~/ 2, minutes: i * 7)),
          answers: r.ticked,
          issues: r.warnings,
          source: 'scan',
          editedByHand: i == 4,
          corners: r.corners,
          imageWidth: r.imageWidth,
          imageHeight: r.imageHeight,
        ),
        image: r.imageJpeg,
      );
      made++;
    }
    expect(made, _students.length);

    await (await db.db).close();
    final out = Directory('tool/out/demo')..createSync(recursive: true);
    File(dbPath).copySync(p.join(out.path, 'exam_manager_demo.db'));
  });
}
