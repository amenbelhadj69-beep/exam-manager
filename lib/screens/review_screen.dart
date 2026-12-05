import 'package:flutter/material.dart';

import '../models/correction.dart';
import '../models/exam.dart';
import '../services/database.dart';
import '../services/grading.dart';
import '../services/omr/omr_scanner.dart';
import '../services/sheet_layout.dart';
import '../widgets/answer_grid_editor.dart';
import '../widgets/sheet_photo_view.dart';

/// Shows what was read on a copy (or an empty grid for manual entry), the
/// score, and lets the professor fix answers before sending it to Results.
class ReviewScreen extends StatefulWidget {
  final Exam exam;
  final int version;
  final ScanResult? scan;

  const ReviewScreen({super.key, required this.exam, required this.version, this.scan});

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  late List<Set<int>> answers;
  late List<Set<int>> unclear;
  final Set<int> checked = {};
  final student = TextEditingController();
  bool saving = false;

  ScanResult? get scan => widget.scan;

  @override
  void initState() {
    super.initState();
    answers = scan?.ticked.map((s) => Set<int>.of(s)).toList() ?? List.generate(20, (_) => <int>{});
    unclear = [
      for (var q = 0; q < 20; q++)
        {
          if (scan != null)
            for (var o = 0; o < 4; o++)
              if (scan!.states[q][o] == MarkState.ambiguous) o
        }
    ];
  }

  @override
  void dispose() {
    student.dispose();
    super.dispose();
  }

  GradeResult get grade => gradeCopy(exam: widget.exam, version: widget.version, ticked: answers);

  void toggle(int q, int o) => setState(() {
        answers[q].contains(o) ? answers[q].remove(o) : answers[q].add(o);
        unclear[q].remove(o);
        checked.add(q);
      });

  Set<int> get flagged => {
        for (var q = 0; q < 20; q++)
          if (unclear[q].isNotEmpty) q
      };

  /// Remarks that need the answer key.
  List<String> get keyRemarks {
    final key = widget.exam.answerKey(widget.version);
    return [
      for (var q = 0; q < 20; q++)
        if (answers[q].length > 1 && key[q].length == 1)
          'Question ${q + 1}: ${answers[q].length} boxes ticked, only one answer is correct.'
    ];
  }

  bool get edited {
    if (scan == null) return false;
    final t = scan!.ticked;
    for (var q = 0; q < 20; q++) {
      if (t[q].length != answers[q].length || !t[q].containsAll(answers[q])) return true;
    }
    return false;
  }

  Future<void> save({required bool next}) async {
    if (flagged.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Unclear marks'),
          content: Text('${flagged.length} question(s) still have unclear marks '
              '(${flagged.map((q) => q + 1).join(', ')}). Unclear boxes count as NOT ticked.\n\n'
              'Tap a box on the photo or in the list to decide. Save anyway?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Check them')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save anyway')),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => saving = true);
    final g = grade;
    final record = CorrectionRecord(
      examId: widget.exam.id,
      examTitle: widget.exam.title,
      student: student.text.trim().isEmpty ? 'Unknown student' : student.text.trim(),
      version: widget.version,
      score: g.score,
      total: g.total,
      correctionType: widget.exam.correctionType.key,
      date: DateTime.now(),
      answers: answers,
      issues: scan?.warnings ?? const [],
      source: scan == null ? 'manual' : 'scan',
      editedByHand: edited,
      corners: scan?.corners,
      imageWidth: scan?.imageWidth ?? 0,
      imageHeight: scan?.imageHeight ?? 0,
    );
    await DatabaseService.instance.saveResult(record, image: scan?.imageJpeg);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Saved: ${record.student} - ${AnswerGridEditor.fmt(g.score)}/${AnswerGridEditor.fmt(g.total)}')));
    Navigator.pop(context, next ? 'saved_next' : 'saved');
  }

  @override
  Widget build(BuildContext context) {
    final g = grade;
    final key = widget.exam.answerKey(widget.version);
    final warnings = [
      ...?scan?.warnings.where((w) => w.question == null || !checked.contains(w.question)).map((w) => w.message),
      ...keyRemarks,
    ];
    final wide = MediaQuery.of(context).size.width > 900;

    final photo = scan?.imageJpeg == null
        ? null
        : SheetPhotoView(
            image: scan!.imageJpeg!,
            imageWidth: scan!.imageWidth,
            imageHeight: scan!.imageHeight,
            centers: scan!.boxCenters,
            halfPx: scan!.boxHalfPx,
            ticked: answers,
            correct: key,
            unclear: unclear,
            onTapBox: toggle,
          );

    final details = <Widget>[
      _ScoreCard(exam: widget.exam, version: widget.version, grade: g),
      const SizedBox(height: 8),
      if (scan != null)
        Card(
          color: warnings.isEmpty ? Colors.green.withOpacity(0.1) : Colors.amber.withOpacity(0.15),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(warnings.isEmpty ? Icons.check_circle : Icons.warning_amber,
                    color: warnings.isEmpty ? Colors.green : Colors.amber.shade800),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    warnings.isEmpty ? 'Copy read successfully' : 'Copy read - please check ${warnings.length} point(s)',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ]),
              for (final w in warnings) Padding(padding: const EdgeInsets.only(top: 6), child: Text('- $w')),
            ]),
          ),
        ),
      const SizedBox(height: 8),
      TextField(
        controller: student,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(
          labelText: 'Student name (as written on the grid)',
          prefixIcon: Icon(Icons.person_outline),
        ),
      ),
      const SizedBox(height: 12),
      Text(scan == null ? 'Tap the ticked boxes' : 'Answers read (tap to correct)',
          style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 4),
      AnswerGridEditor(answers: answers, grade: g, flagged: flagged, onToggle: toggle),
      const SizedBox(height: 80),
    ];

    return Scaffold(
      appBar: AppBar(title: Text(scan == null ? 'Manual correction' : 'Check the copy')),
      body: wide && photo != null
          ? Row(children: [
              Expanded(child: Padding(padding: const EdgeInsets.all(8), child: photo)),
              SizedBox(width: 480, child: ListView(padding: const EdgeInsets.all(12), children: details)),
            ])
          : ListView(padding: const EdgeInsets.all(12), children: [
              if (photo != null) SizedBox(height: MediaQuery.of(context).size.height * 0.45, child: photo),
              const SizedBox(height: 8),
              ...details,
            ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: saving ? null : () => save(next: false),
                icon: const Icon(Icons.save),
                label: const Text('Save'),
              ),
            ),
            if (scan != null) ...[
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed: saving ? null : () => save(next: true),
                  icon: const Icon(Icons.navigate_next),
                  label: const Text('Save & next copy'),
                ),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class _ScoreCard extends StatelessWidget {
  final Exam exam;
  final int version;
  final GradeResult grade;
  const _ScoreCard({required this.exam, required this.version, required this.grade});

  @override
  Widget build(BuildContext context) {
    const f = AnswerGridEditor.fmt;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(exam.title, style: const TextStyle(fontWeight: FontWeight.bold)),
              Text('Version $version  -  ${exam.correctionType.label}'
                  '${exam.correctionType == CorrectionType.penalized ? ' (-${exam.penalty})' : ''}'),
              Text('${grade.exactCount} exact, ${grade.blankCount} blank, '
                  '${SheetLayout.questionCount - grade.exactCount - grade.blankCount} wrong/partial'),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${f(grade.score)} / ${f(grade.total)}', style: Theme.of(context).textTheme.headlineSmall),
            Text('${grade.scoreOn20.toStringAsFixed(2)} / 20', style: const TextStyle(color: Colors.grey)),
          ]),
        ]),
      ),
    );
  }
}
