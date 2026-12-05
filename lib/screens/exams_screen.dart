import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/exam.dart';
import '../services/database.dart';
import 'exam_detail_screen.dart';
import 'exam_editor_screen.dart';

/// "Preparing exam": list of exams, create manually or import a JSON file.
class ExamsScreen extends StatefulWidget {
  const ExamsScreen({super.key});

  @override
  State<ExamsScreen> createState() => _ExamsScreenState();
}

class _ExamsScreenState extends State<ExamsScreen> {
  List<Exam> exams = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    final list = await DatabaseService.instance.allExams();
    if (!mounted) return;
    setState(() {
      exams = list;
      loading = false;
    });
  }

  void snack(String message) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  Future<void> createExam() async {
    final exam = await Navigator.push<Exam>(
        context, MaterialPageRoute(builder: (_) => const ExamEditorScreen()));
    if (exam == null) return;
    await DatabaseService.instance.saveExam(exam);
    await refresh();
    snack('Exam "${exam.title}" created.');
  }

  Future<void> importJson() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
    );
    if (result == null || result.files.single.bytes == null) return;
    try {
      final raw = jsonDecode(utf8.decode(result.files.single.bytes!));
      final map = raw is List ? {'questions': raw} : Map<String, dynamic>.from(raw as Map);
      await _importMap(map, result.files.single.name);
    } on FormatException catch (e) {
      _showImportError(e.message);
    } catch (e) {
      _showImportError('The file is not a valid exam JSON ($e).');
    }
  }

  Future<void> _importMap(Map<String, dynamic> map, String fileName) async {
    final exam = Exam.fromJson(map);
    // Ids end up in the QR code: keep them simple.
    exam.id = exam.id.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '-');
    if (exam.id.isEmpty || exam.id.length > 40) exam.id = newId();
    if (exam.questions.length != 20) {
      _showImportError('An exam must contain exactly 20 questions; "$fileName" has ${exam.questions.length}.');
      return;
    }
    final bad = exam.questions.indexWhere((q) => q.text.trim().isEmpty || q.options.any((o) => o.trim().isEmpty));
    if (bad >= 0) {
      _showImportError('Question ${bad + 1} has an empty text or option.');
      return;
    }
    if (exams.any((e) => e.id == exam.id)) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Exam already exists'),
          content: Text('An exam with the same id ("${exam.title}") is already in the list. Replace it?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Import as a copy')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Replace')),
          ],
        ),
      );
      if (replace == null) return;
      if (!replace) exam.id = newId();
    }
    exam.ensureVersions();
    await DatabaseService.instance.saveExam(exam);
    await refresh();
    snack('Exam "${exam.title}" imported (${exam.versionCount} version(s)).');
  }

  void _showImportError(String message) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Import failed'),
        content: Text('$message\n\nExpected format: {"title": "...", "questions": [{"text": "...", '
            '"options": ["..","..","..",".."], "correctAnswers": ["A"]}, ...]}'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
      ),
    );
  }

  Future<void> loadSample() async {
    final text = await rootBundle.loadString('assets/sample_exam.json');
    final map = Map<String, dynamic>.from(jsonDecode(text) as Map)..['id'] = newId();
    await _importMap(map, 'sample_exam.json');
  }

  Future<void> openExam(Exam exam) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ExamDetailScreen(exam: exam)));
    await refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Exam Manager - Exams'),
        actions: [
          IconButton(tooltip: 'Import JSON', onPressed: importJson, icon: const Icon(Icons.upload_file)),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: createExam,
        icon: const Icon(Icons.add),
        label: const Text('New exam'),
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : exams.isEmpty
              ? _empty()
              : RefreshIndicator(
                  onRefresh: refresh,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
                    children: [
                      for (final e in exams)
                        Card(
                          child: ListTile(
                            leading: CircleAvatar(child: Text('${e.versionCount}')),
                            title: Text(e.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Text([
                              if (e.subject.isNotEmpty) e.subject,
                              '${e.questions.length} questions',
                              '${e.versionCount} version(s)',
                              e.shuffleQuestions ? 'shuffled' : 'same order',
                              e.correctionType.label,
                            ].join(' - ')),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => openExam(e),
                          ),
                        ),
                    ],
                  ),
                ),
    );
  }

  Widget _empty() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.assignment_outlined, size: 72, color: Colors.grey),
            const SizedBox(height: 12),
            const Text('No exams yet', style: TextStyle(fontSize: 18)),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: createExam, icon: const Icon(Icons.add), label: const Text('Create an exam')),
            const SizedBox(height: 8),
            OutlinedButton.icon(
                onPressed: importJson, icon: const Icon(Icons.upload_file), label: const Text('Import a JSON file')),
            const SizedBox(height: 8),
            TextButton.icon(
                onPressed: loadSample, icon: const Icon(Icons.science_outlined), label: const Text('Load a sample exam')),
          ]),
        ),
      );
}
