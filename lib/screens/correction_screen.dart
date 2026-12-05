import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/exam.dart';
import '../services/database.dart';
import '../services/omr/omr_scanner.dart';
import 'review_screen.dart';

/// "Exam correction": photograph a copy, the app reads the QR code (exam +
/// version) and the ticked boxes, then shows the result to check and save.
class CorrectionScreen extends StatefulWidget {
  final VoidCallback onSaved;
  const CorrectionScreen({super.key, required this.onSaved});

  @override
  State<CorrectionScreen> createState() => _CorrectionScreenState();
}

class _CorrectionScreenState extends State<CorrectionScreen> {
  bool busy = false;
  int savedThisSession = 0;

  bool get _hasCamera => Platform.isAndroid || Platform.isIOS;

  Future<void> startCorrecting({ImageSource? source}) async {
    source ??= _hasCamera ? await _chooseSource() : ImageSource.gallery;
    if (source == null) return;

    Uint8List? bytes;
    try {
      bytes = await _pickImage(source);
    } catch (e) {
      _snack('Could not open the ${source == ImageSource.camera ? 'camera' : 'gallery'}: $e');
      return;
    }
    if (bytes == null || !mounted) return;

    setState(() => busy = true);
    ScanResult scan;
    try {
      scan = await compute(OmrScanner.scan, bytes);
    } catch (e) {
      scan = ScanResult(errors: [ScanIssue('internal', 'The photo could not be analysed ($e).')], warnings: const []);
    }
    final exams = await DatabaseService.instance.allExams();
    if (!mounted) return;
    setState(() => busy = false);

    // Checks that need the database.
    var errors = List<ScanIssue>.of(scan.errors);
    Exam? exam;
    if (scan.examId != null) {
      exam = exams.where((e) => e.id == scan.examId).firstOrNull;
      if (exam == null) {
        errors.insert(
            0,
            ScanIssue('unknown_exam',
                'This grid belongs to an exam that is not saved in the app (id ${scan.examId}).',
                tip: 'Import or create the exam on this phone first, or check that it was not deleted.'));
      } else if (scan.version! > exam.versionCount) {
        errors.insert(
            0,
            ScanIssue('bad_version',
                'The grid is version ${scan.version} but "${exam.title}" has only ${exam.versionCount} version(s).',
                tip: 'The number of versions was reduced after printing: set it back in the exam settings.'));
      }
    }

    if (errors.isNotEmpty || exam == null) {
      final again = await Navigator.push<String>(
        context,
        MaterialPageRoute(builder: (_) => ScanFailedScreen(scan: scan, errors: errors, exam: exam)),
      );
      if (again == 'retry') await startCorrecting(source: source);
      if (again == 'manual') await manualCorrection(exam: exam, version: scan.version);
      return;
    }

    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => ReviewScreen(exam: exam!, version: scan.version!, scan: scan)),
    );
    if (result != null && result.startsWith('saved')) {
      setState(() => savedThisSession++);
      widget.onSaved();
      if (result == 'saved_next') await startCorrecting(source: source);
    }
  }

  Future<ImageSource?> _chooseSource() => showModalBottomSheet<ImageSource>(
        context: context,
        builder: (_) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ]),
        ),
      );

  Future<Uint8List?> _pickImage(ImageSource source) async {
    if (!_hasCamera) {
      // Desktop: plain file picker.
      final r = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
      return r?.files.single.bytes;
    }
    final file = await ImagePicker().pickImage(source: source, maxWidth: 2400, maxHeight: 2400, imageQuality: 92);
    return file?.readAsBytes();
  }

  Future<void> manualCorrection({Exam? exam, int? version}) async {
    final exams = await DatabaseService.instance.allExams();
    if (!mounted) return;
    final ready = exams.where((e) => e.questions.length == 20).toList();
    if (ready.isEmpty) {
      _snack('Create an exam first.');
      return;
    }
    final choice = await showDialog<(Exam, int)>(
      context: context,
      builder: (_) => _ManualDialog(
          exams: ready, initialExam: ready.where((e) => e.id == exam?.id).firstOrNull, initialVersion: version),
    );
    if (choice == null || !mounted) return;
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => ReviewScreen(exam: choice.$1, version: choice.$2)),
    );
    if (result != null && result.startsWith('saved')) {
      setState(() => savedThisSession++);
      widget.onSaved();
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Exam correction')),
        body: Stack(children: [
          ListView(padding: const EdgeInsets.all(16), children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('How to photograph a copy', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const _Tip(Icons.crop_free, 'The whole grid must be visible, with its 4 black corner squares.'),
                  const _Tip(Icons.wb_sunny_outlined, 'Good light, no shadow of the phone, no flash reflection.'),
                  const _Tip(Icons.straighten, 'Phone parallel to the sheet, 15-25 cm away, paper flat.'),
                  const _Tip(Icons.qr_code_2, 'The QR code tells the app which exam and which version it is.'),
                ]),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 64,
              child: FilledButton.icon(
                onPressed: busy ? null : () => startCorrecting(),
                icon: const Icon(Icons.document_scanner, size: 28),
                label: const Text('START CORRECTING', style: TextStyle(fontSize: 18)),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: busy ? null : () => manualCorrection(),
              icon: const Icon(Icons.edit_note),
              label: const Text('Enter answers by hand (without photo)'),
            ),
            const SizedBox(height: 24),
            if (savedThisSession > 0)
              Card(
                color: Colors.green.withOpacity(0.1),
                child: ListTile(
                  leading: const Icon(Icons.check_circle, color: Colors.green),
                  title: Text('$savedThisSession cop${savedThisSession == 1 ? 'y' : 'ies'} corrected in this session'),
                  subtitle: const Text('All corrections are in the Results tab.'),
                ),
              ),
          ]),
          if (busy)
            Container(
              color: Colors.black38,
              alignment: Alignment.center,
              child: const Card(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 16),
                    Text('Reading the copy...'),
                  ]),
                ),
              ),
            ),
        ]),
      );
}

class _Tip extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Tip(this.icon, this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ]),
      );
}

class _ManualDialog extends StatefulWidget {
  final List<Exam> exams;
  final Exam? initialExam;
  final int? initialVersion;
  const _ManualDialog({required this.exams, this.initialExam, this.initialVersion});

  @override
  State<_ManualDialog> createState() => _ManualDialogState();
}

class _ManualDialogState extends State<_ManualDialog> {
  late Exam exam = widget.initialExam ?? widget.exams.first;
  late int version = (widget.initialVersion ?? 1).clamp(1, exam.versionCount);

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Manual correction'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<Exam>(
            value: exam,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Exam'),
            items: [for (final e in widget.exams) DropdownMenuItem(value: e, child: Text(e.title))],
            onChanged: (e) => setState(() {
              exam = e!;
              version = 1;
            }),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            value: version,
            decoration: const InputDecoration(labelText: 'Version'),
            items: [
              for (var v = 1; v <= exam.versionCount; v++) DropdownMenuItem(value: v, child: Text('Version $v')),
            ],
            onChanged: (v) => setState(() => version = v!),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, (exam, version)), child: const Text('Continue')),
        ],
      );
}

/// Shown when a photo cannot be corrected: explains why and how to fix it.
class ScanFailedScreen extends StatelessWidget {
  final ScanResult scan;
  final List<ScanIssue> errors;
  final Exam? exam;
  const ScanFailedScreen({super.key, required this.scan, required this.errors, this.exam});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Copy not recognised')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('The detection is not valid', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  ),
                ]),
                if (exam != null || scan.version != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('QR code read: ${exam?.title ?? 'unknown exam'}'
                        '${scan.version != null ? ', version ${scan.version}' : ''}'),
                  ),
                const SizedBox(height: 8),
                for (final e in errors) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('- ${e.message}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  if (e.tip != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 12, top: 2),
                      child: Text(e.tip!, style: const TextStyle(fontStyle: FontStyle.italic)),
                    ),
                ],
              ]),
            ),
          ),
          const SizedBox(height: 12),
          if (scan.imageJpeg != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(scan.imageJpeg!, height: 320, fit: BoxFit.contain),
            ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, 'retry'),
            icon: const Icon(Icons.photo_camera),
            label: const Text('Retake the photo'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(context, 'manual'),
            icon: const Icon(Icons.edit_note),
            label: const Text('Enter the answers by hand'),
          ),
        ]),
      );
}
