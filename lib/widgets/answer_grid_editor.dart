import 'package:flutter/material.dart';

import '../services/grading.dart';
import '../services/sheet_layout.dart';

/// The 20 questions with A-D toggles. Shows per question whether the answer is
/// right (green), wrong (red), blank (grey) and the points earned.
class AnswerGridEditor extends StatelessWidget {
  final List<Set<int>> answers;
  final GradeResult? grade;
  final Set<int> flagged; // questions to check (unclear marks)
  final void Function(int question, int option)? onToggle;

  const AnswerGridEditor({
    super.key,
    required this.answers,
    this.grade,
    this.flagged = const {},
    this.onToggle,
  });

  static String fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(children: [
      for (var q = 0; q < answers.length; q++)
        Container(
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: flagged.contains(q) ? Colors.amber.withOpacity(0.18) : null,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Row(children: [
            SizedBox(
              width: 34,
              child: Text('${q + 1}', style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            for (var o = 0; o < SheetLayout.optionCount; o++)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: _Box(
                  letter: SheetLayout.letters[o],
                  ticked: answers[q].contains(o),
                  correct: grade?.questions[q].correct.contains(o) ?? false,
                  showKey: grade != null,
                  onTap: onToggle == null ? null : () => onToggle!(q, o),
                ),
              ),
            const Spacer(),
            if (flagged.contains(q)) const Icon(Icons.warning_amber, color: Colors.amber, size: 20),
            if (grade != null) _result(grade!.questions[q]),
          ]),
        ),
    ]);
  }

  Widget _result(QuestionGrade g) {
    final color = g.isBlank ? Colors.grey : (g.isExact ? Colors.green : (g.earned > 0 ? Colors.orange : Colors.red));
    return SizedBox(
      width: 64,
      child: Text(
        '${g.earned >= 0 ? '+' : ''}${fmt(g.earned)}',
        textAlign: TextAlign.right,
        style: TextStyle(color: color, fontWeight: FontWeight.bold),
      ),
    );
  }
}

class _Box extends StatelessWidget {
  final String letter;
  final bool ticked;
  final bool correct;
  final bool showKey;
  final VoidCallback? onTap;

  const _Box({required this.letter, required this.ticked, required this.correct, required this.showKey, this.onTap});

  @override
  Widget build(BuildContext context) {
    final Color border = showKey && correct ? Colors.green : Colors.grey.shade500;
    final Color fill = !ticked
        ? Colors.transparent
        : (!showKey ? Colors.blue : (correct ? Colors.green : Colors.red));
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 38,
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: ticked ? fill.withOpacity(0.85) : null,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: border, width: showKey && correct ? 2 : 1),
        ),
        child: Text(letter,
            style: TextStyle(fontWeight: FontWeight.bold, color: ticked ? Colors.white : Colors.grey.shade800)),
      ),
    );
  }
}
