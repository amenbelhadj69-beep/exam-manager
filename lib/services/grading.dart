import '../models/exam.dart';

class QuestionGrade {
  final int position; // 0-based position on the student's grid
  final Set<int> ticked;
  final Set<int> correct;
  final double points;
  final double earned;

  const QuestionGrade({
    required this.position,
    required this.ticked,
    required this.correct,
    required this.points,
    required this.earned,
  });

  bool get isBlank => ticked.isEmpty;
  bool get isExact =>
      ticked.length == correct.length && ticked.containsAll(correct);
}

class GradeResult {
  final double score;
  final double total;
  final List<QuestionGrade> questions;

  const GradeResult(this.score, this.total, this.questions);

  /// Score converted to a mark out of 20.
  double get scoreOn20 => total == 0 ? 0 : score / total * 20;
  int get exactCount => questions.where((q) => q.isExact).length;
  int get blankCount => questions.where((q) => q.isBlank).length;
}

/// Grades the boxes ticked on a grid of [version].
/// [ticked] has one entry per printed position (in the version's order).
GradeResult gradeCopy({
  required Exam exam,
  required int version,
  required List<Set<int>> ticked,
  CorrectionType? type,
  double? penalty,
}) {
  final mode = type ?? exam.correctionType;
  final pen = penalty ?? exam.penalty;
  final qs = exam.questionsForVersion(version);
  final total = exam.totalPoints;
  final grades = <QuestionGrade>[];
  var score = 0.0;

  for (var i = 0; i < qs.length; i++) {
    final q = qs[i];
    final t = i < ticked.length ? ticked[i] : <int>{};
    final exact = t.length == q.correct.length && t.containsAll(q.correct);
    double earned;
    switch (mode) {
      case CorrectionType.strict:
      case CorrectionType.allOrNothing:
        earned = exact ? q.points : 0;
      case CorrectionType.penalized:
        earned = t.isEmpty ? 0 : (exact ? q.points : -pen * q.points);
      case CorrectionType.proportional:
        final good = t.where(q.correct.contains).length;
        final bad = t.length - good;
        final wrongOptions = 4 - q.correct.length;
        var ratio = good / q.correct.length -
            (wrongOptions == 0 ? 0 : bad / wrongOptions);
        if (ratio < 0) ratio = 0;
        earned = q.points * ratio;
    }
    score += earned;
    grades.add(QuestionGrade(
      position: i,
      ticked: t,
      correct: q.correct,
      points: q.points,
      earned: earned,
    ));
  }

  if (mode == CorrectionType.allOrNothing) {
    score = grades.every((g) => g.isExact) ? total : 0;
  }
  if (score < 0) score = 0;
  if (score > total) score = total;
  return GradeResult(score, total, grades);
}
