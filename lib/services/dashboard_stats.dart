import '../models/correction.dart';
import '../models/exam.dart';

/// Score bands (out of 20) used by the distribution chart.
const scoreBands = <(double, double, String)>[
  (0, 5, '0-5'),
  (5, 8, '5-8'),
  (8, 10, '8-10'),
  (10, 12, '10-12'),
  (12, 16, '12-16'),
  (16, 20.0001, '16-20'),
];

/// Summary of one exam's corrected copies.
class ExamSummary {
  final String examId;
  final String title;
  final int copies;
  final double average;
  final double passRate;
  final double best;
  final double lowest;
  const ExamSummary({
    required this.examId,
    required this.title,
    required this.copies,
    required this.average,
    required this.passRate,
    required this.best,
    required this.lowest,
  });
}

/// How often one question (in the exam's original order) was answered exactly.
class QuestionStat {
  final String examTitle;
  final int number; // 1-based, original order
  final String text;
  final int answered;
  final int exact;
  const QuestionStat({
    required this.examTitle,
    required this.number,
    required this.text,
    required this.answered,
    required this.exact,
  });
  double get successRate => answered == 0 ? 0 : exact / answered;
}

/// Everything the dashboard shows, computed from the exams and the results.
class DashboardStats {
  final int examCount;
  final int copyCount;
  final int copiesLast7Days;
  final double average; // out of 20
  final double passRate; // share of copies >= 10/20
  final List<int> distribution; // copies per [scoreBands] entry
  final List<ExamSummary> perExam; // most corrected first
  final List<QuestionStat> hardestQuestions; // lowest success first
  final int scanned;
  final int manual;
  final int editedByHand;
  final int withWarnings;
  final List<CorrectionRecord> recent;

  const DashboardStats({
    required this.examCount,
    required this.copyCount,
    required this.copiesLast7Days,
    required this.average,
    required this.passRate,
    required this.distribution,
    required this.perExam,
    required this.hardestQuestions,
    required this.scanned,
    required this.manual,
    required this.editedByHand,
    required this.withWarnings,
    required this.recent,
  });

  factory DashboardStats.compute(List<Exam> exams, List<CorrectionRecord> results, {DateTime? now}) {
    now ??= DateTime.now();
    final scores = results.map((r) => r.scoreOn20).toList();
    final dist = List<int>.filled(scoreBands.length, 0);
    for (final s in scores) {
      final i = scoreBands.indexWhere((b) => s >= b.$1 && s < b.$2);
      dist[i < 0 ? (s < 0 ? 0 : scoreBands.length - 1) : i]++;
    }

    // Per exam (grouped by id, or by title for copies from the old app).
    final groups = <String, List<CorrectionRecord>>{};
    for (final r in results) {
      groups.putIfAbsent(r.examId.isEmpty ? r.examTitle : r.examId, () => []).add(r);
    }
    final perExam = groups.entries.map((e) {
      final s = e.value.map((r) => r.scoreOn20).toList();
      return ExamSummary(
        examId: e.key,
        title: e.value.first.examTitle,
        copies: s.length,
        average: _mean(s),
        passRate: s.where((x) => x >= 10).length / s.length,
        best: s.reduce((a, b) => a > b ? a : b),
        lowest: s.reduce((a, b) => a < b ? a : b),
      );
    }).toList()
      ..sort((a, b) => b.copies.compareTo(a.copies));

    // Success rate of every question, mapped back to the original order.
    final byId = {for (final e in exams) e.id: e};
    final stats = <String, List<int>>{}; // key -> [answered, exact]
    final meta = <String, (Exam, int)>{};
    for (final r in results) {
      final exam = byId[r.examId];
      if (exam == null || exam.versions.isEmpty) continue;
      final order = exam.versions[(r.version - 1).clamp(0, exam.versions.length - 1)];
      for (var pos = 0; pos < order.length && pos < r.answers.length; pos++) {
        final qi = order[pos];
        if (qi < 0 || qi >= exam.questions.length) continue;
        final correct = exam.questions[qi].correct;
        final t = r.answers[pos];
        final key = '${exam.id}#$qi';
        final s = stats.putIfAbsent(key, () => [0, 0]);
        meta[key] = (exam, qi);
        s[0]++;
        if (t.length == correct.length && t.containsAll(correct)) s[1]++;
      }
    }
    final questions = stats.entries.map((e) {
      final (exam, qi) = meta[e.key]!;
      return QuestionStat(
        examTitle: exam.title,
        number: qi + 1,
        text: exam.questions[qi].text,
        answered: e.value[0],
        exact: e.value[1],
      );
    }).toList()
      ..sort((a, b) {
        final c = a.successRate.compareTo(b.successRate);
        return c != 0 ? c : b.answered.compareTo(a.answered);
      });

    final sorted = List<CorrectionRecord>.of(results)..sort((a, b) => b.date.compareTo(a.date));
    final weekAgo = now.subtract(const Duration(days: 7));

    return DashboardStats(
      examCount: exams.length,
      copyCount: results.length,
      copiesLast7Days: results.where((r) => r.date.isAfter(weekAgo)).length,
      average: _mean(scores),
      passRate: scores.isEmpty ? 0 : scores.where((x) => x >= 10).length / scores.length,
      distribution: dist,
      perExam: perExam,
      hardestQuestions: questions.take(5).toList(),
      scanned: results.where((r) => r.source == 'scan').length,
      manual: results.where((r) => r.source != 'scan').length,
      editedByHand: results.where((r) => r.editedByHand).length,
      withWarnings: results.where((r) => r.issues.isNotEmpty).length,
      recent: sorted.take(5).toList(),
    );
  }

  static double _mean(List<double> xs) => xs.isEmpty ? 0 : xs.reduce((a, b) => a + b) / xs.length;
}
