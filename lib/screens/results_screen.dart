import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../models/correction.dart';
import '../models/exam.dart';
import '../services/database.dart';
import '../services/grading.dart';
import '../services/omr/omr_scanner.dart';
import '../services/sheet_layout.dart';
import '../widgets/answer_grid_editor.dart';
import '../widgets/sheet_photo_view.dart';

/// History of corrected copies.
class ResultsScreen extends StatefulWidget {
  const ResultsScreen({super.key});

  @override
  State<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends State<ResultsScreen> {
  List<CorrectionRecord> all = [];
  String? examFilter;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    final list = await DatabaseService.instance.results();
    if (!mounted) return;
    setState(() {
      all = list;
      loading = false;
      if (examFilter != null && !all.any((r) => _examKey(r) == examFilter)) examFilter = null;
    });
  }

  static String _examKey(CorrectionRecord r) => r.examId.isEmpty ? r.examTitle : r.examId;

  List<CorrectionRecord> get shown => examFilter == null ? all : all.where((r) => _examKey(r) == examFilter).toList();

  Future<void> exportCsv() async {
    final rows = shown;
    final b = StringBuffer('student;exam;version;score;total;score_on_20;correction;date;answers\n');
    for (final r in rows) {
      final answers = r.answers.map((s) => (s.toList()..sort()).map((i) => SheetLayout.letters[i]).join()).join(' ');
      String esc(String s) => '"${s.replaceAll('"', '""')}"';
      b.writeln([
        esc(r.student),
        esc(r.examTitle),
        r.version,
        r.score.toStringAsFixed(2),
        r.total.toStringAsFixed(2),
        r.scoreOn20.toStringAsFixed(2),
        r.correctionType,
        r.date.toIso8601String(),
        esc(answers),
      ].join(';'));
    }
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'Export results',
      fileName: 'results.csv',
      type: FileType.custom,
      allowedExtensions: ['csv'],
      bytes: Uint8List.fromList(utf8.encode('﻿$b')),
    );
    if (path != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${rows.length} result(s) exported.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final exams = <String, String>{for (final r in all) _examKey(r): r.examTitle};
    final list = shown;
    final avg = list.isEmpty ? 0.0 : list.map((r) => r.scoreOn20).reduce((a, b) => a + b) / list.length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Results'),
        actions: [
          IconButton(tooltip: 'Export CSV', onPressed: list.isEmpty ? null : exportCsv, icon: const Icon(Icons.download)),
          IconButton(tooltip: 'Refresh', onPressed: refresh, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : all.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('No corrected copy yet.\nUse the Correction tab to correct copies.',
                        textAlign: TextAlign.center),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: refresh,
                  child: ListView(padding: const EdgeInsets.all(12), children: [
                    DropdownButtonFormField<String?>(
                      value: examFilter,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Exam', prefixIcon: Icon(Icons.filter_list)),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('All exams')),
                        for (final e in exams.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onChanged: (v) => setState(() => examFilter = v),
                    ),
                    const SizedBox(height: 8),
                    if (list.isNotEmpty)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                            _Stat('Copies', '${list.length}'),
                            _Stat('Average', '${avg.toStringAsFixed(2)}/20'),
                            _Stat('Best', '${list.map((r) => r.scoreOn20).reduce((a, b) => a > b ? a : b).toStringAsFixed(2)}/20'),
                            _Stat('Lowest', '${list.map((r) => r.scoreOn20).reduce((a, b) => a < b ? a : b).toStringAsFixed(2)}/20'),
                          ]),
                        ),
                      ),
                    for (final r in list)
                      Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: r.scoreOn20 >= 10 ? Colors.green.shade100 : Colors.red.shade100,
                            child: Text(r.scoreOn20.toStringAsFixed(0)),
                          ),
                          title: Text(r.student),
                          subtitle: Text('${r.examTitle} - V${r.version}\n${_date(r.date)}'),
                          isThreeLine: true,
                          trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                            Text('${AnswerGridEditor.fmt(r.score)}/${AnswerGridEditor.fmt(r.total)}',
                                style: const TextStyle(fontWeight: FontWeight.bold)),
                            Row(mainAxisSize: MainAxisSize.min, children: [
                              if (r.hasImage) const Icon(Icons.photo, size: 16, color: Colors.grey),
                              if (r.issues.isNotEmpty) const Icon(Icons.warning_amber, size: 16, color: Colors.amber),
                              if (r.editedByHand || r.source == 'manual') const Icon(Icons.edit, size: 16, color: Colors.grey),
                            ]),
                          ]),
                          onTap: () async {
                            await Navigator.push(context, MaterialPageRoute(builder: (_) => ResultDetailScreen(record: r)));
                            refresh();
                          },
                        ),
                      ),
                  ]),
                ),
    );
  }
}

String _date(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} '
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

class _Stat extends StatelessWidget {
  final String label;
  final String value;
  const _Stat(this.label, this.value);

  @override
  Widget build(BuildContext context) => Column(children: [
        Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
        Text(label, style: const TextStyle(color: Colors.grey, fontSize: 12)),
      ]);
}

/// One corrected copy: the saved photo, the answers and the score.
class ResultDetailScreen extends StatefulWidget {
  final CorrectionRecord record;
  const ResultDetailScreen({super.key, required this.record});

  @override
  State<ResultDetailScreen> createState() => _ResultDetailScreenState();
}

class _ResultDetailScreenState extends State<ResultDetailScreen> {
  late CorrectionRecord record = widget.record;
  Uint8List? image;
  Exam? exam;
  bool editing = false;
  late List<Set<int>> answers = record.answers.map((s) => Set<int>.of(s)).toList();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final img = record.id == null ? null : await DatabaseService.instance.copyImage(record.id!);
    final exams = await DatabaseService.instance.allExams();
    if (!mounted) return;
    setState(() {
      image = img;
      exam = exams.where((e) => e.id == record.examId).firstOrNull;
    });
  }

  GradeResult? get grade => exam == null || answers.length != 20 || record.version > exam!.versionCount
      ? null
      : gradeCopy(exam: exam!, version: record.version, ticked: answers);

  Future<void> saveChanges() async {
    final g = grade;
    final updated = record.copyWith(
      answers: answers,
      score: g?.score,
      total: g?.total,
      correctionType: exam?.correctionType.key,
      editedByHand: true,
    );
    await DatabaseService.instance.updateResult(updated);
    setState(() {
      record = updated;
      editing = false;
    });
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Result updated.')));
  }

  Future<void> rename() async {
    final c = TextEditingController(text: record.student);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Student name'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    final updated = record.copyWith(student: name);
    await DatabaseService.instance.updateResult(updated);
    setState(() => record = updated);
  }

  Future<void> delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete this copy?'),
        content: Text('The correction of ${record.student} and its photo will be deleted.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || record.id == null) return;
    await DatabaseService.instance.deleteResult(record.id!);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final g = grade;
    final projected = record.corners == null ? null : OmrScanner.projectBoxes(record.corners!);
    final key = (exam != null && record.version <= exam!.versionCount) ? exam!.answerKey(record.version) : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(record.student),
        actions: [
          IconButton(tooltip: 'Rename', onPressed: rename, icon: const Icon(Icons.badge_outlined)),
          IconButton(tooltip: 'Delete', onPressed: delete, icon: const Icon(Icons.delete_outline)),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Card(
          child: ListTile(
            title: Text('${record.examTitle} - version ${record.version}'),
            subtitle: Text('${_date(record.date)}  -  ${CorrectionType.parse(record.correctionType).label}'
                '${record.source == 'manual' ? '  -  entered by hand' : ''}'
                '${record.editedByHand && record.source != 'manual' ? '  -  corrected by hand' : ''}'),
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('${AnswerGridEditor.fmt(g?.score ?? record.score)}/${AnswerGridEditor.fmt(g?.total ?? record.total)}',
                  style: Theme.of(context).textTheme.titleLarge),
              Text('${((g?.scoreOn20) ?? record.scoreOn20).toStringAsFixed(2)}/20'),
            ]),
          ),
        ),
        if (exam == null)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('The exam was deleted: the answers are shown without the key.',
                style: TextStyle(color: Colors.grey)),
          ),
        if (record.issues.isNotEmpty)
          Card(
            color: Colors.amber.withOpacity(0.15),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Remarks from the automatic reading', style: TextStyle(fontWeight: FontWeight.bold)),
                for (final i in record.issues) Text('- ${i.message}'),
              ]),
            ),
          ),
        if (image != null) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: MediaQuery.of(context).size.height * 0.5,
            child: SheetPhotoView(
              image: image!,
              imageWidth: record.imageWidth,
              imageHeight: record.imageHeight,
              centers: projected?.$1,
              halfPx: projected?.$2 ?? 0,
              ticked: answers,
              correct: key,
              onTapBox: editing ? (q, o) => setState(() => answers[q].contains(o) ? answers[q].remove(o) : answers[q].add(o)) : null,
            ),
          ),
        ] else if (record.hasImage)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: Text('Answers', style: Theme.of(context).textTheme.titleMedium)),
          if (!editing)
            TextButton.icon(
              onPressed: () => setState(() => editing = true),
              icon: const Icon(Icons.edit),
              label: const Text('Correct by hand'),
            )
          else ...[
            TextButton(
              onPressed: () => setState(() {
                editing = false;
                answers = record.answers.map((s) => Set<int>.of(s)).toList();
              }),
              child: const Text('Cancel'),
            ),
            FilledButton(onPressed: saveChanges, child: const Text('Save')),
          ],
        ]),
        if (answers.length == 20)
          AnswerGridEditor(
            answers: answers,
            grade: g,
            onToggle: editing ? (q, o) => setState(() => answers[q].contains(o) ? answers[q].remove(o) : answers[q].add(o)) : null,
          ),
      ]),
    );
  }
}
