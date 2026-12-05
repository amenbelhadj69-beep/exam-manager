import 'dart:convert';
import 'dart:math';

/// How a copy is marked.
enum CorrectionType {
  /// A question earns its points only when the ticked boxes are exactly the
  /// correct ones. Anything else gives 0.
  strict('strict', 'Strict'),

  /// Partial credit: each correct box ticked adds a share of the points, each
  /// wrong box ticked removes a share. A question never goes below 0.
  proportional('proportional', 'Proportional'),

  /// Exact answer = full points, wrong answer = minus (penalty x points),
  /// blank = 0. The total never goes below 0.
  penalized('penalized', 'Penalised'),

  /// The student gets the full mark only if every question is exactly right,
  /// otherwise 0.
  allOrNothing('all_or_nothing', 'All or nothing');

  const CorrectionType(this.key, this.label);
  final String key;
  final String label;

  static CorrectionType parse(Object? value) {
    final s = '${value ?? ''}'.toLowerCase().replaceAll(RegExp(r'[\s\-]'), '_');
    for (final t in values) {
      if (t.key == s || t.name.toLowerCase() == s) return t;
    }
    if (s.startsWith('propor')) return proportional;
    if (s.startsWith('penal')) return penalized;
    if (s.contains('nothing') || s.contains('rien')) return allOrNothing;
    return strict;
  }

  String get description => switch (this) {
        strict => 'Full points only when exactly the correct boxes are ticked.',
        proportional =>
          'Partial credit for each correct box, minus a share for each wrong box (min 0 per question).',
        penalized =>
          'Exact answer = +points, wrong answer = -penalty x points, blank = 0.',
        allOrNothing => 'Full mark only if all 20 questions are exactly right.',
      };
}

class ExamQuestion {
  final String id;
  String text;
  List<String> options;
  Set<int> correct;
  double points;

  ExamQuestion({
    required this.id,
    required this.text,
    required this.options,
    required this.correct,
    this.points = 1,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'options': options,
        'correctAnswers': (correct.toList()..sort()),
        'points': points,
      };

  factory ExamQuestion.fromJson(Map<String, dynamic> j) {
    final opts = j['options'] ?? j['choices'] ?? j['answers'];
    List<String> options;
    if (opts is Map) {
      options = ['A', 'B', 'C', 'D']
          .map((k) => '${opts[k] ?? opts[k.toLowerCase()] ?? ''}')
          .toList();
    } else if (opts is List) {
      options = opts
          .map((e) => e is Map ? '${e['text'] ?? e['label'] ?? ''}' : '$e')
          .toList();
    } else {
      throw const FormatException('Question without options');
    }
    if (options.length != 4) {
      throw FormatException(
          'Each question needs exactly 4 options (found ${options.length}).');
    }

    var answers = j['correctAnswers'] ?? j['correct'] ?? j['answer'] ?? [];
    if (answers is! List) answers = [answers];
    final correct = <int>{};
    for (final a in answers) {
      if (a is int) {
        if (a >= 0 && a < 4) correct.add(a);
      } else {
        final s = '$a'.trim().toUpperCase();
        final n = ['A', 'B', 'C', 'D'].indexOf(s);
        if (n >= 0) {
          correct.add(n);
        } else if (int.tryParse(s) != null) {
          final i = int.parse(s);
          if (i >= 0 && i < 4) correct.add(i);
        }
      }
    }
    // Options given as objects with an isCorrect flag.
    if (opts is List) {
      for (var i = 0; i < opts.length; i++) {
        final o = opts[i];
        if (o is Map && (o['correct'] == true || o['isCorrect'] == true)) {
          correct.add(i);
        }
      }
    }
    if (correct.isEmpty) {
      throw const FormatException('A question has no correct answer.');
    }
    return ExamQuestion(
      id: '${j['id'] ?? _newId()}',
      text: '${j['text'] ?? j['question'] ?? j['title'] ?? ''}',
      options: options,
      correct: correct,
      points: (j['points'] as num?)?.toDouble() ?? 1,
    );
  }
}

class Exam {
  String id;
  String title;
  String subject;
  int duration;
  List<ExamQuestion> questions;

  /// Number of versions (each version has its own question order).
  int versionCount;

  /// Shuffle the question order for versions 2..n (version 1 keeps the
  /// original order).
  bool shuffleQuestions;

  CorrectionType correctionType;

  /// Used by [CorrectionType.penalized]: fraction of the question's points
  /// removed for a wrong answer.
  double penalty;

  /// versions[v][position] = index of the question (in [questions]) printed at
  /// that position in version v+1.
  List<List<int>> versions;

  DateTime createdAt;

  Exam({
    required this.id,
    required this.title,
    required this.subject,
    this.duration = 60,
    required this.questions,
    this.versionCount = 1,
    this.shuffleQuestions = true,
    this.correctionType = CorrectionType.strict,
    this.penalty = 0.25,
    List<List<int>>? versions,
    DateTime? createdAt,
  })  : versions = versions ?? [],
        createdAt = createdAt ?? DateTime.now() {
    ensureVersions();
  }

  double get totalPoints => questions.fold(0, (s, q) => s + q.points);

  /// Makes sure [versions] matches [versionCount] / [shuffleQuestions] while
  /// keeping already generated versions unchanged (so sheets that were already
  /// printed stay valid).
  void ensureVersions({bool regenerate = false}) {
    final n = questions.length;
    final identity = List<int>.generate(n, (i) => i);
    bool valid(List<int> p) =>
        p.length == n && (p.toSet().length == n) && p.every((i) => i >= 0 && i < n);

    if (regenerate) versions = [];
    versions = versions.where(valid).toList();
    if (versions.length > versionCount) {
      versions = versions.sublist(0, versionCount);
    }
    if (versions.isEmpty) versions.add(identity);
    versions[0] = identity;
    while (versions.length < versionCount) {
      final v = versions.length + 1;
      final order = List<int>.of(identity);
      if (shuffleQuestions && n > 1) {
        final rnd = Random(_seed('$id#$v'));
        // Avoid producing an order identical to an existing version.
        for (var attempt = 0; attempt < 10; attempt++) {
          order.shuffle(rnd);
          if (!versions.any((o) => _sameList(o, order))) break;
        }
      }
      versions.add(order);
    }
    if (!shuffleQuestions) {
      versions = List.generate(versionCount, (_) => List<int>.of(identity));
    }
  }

  /// Questions in the order printed for [version] (1-based).
  List<ExamQuestion> questionsForVersion(int version) {
    final order = versions[(version - 1).clamp(0, versions.length - 1)];
    return order.map((i) => questions[i]).toList();
  }

  /// Correct boxes per printed position for [version].
  List<Set<int>> answerKey(int version) =>
      questionsForVersion(version).map((q) => q.correct).toList();

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subject': subject,
        'duration': duration,
        'versionCount': versionCount,
        'shuffleQuestions': shuffleQuestions,
        'correctionType': correctionType.key,
        'penalty': penalty,
        'versions': versions,
        'createdAt': createdAt.toIso8601String(),
        'questions': questions.map((q) => q.toJson()).toList(),
      };

  String jsonString() => jsonEncode(toJson());

  factory Exam.fromJson(Map<String, dynamic> j) {
    final rawQuestions = j['questions'];
    if (rawQuestions is! List) {
      throw const FormatException('The JSON must contain a "questions" list.');
    }
    final questions = <ExamQuestion>[];
    for (final q in rawQuestions) {
      questions.add(ExamQuestion.fromJson(Map<String, dynamic>.from(q as Map)));
    }
    List<List<int>>? versions;
    if (j['versions'] is List) {
      try {
        versions = (j['versions'] as List)
            .map((v) => (v as List).map((e) => (e as num).toInt()).toList())
            .toList();
      } catch (_) {
        versions = null;
      }
    }
    final count = (j['versionCount'] ?? j['numberOfVersions'] ?? j['versionsCount'] ?? 1);
    return Exam(
      id: '${j['id'] ?? _newId()}',
      title: '${j['examTitle'] ?? j['title'] ?? 'Imported exam'}',
      subject: '${j['subject'] ?? ''}',
      duration: (j['duration'] as num?)?.toInt() ?? 60,
      questions: questions,
      versionCount: ((count is num) ? count.toInt() : int.tryParse('$count') ?? 1).clamp(1, 26),
      shuffleQuestions: j['shuffleQuestions'] ?? j['shuffle'] ?? true,
      correctionType: CorrectionType.parse(j['correctionType'] ?? j['correction']),
      penalty: (j['penalty'] as num?)?.toDouble() ?? 0.25,
      versions: versions,
      createdAt: DateTime.tryParse('${j['createdAt']}'),
    );
  }
}

String _newId() => DateTime.now().microsecondsSinceEpoch.toString();
String newId() => _newId();

int _seed(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0x7fffffff;
  }
  return h;
}

bool _sameList(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
