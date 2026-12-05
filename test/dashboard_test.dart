import 'package:exam_manager_flutter/models/correction.dart';
import 'package:exam_manager_flutter/models/exam.dart';
import 'package:exam_manager_flutter/screens/dashboard_screen.dart';
import 'package:exam_manager_flutter/services/dashboard_stats.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Exam _exam(String id, {int versions = 2}) => Exam(
      id: id,
      title: 'Exam $id',
      subject: 'S',
      versionCount: versions,
      questions: [
        for (var i = 0; i < 20; i++)
          ExamQuestion(id: '$i', text: 'Question $i', options: ['a', 'b', 'c', 'd'], correct: {0}),
      ],
    );

CorrectionRecord _copy(Exam e, int version, double score, {List<Set<int>>? answers, DateTime? date, String source = 'scan'}) =>
    CorrectionRecord(
      examId: e.id,
      examTitle: e.title,
      student: 's',
      version: version,
      score: score,
      total: 20,
      correctionType: 'strict',
      date: date ?? DateTime(2026, 11, 1),
      answers: answers ?? List.generate(20, (_) => {0}),
      source: source,
    );

void main() {
  test('empty data gives zeros and no crash', () {
    final s = DashboardStats.compute([], []);
    expect(s.copyCount, 0);
    expect(s.average, 0);
    expect(s.passRate, 0);
    expect(s.distribution, everyElement(0));
    expect(s.perExam, isEmpty);
    expect(s.hardestQuestions, isEmpty);
  });

  test('averages, pass rate, bands, last 7 days, reading figures', () {
    final a = _exam('a'), b = _exam('b');
    final now = DateTime(2026, 12, 4);
    final results = [
      _copy(a, 1, 4, date: DateTime(2026, 12, 3)), // band 0-5
      _copy(a, 1, 9.5), // 8-10
      _copy(a, 2, 10), // 10-12 (10 is a pass)
      _copy(b, 1, 20, date: DateTime(2026, 12, 2), source: 'manual'), // 16-20 (20 included)
    ];
    final s = DashboardStats.compute([a, b], results, now: now);
    expect(s.examCount, 2);
    expect(s.copyCount, 4);
    expect(s.average, closeTo((4 + 9.5 + 10 + 20) / 4, 1e-9));
    expect(s.passRate, 0.5);
    expect(s.distribution, [1, 0, 1, 1, 0, 1]);
    expect(s.copiesLast7Days, 2);
    expect(s.scanned, 3);
    expect(s.manual, 1);
    expect(s.perExam.first.title, 'Exam a'); // most copies first
    expect(s.perExam.first.copies, 3);
    expect(s.perExam.first.best, 10);
    expect(s.perExam.first.lowest, 4);
    expect(s.recent.first.date, DateTime(2026, 12, 3));
  });

  test('hardest questions are mapped back through the version order', () {
    final e = _exam('x', versions: 3);
    final v2 = e.versions[1];
    // On version 2, the student gets wrong only the question printed at
    // position 0, which is original question v2[0].
    final answers = List.generate(20, (p) => p == 0 ? {1} : {0});
    final s = DashboardStats.compute([e], [_copy(e, 2, 19, answers: answers), _copy(e, 1, 20)]);
    final hardest = s.hardestQuestions.first;
    expect(hardest.number, v2[0] + 1);
    expect(hardest.answered, 2);
    expect(hardest.exact, 1);
    expect(hardest.successRate, 0.5);
    expect(s.hardestQuestions.length, 5);
  });

  test('copies of deleted exams still count but are skipped for questions', () {
    final e = _exam('gone');
    final s = DashboardStats.compute([], [_copy(e, 1, 12)]);
    expect(s.copyCount, 1);
    expect(s.perExam.single.title, 'Exam gone');
    expect(s.hardestQuestions, isEmpty);
  });

  testWidgets('distribution chart shows the band labels and counts', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: ScoreDistributionChart(counts: [0, 2, 0, 5, 1, 0])),
    ));
    for (final b in scoreBands) {
      expect(find.text(b.$3), findsOneWidget);
    }
    expect(find.text('5'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.text('5'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('10-12/20: 5 copies'), findsOneWidget);
  });
}
