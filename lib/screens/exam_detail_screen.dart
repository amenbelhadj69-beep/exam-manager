import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../models/exam.dart';
import '../services/database.dart';
import '../services/pdf_service.dart';
import '../services/sheet_layout.dart';
import 'exam_editor_screen.dart';

/// One exam: settings, PDF generation (exam papers, answer grids, key).
class ExamDetailScreen extends StatefulWidget {
  final Exam exam;
  const ExamDetailScreen({super.key, required this.exam});

  @override
  State<ExamDetailScreen> createState() => _ExamDetailScreenState();
}

class _ExamDetailScreenState extends State<ExamDetailScreen> {
  late Exam exam = widget.exam;
  bool busy = false;

  void snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> run(Future<void> Function() task) async {
    setState(() => busy = true);
    try {
      await task();
    } catch (e) {
      snack('Error: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> updateSettings(int versions, bool shuffle, CorrectionType type, double penalty) async {
    final shuffleChanged = shuffle != exam.shuffleQuestions;
    if (shuffleChanged) {
      final ok = await _confirm('Change question order?',
          'Versions 2 to ${exam.versionCount} will get a new question order. '
              'Answer grids and exam papers already printed for this exam will no longer match: print them again.');
      if (!ok) return;
    }
    setState(() {
      exam.versionCount = versions;
      exam.shuffleQuestions = shuffle;
      exam.correctionType = type;
      exam.penalty = penalty;
      exam.ensureVersions(regenerate: shuffleChanged);
    });
    await DatabaseService.instance.saveExam(exam);
  }

  Future<bool> _confirm(String title, String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Continue')),
          ],
        ),
      ) ??
      false;

  Future<void> edit() async {
    final updated = await Navigator.push<Exam>(
        context, MaterialPageRoute(builder: (_) => ExamEditorScreen(initial: exam)));
    if (updated == null) return;
    await DatabaseService.instance.saveExam(updated);
    setState(() => exam = updated);
    snack('Exam saved.');
  }

  Future<void> delete() async {
    final ok = await _confirm('Delete exam?',
        'The exam "${exam.title}" will be deleted. Corrected copies stay in Results.');
    if (!ok) return;
    await DatabaseService.instance.deleteExam(exam.id);
    if (mounted) Navigator.pop(context);
  }

  Future<void> examPapers(bool share) async {
    int? only;
    if (exam.versionCount > 1) {
      final choice = await showDialog<int>(
        context: context,
        builder: (_) => SimpleDialog(
          title: const Text('Exam paper'),
          children: [
            SimpleDialogOption(
                onPressed: () => Navigator.pop(context, 0), child: Text('All ${exam.versionCount} versions')),
            for (var v = 1; v <= exam.versionCount; v++)
              SimpleDialogOption(onPressed: () => Navigator.pop(context, v), child: Text('Version $v only')),
          ],
        ),
      );
      if (choice == null) return;
      only = choice == 0 ? null : choice;
    }
    final name = '${_safe(exam.title)}_exam${only == null ? '' : '_v$only'}.pdf';
    await run(() => share
        ? PdfService.sharePdf((t) => PdfService.buildExamPapers(exam, only: only, theme: t), name)
        : PdfService.printPdf((t) => PdfService.buildExamPapers(exam, only: only, theme: t), name));
  }

  Future<void> answerGrids(bool share) async {
    final settings = await showDialog<(int, int?)>(
      context: context,
      builder: (_) => _GridDialog(exam: exam),
    );
    if (settings == null) return;
    final (count, only) = settings;
    final name = '${_safe(exam.title)}_answer_grids.pdf';
    await run(() => share
        ? PdfService.sharePdf((t) => PdfService.buildAnswerGrids(exam, count, only: only, theme: t), name)
        : PdfService.printPdf((t) => PdfService.buildAnswerGrids(exam, count, only: only, theme: t), name));
  }

  Future<void> answerKey() async => run(() => PdfService.printPdf(
      (t) => PdfService.buildAnswerKey(exam, theme: t), '${_safe(exam.title)}_answer_key.pdf'));

  Future<void> exportJson() async {
    final bytes = Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(exam.toJson())));
    await run(() async {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Export exam',
        fileName: '${_safe(exam.title)}.json',
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: bytes,
      );
      if (path != null) snack('Exam exported.');
    });
  }

  static String _safe(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9_\-]+'), '_');

  @override
  Widget build(BuildContext context) {
    final complete = exam.questions.length == 20;
    return Scaffold(
      appBar: AppBar(
        title: Text(exam.title),
        actions: [
          IconButton(tooltip: 'Edit questions', onPressed: edit, icon: const Icon(Icons.edit)),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'export') exportJson();
              if (v == 'delete') delete();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'export', child: Text('Export as JSON')),
              PopupMenuItem(value: 'delete', child: Text('Delete exam')),
            ],
          ),
        ],
        bottom: busy ? const PreferredSize(preferredSize: Size.fromHeight(4), child: LinearProgressIndicator()) : null,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text([
            if (exam.subject.isNotEmpty) exam.subject,
            '${exam.duration} min',
            '${exam.questions.length} questions',
            '${exam.totalPoints} pts',
          ].join('  -  ')),
          const SizedBox(height: 12),
          ExamSettingsCard(
            versionCount: exam.versionCount,
            shuffle: exam.shuffleQuestions,
            correctionType: exam.correctionType,
            penalty: exam.penalty,
            onChanged: updateSettings,
          ),
          const SizedBox(height: 16),
          Text('Generate PDF', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (!complete) const Text('The exam needs 20 questions before printing.', style: TextStyle(color: Colors.red)),
          _PdfTile(
            icon: Icons.description_outlined,
            title: 'Exam papers',
            subtitle: 'The questions, one document per version',
            enabled: complete && !busy,
            onPrint: () => examPapers(false),
            onShare: () => examPapers(true),
          ),
          _PdfTile(
            icon: Icons.grid_on,
            title: 'Answer grids (6 per A4 page)',
            subtitle: 'With QR code (exam + version) for automatic correction',
            enabled: complete && !busy,
            onPrint: () => answerGrids(false),
            onShare: () => answerGrids(true),
          ),
          _PdfTile(
            icon: Icons.key_outlined,
            title: 'Answer key',
            subtitle: 'Correct answers of every version',
            enabled: complete && !busy,
            onPrint: answerKey,
          ),
          const SizedBox(height: 16),
          Text('Versions', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (var v = 1; v <= exam.versionCount; v++)
            Card(
              child: ExpansionTile(
                title: Text('Version $v'),
                subtitle: Text('Key: ${exam.answerKey(v).map((s) => (s.toList()..sort()).map((i) => SheetLayout.letters[i]).join()).join(' ')}',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                children: [
                  for (final (i, q) in exam.questionsForVersion(v).indexed)
                    ListTile(
                      dense: true,
                      leading: Text('${i + 1}.'),
                      title: Text(q.text, maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: Text((q.correct.toList()..sort()).map((o) => SheetLayout.letters[o]).join(),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PdfTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool enabled;
  final VoidCallback onPrint;
  final VoidCallback? onShare;

  const _PdfTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.enabled,
    required this.onPrint,
    this.onShare,
  });

  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          enabled: enabled,
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(subtitle),
          onTap: enabled ? onPrint : null,
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (onShare != null)
              IconButton(tooltip: 'Share / save PDF', onPressed: enabled ? onShare : null, icon: const Icon(Icons.share)),
            IconButton(tooltip: 'Preview / print', onPressed: enabled ? onPrint : null, icon: const Icon(Icons.print)),
          ]),
        ),
      );
}

class _GridDialog extends StatefulWidget {
  final Exam exam;
  const _GridDialog({required this.exam});

  @override
  State<_GridDialog> createState() => _GridDialogState();
}

class _GridDialogState extends State<_GridDialog> {
  final count = TextEditingController(text: '30');
  int? only; // null = alternate all versions

  @override
  void dispose() {
    count.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = int.tryParse(count.text) ?? 0;
    final pages = (n / SheetLayout.gridsPerPage).ceil();
    return AlertDialog(
      title: const Text('Answer grids'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          controller: count,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Number of students (grids)'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<int?>(
          value: only,
          decoration: const InputDecoration(labelText: 'Versions'),
          items: [
            DropdownMenuItem(
                value: null,
                child: Text(widget.exam.versionCount == 1 ? 'Version 1' : 'Alternate versions 1-${widget.exam.versionCount}')),
            if (widget.exam.versionCount > 1)
              for (var v = 1; v <= widget.exam.versionCount; v++)
                DropdownMenuItem(value: v, child: Text('Version $v only')),
          ],
          onChanged: (v) => setState(() => only = v),
        ),
        const SizedBox(height: 12),
        Text('$pages A4 page(s), 6 grids per page. Cut along the dashed lines.',
            style: const TextStyle(color: Colors.grey)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: n < 1 || n > 600 ? null : () => Navigator.pop(context, (n, only)),
          child: const Text('Generate'),
        ),
      ],
    );
  }
}
