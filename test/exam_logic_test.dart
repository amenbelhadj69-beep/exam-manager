import 'dart:convert';
import 'dart:io';

import 'package:exam_manager_flutter/models/exam.dart';
import 'package:exam_manager_flutter/services/grading.dart';
import 'package:exam_manager_flutter/services/pdf_service.dart';
import 'package:flutter_test/flutter_test.dart';

Exam sampleExam({int versions = 3, bool shuffle = true, CorrectionType type = CorrectionType.strict}) => Exam(
      id: 'e1',
      title: 'Test exam',
      subject: 'Maths',
      versionCount: versions,
      shuffleQuestions: shuffle,
      correctionType: type,
      questions: [
        for (var i = 0; i < 20; i++)
          ExamQuestion(
            id: 'q$i',
            text: 'Question $i',
            options: ['a$i', 'b$i', 'c$i', 'd$i'],
            // question 0 has two correct answers
            correct: i == 0 ? {0, 1} : {i % 4},
          ),
      ],
    );

void main() {
  group('versions', () {
    test('version 1 keeps the order, others are shuffled permutations', () {
      final e = sampleExam(versions: 4);
      expect(e.versions.length, 4);
      expect(e.versions[0], List.generate(20, (i) => i));
      for (final v in e.versions) {
        expect(v.toSet().length, 20);
      }
      expect(e.versions[1], isNot(equals(e.versions[0])));
      expect(e.versions[2], isNot(equals(e.versions[1])));
    });

    test('no shuffle: all versions in the same order', () {
      final e = sampleExam(versions: 3, shuffle: false);
      for (final v in e.versions) {
        expect(v, List.generate(20, (i) => i));
      }
    });

    test('adding versions keeps existing ones (printed sheets stay valid)', () {
      final e = sampleExam(versions: 2);
      final v2 = List.of(e.versions[1]);
      e.versionCount = 5;
      e.ensureVersions();
      expect(e.versions.length, 5);
      expect(e.versions[1], v2);
    });

    test('answer key follows the version order', () {
      final e = sampleExam(versions: 2);
      final order = e.versions[1];
      final key = e.answerKey(2);
      for (var p = 0; p < 20; p++) {
        expect(key[p], e.questions[order[p]].correct);
      }
    });

    test('JSON round trip keeps versions and settings', () {
      final e = sampleExam(versions: 3, type: CorrectionType.penalized)..penalty = 0.5;
      final back = Exam.fromJson(jsonDecode(e.jsonString()) as Map<String, dynamic>);
      expect(back.versions, e.versions);
      expect(back.correctionType, CorrectionType.penalized);
      expect(back.penalty, 0.5);
      expect(back.questions[0].correct, {0, 1});
    });

    test('imports the web-app style JSON (options map, letter answers)', () {
      final json = {
        'examTitle': 'Web exam',
        'numberOfVersions': 2,
        'correction': 'All or nothing',
        'questions': [
          for (var i = 0; i < 20; i++)
            {
              'question': 'Q$i',
              'options': {'A': 'x', 'B': 'y', 'C': 'z', 'D': 't'},
              'correct': 'C',
            }
        ],
      };
      final e = Exam.fromJson(json);
      expect(e.title, 'Web exam');
      expect(e.versionCount, 2);
      expect(e.correctionType, CorrectionType.allOrNothing);
      expect(e.questions.first.correct, {2});
    });

    test('sample asset is a valid 20-question exam', () {
      final e = Exam.fromJson(
          jsonDecode(File('assets/sample_exam.json').readAsStringSync()) as Map<String, dynamic>);
      expect(e.questions.length, 20);
    });
  });

  group('grading (version 1 key: q0={A,B}, qi={i%4})', () {
    List<Set<int>> perfect(Exam e) => e.answerKey(1).map((s) => Set<int>.of(s)).toList();

    test('strict', () {
      final e = sampleExam();
      final a = perfect(e);
      expect(gradeCopy(exam: e, version: 1, ticked: a).score, 20);
      a[0] = {0}; // half of a 2-answer question -> 0
      a[1] = {}; // blank
      a[2] = {3}; // wrong
      expect(gradeCopy(exam: e, version: 1, ticked: a).score, 17);
    });

    test('proportional', () {
      final e = sampleExam(type: CorrectionType.proportional);
      final a = perfect(e);
      a[0] = {0}; // 1 of 2 correct -> 0.5
      a[1] = {1, 2}; // 1 correct, 1 wrong of 3 wrong options -> 1 - 1/3
      a[2] = {0}; // wrong -> 0 (not negative)
      final g = gradeCopy(exam: e, version: 1, ticked: a);
      expect(g.score, closeTo(17 + 0.5 + 2 / 3, 1e-9));
    });

    test('penalised', () {
      final e = sampleExam(type: CorrectionType.penalized)..penalty = 0.25;
      final a = perfect(e);
      a[1] = {}; // blank: 0
      a[2] = {0}; // wrong: -0.25
      a[3] = {0}; // wrong: -0.25
      expect(gradeCopy(exam: e, version: 1, ticked: a).score, 17 - 0.5);
      // never below zero
      final allWrong = List.generate(20, (i) => <int>{(i % 4 + 1) % 4});
      expect(gradeCopy(exam: e, version: 1, ticked: allWrong).score, 0);
    });

    test('all or nothing', () {
      final e = sampleExam(type: CorrectionType.allOrNothing);
      final a = perfect(e);
      expect(gradeCopy(exam: e, version: 1, ticked: a).score, 20);
      a[19] = {};
      expect(gradeCopy(exam: e, version: 1, ticked: a).score, 0);
    });

    test('grading uses the version order', () {
      final e = sampleExam(versions: 3);
      final a = e.answerKey(3).map((s) => Set<int>.of(s)).toList();
      expect(gradeCopy(exam: e, version: 3, ticked: a).score, 20);
      expect(gradeCopy(exam: e, version: 1, ticked: a).score, lessThan(20));
    });
  });

  group('pdf', () {
    test('builds exam papers, 13 answer grids (3 pages) and the key', () async {
      final e = sampleExam(versions: 4);
      e.title = 'Examen de réseaux – session 1';
      final papers = await PdfService.buildExamPapers(e);
      final grids = await PdfService.buildAnswerGrids(e, 13);
      final key = await PdfService.buildAnswerKey(e);
      for (final pdf in [papers, grids, key]) {
        expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-');
      }
      expect(PdfService.versionForGrid(e, 0), 1);
      expect(PdfService.versionForGrid(e, 5), 2);
      Directory('tool/out').createSync(recursive: true);
      File('tool/out/answer_grids.pdf').writeAsBytesSync(grids);
      File('tool/out/exam_papers.pdf').writeAsBytesSync(papers);
      File('tool/out/answer_key.pdf').writeAsBytesSync(key);
    });
  });
}
