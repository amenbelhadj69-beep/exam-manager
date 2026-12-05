import 'package:flutter/material.dart';

import '../models/exam.dart';
import '../services/sheet_layout.dart';

/// Create or edit an exam (manual entry of the 20 questions + settings).
class ExamEditorScreen extends StatefulWidget {
  final Exam? initial;
  const ExamEditorScreen({super.key, this.initial});

  @override
  State<ExamEditorScreen> createState() => _ExamEditorScreenState();
}

class _ExamEditorScreenState extends State<ExamEditorScreen> {
  late final TextEditingController title;
  late final TextEditingController subject;
  late final TextEditingController duration;
  late List<ExamQuestion> questions;
  late int versionCount;
  late bool shuffle;
  late CorrectionType correctionType;
  late double penalty;

  @override
  void initState() {
    super.initState();
    final e = widget.initial;
    title = TextEditingController(text: e?.title ?? '');
    subject = TextEditingController(text: e?.subject ?? '');
    duration = TextEditingController(text: '${e?.duration ?? 60}');
    questions = e == null
        ? []
        : e.questions
            .map((q) => ExamQuestion(
                id: q.id, text: q.text, options: List.of(q.options), correct: Set.of(q.correct), points: q.points))
            .toList();
    versionCount = e?.versionCount ?? 2;
    shuffle = e?.shuffleQuestions ?? true;
    correctionType = e?.correctionType ?? CorrectionType.strict;
    penalty = e?.penalty ?? 0.25;
  }

  @override
  void dispose() {
    title.dispose();
    subject.dispose();
    duration.dispose();
    super.dispose();
  }

  Future<void> editQuestion(int? index) async {
    final q = await showDialog<ExamQuestion>(
      context: context,
      builder: (_) => QuestionDialog(
        number: (index ?? questions.length) + 1,
        initial: index == null ? null : questions[index],
      ),
    );
    if (q == null) return;
    setState(() {
      if (index == null) {
        questions.add(q);
      } else {
        questions[index] = q;
      }
    });
  }

  void save() {
    if (title.text.trim().isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Enter the exam title.')));
      return;
    }
    if (questions.length != 20) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('An exam needs exactly 20 questions (${questions.length}/20 for now).')));
      return;
    }
    final old = widget.initial;
    final orderChanged = old == null ||
        old.shuffleQuestions != shuffle ||
        old.questions.length != questions.length;
    final exam = Exam(
      id: old?.id ?? newId(),
      title: title.text.trim(),
      subject: subject.text.trim(),
      duration: int.tryParse(duration.text) ?? 60,
      questions: questions,
      versionCount: versionCount,
      shuffleQuestions: shuffle,
      correctionType: correctionType,
      penalty: penalty,
      versions: orderChanged ? null : old.versions,
      createdAt: old?.createdAt,
    );
    if (orderChanged) exam.ensureVersions(regenerate: true);
    Navigator.pop(context, exam);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.initial == null ? 'New exam' : 'Edit exam'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.icon(onPressed: save, icon: const Icon(Icons.save), label: const Text('Save')),
            ),
          ],
        ),
        floatingActionButton: questions.length >= 20
            ? null
            : FloatingActionButton.extended(
                onPressed: () => editQuestion(null),
                icon: const Icon(Icons.add),
                label: Text('Question ${questions.length + 1}/20'),
              ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            TextField(controller: title, decoration: const InputDecoration(labelText: 'Exam title *')),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                  flex: 2,
                  child: TextField(controller: subject, decoration: const InputDecoration(labelText: 'Subject'))),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: duration,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Minutes'),
                ),
              ),
            ]),
            const SizedBox(height: 16),
            ExamSettingsCard(
              versionCount: versionCount,
              shuffle: shuffle,
              correctionType: correctionType,
              penalty: penalty,
              onChanged: (v, s, c, p) => setState(() {
                versionCount = v;
                shuffle = s;
                correctionType = c;
                penalty = p;
              }),
            ),
            const SizedBox(height: 16),
            Text('Questions (${questions.length}/20)', style: Theme.of(context).textTheme.titleMedium),
            if (questions.length < 20)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('Each question has 4 options (A-D) and one or more correct answers.',
                    style: TextStyle(color: Colors.grey)),
              ),
            const SizedBox(height: 8),
            ReorderableListView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              onReorder: (a, b) => setState(() {
                if (b > a) b--;
                questions.insert(b, questions.removeAt(a));
              }),
              children: [
                for (var i = 0; i < questions.length; i++)
                  Card(
                    key: ValueKey(questions[i].id),
                    child: ListTile(
                      leading: ReorderableDragStartListener(index: i, child: CircleAvatar(child: Text('${i + 1}'))),
                      title: Text(questions[i].text, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text('Correct: ${(questions[i].correct.toList()..sort()).map((o) => SheetLayout.letters[o]).join(', ')}'
                          '  -  ${questions[i].points} pt'),
                      onTap: () => editQuestion(i),
                      trailing: IconButton(
                        tooltip: 'Delete question',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => setState(() => questions.removeAt(i)),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
}

/// Number of versions, shuffle and correction type (used by the editor and
/// the exam page).
class ExamSettingsCard extends StatelessWidget {
  final int versionCount;
  final bool shuffle;
  final CorrectionType correctionType;
  final double penalty;
  final void Function(int versions, bool shuffle, CorrectionType type, double penalty) onChanged;

  const ExamSettingsCard({
    super.key,
    required this.versionCount,
    required this.shuffle,
    required this.correctionType,
    required this.penalty,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Expanded(child: Text('Number of versions', style: TextStyle(fontWeight: FontWeight.w600))),
              IconButton.outlined(
                onPressed: versionCount > 1 ? () => onChanged(versionCount - 1, shuffle, correctionType, penalty) : null,
                icon: const Icon(Icons.remove),
              ),
              SizedBox(
                width: 40,
                child: Text('$versionCount',
                    textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
              ),
              IconButton.outlined(
                onPressed: versionCount < 26 ? () => onChanged(versionCount + 1, shuffle, correctionType, penalty) : null,
                icon: const Icon(Icons.add),
              ),
            ]),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Shuffle the order of questions'),
              subtitle: Text(shuffle
                  ? 'Each version gets its own question order (version 1 keeps the original order).'
                  : 'All versions have the same question order.'),
              value: shuffle,
              onChanged: (v) => onChanged(versionCount, v, correctionType, penalty),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<CorrectionType>(
              value: correctionType,
              decoration: const InputDecoration(labelText: 'Type of correction'),
              items: [
                for (final t in CorrectionType.values) DropdownMenuItem(value: t, child: Text(t.label)),
              ],
              onChanged: (t) {
                if (t != null) onChanged(versionCount, shuffle, t, penalty);
              },
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Text(correctionType.description, style: const TextStyle(color: Colors.grey, fontSize: 13)),
            ),
            if (correctionType == CorrectionType.penalized) ...[
              const SizedBox(height: 8),
              Text('Penalty for a wrong answer: ${penalty.toStringAsFixed(2)} x points'),
              Slider(
                value: penalty,
                min: 0,
                max: 1,
                divisions: 20,
                label: penalty.toStringAsFixed(2),
                onChanged: (p) => onChanged(versionCount, shuffle, correctionType, p),
              ),
            ],
          ]),
        ),
      );
}

class QuestionDialog extends StatefulWidget {
  final int number;
  final ExamQuestion? initial;

  const QuestionDialog({super.key, required this.number, this.initial});

  @override
  State<QuestionDialog> createState() => _QuestionDialogState();
}

class _QuestionDialogState extends State<QuestionDialog> {
  late final TextEditingController text;
  late final List<TextEditingController> options;
  late final TextEditingController points;
  late Set<int> correct;
  String? error;

  @override
  void initState() {
    super.initState();
    final q = widget.initial;
    text = TextEditingController(text: q?.text ?? '');
    options = List.generate(4, (i) => TextEditingController(text: q?.options[i] ?? ''));
    points = TextEditingController(text: _fmt(q?.points ?? 1));
    correct = Set.of(q?.correct ?? {});
  }

  static String _fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  @override
  void dispose() {
    text.dispose();
    for (final c in options) {
      c.dispose();
    }
    points.dispose();
    super.dispose();
  }

  void submit() {
    final p = double.tryParse(points.text.replaceAll(',', '.'));
    if (text.text.trim().isEmpty || options.any((c) => c.text.trim().isEmpty)) {
      setState(() => error = 'Fill in the question and the 4 options.');
      return;
    }
    if (correct.isEmpty) {
      setState(() => error = 'Tick at least one correct answer.');
      return;
    }
    if (p == null || p <= 0) {
      setState(() => error = 'Points must be a positive number.');
      return;
    }
    Navigator.pop(
      context,
      ExamQuestion(
        id: widget.initial?.id ?? newId(),
        text: text.text.trim(),
        options: options.map((c) => c.text.trim()).toList(),
        correct: correct,
        points: p,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Question ${widget.number}'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: text,
                maxLines: 3,
                minLines: 1,
                autofocus: widget.initial == null,
                decoration: const InputDecoration(labelText: 'Question'),
              ),
              const SizedBox(height: 8),
              for (var i = 0; i < 4; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Expanded(
                      child: TextField(
                        controller: options[i],
                        decoration: InputDecoration(labelText: 'Option ${SheetLayout.letters[i]}'),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Correct answer',
                      icon: Icon(correct.contains(i) ? Icons.check_box : Icons.check_box_outline_blank,
                          color: correct.contains(i) ? Colors.green : null),
                      onPressed: () => setState(() => correct.contains(i) ? correct.remove(i) : correct.add(i)),
                    ),
                  ]),
                ),
              const SizedBox(height: 4),
              TextField(
                controller: points,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Points'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: submit, child: const Text('OK')),
        ],
      );
}
