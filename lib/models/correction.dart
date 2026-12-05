import 'dart:convert';

import '../services/omr/omr_scanner.dart';

/// One corrected copy, as stored in the database (the photo is stored
/// separately, see DatabaseService.copyImage).
class CorrectionRecord {
  final int? id;
  final String examId;
  final String examTitle;
  final String student;
  final int version;
  final double score;
  final double total;
  final String correctionType;
  final DateTime date;

  /// Ticked boxes per printed position (version order).
  final List<Set<int>> answers;

  /// Problems found when reading the photo (kept for the professor).
  final List<ScanIssue> issues;

  /// 'scan' (photo read automatically) or 'manual'.
  final String source;

  /// True when the professor changed answers the reader detected.
  final bool editedByHand;

  final bool hasImage;

  /// Corner squares in the stored photo (TL, TR, BR, BL), to redraw boxes.
  final List<(double, double)>? corners;
  final int imageWidth;
  final int imageHeight;

  const CorrectionRecord({
    this.id,
    required this.examId,
    required this.examTitle,
    required this.student,
    required this.version,
    required this.score,
    required this.total,
    required this.correctionType,
    required this.date,
    required this.answers,
    this.issues = const [],
    this.source = 'scan',
    this.editedByHand = false,
    this.hasImage = false,
    this.corners,
    this.imageWidth = 0,
    this.imageHeight = 0,
  });

  CorrectionRecord copyWith({
    String? student,
    double? score,
    double? total,
    String? correctionType,
    List<Set<int>>? answers,
    bool? editedByHand,
  }) =>
      CorrectionRecord(
        id: id,
        examId: examId,
        examTitle: examTitle,
        student: student ?? this.student,
        version: version,
        score: score ?? this.score,
        total: total ?? this.total,
        correctionType: correctionType ?? this.correctionType,
        date: date,
        answers: answers ?? this.answers,
        issues: issues,
        source: source,
        editedByHand: editedByHand ?? this.editedByHand,
        hasImage: hasImage,
        corners: corners,
        imageWidth: imageWidth,
        imageHeight: imageHeight,
      );

  double get scoreOn20 => total == 0 ? 0 : score / total * 20;

  Map<String, Object?> toRow() => {
        if (id != null) 'id': id,
        'examId': examId,
        'examTitle': examTitle,
        'student': student,
        'version': version,
        'score': score,
        'total': total,
        'correctionType': correctionType,
        'date': date.toIso8601String(),
        'answers': jsonEncode(answers.map((s) => s.toList()..sort()).toList()),
        'issues': jsonEncode(issues.map((i) => i.toJson()).toList()),
        'source': source,
        'edited': editedByHand ? 1 : 0,
        'details': jsonEncode({
          'corners': corners?.map((p) => [p.$1, p.$2]).toList(),
          'w': imageWidth,
          'h': imageHeight,
        }),
      };

  factory CorrectionRecord.fromRow(Map<String, Object?> r) {
    List<Set<int>> answers = [];
    try {
      final a = jsonDecode('${r['answers'] ?? '[]'}') as List;
      answers = a.map((e) => (e as List).map((x) => (x as num).toInt()).toSet()).toList();
    } catch (_) {}
    List<ScanIssue> issues = [];
    try {
      final a = jsonDecode('${r['issues'] ?? '[]'}') as List;
      issues = a.map((e) => ScanIssue.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    } catch (_) {}
    List<(double, double)>? corners;
    var iw = 0, ih = 0;
    try {
      final d = jsonDecode('${r['details']}') as Map;
      final cs = d['corners'] as List?;
      if (cs != null && cs.length == 4) {
        corners = cs.map((p) => ((p[0] as num).toDouble(), (p[1] as num).toDouble())).toList();
      }
      iw = (d['w'] as num?)?.toInt() ?? 0;
      ih = (d['h'] as num?)?.toInt() ?? 0;
    } catch (_) {}
    return CorrectionRecord(
      id: r['id'] as int?,
      examId: '${r['examId'] ?? ''}',
      examTitle: '${r['examTitle'] ?? ''}',
      student: '${r['student'] ?? 'Unknown student'}',
      version: (r['version'] as num?)?.toInt() ?? 1,
      score: (r['score'] as num?)?.toDouble() ?? 0,
      total: (r['total'] as num?)?.toDouble() ?? 0,
      correctionType: '${r['correctionType'] ?? ''}',
      date: DateTime.tryParse('${r['date']}') ?? DateTime.now(),
      answers: answers,
      issues: issues,
      source: '${r['source'] ?? 'manual'}',
      editedByHand: (r['edited'] as num?) == 1,
      hasImage: (r['hasImage'] as num?) == 1,
      corners: corners,
      imageWidth: iw,
      imageHeight: ih,
    );
  }
}
