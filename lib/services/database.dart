import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import '../models/correction.dart';
import '../models/exam.dart';

/// Local SQLite database: exams, corrected copies and their photos.
class DatabaseService {
  static final DatabaseService instance = DatabaseService._();
  DatabaseService._();

  Database? _db;

  Future<Database> get db async {
    if (_db != null) return _db!;
    _db = await openDatabase(
      join(await getDatabasesPath(), 'exam_manager.db'),
      version: 2,
      onCreate: (d, v) async {
        await d.execute(
            'CREATE TABLE exams(id TEXT PRIMARY KEY, title TEXT, subject TEXT, duration INTEGER, data TEXT)');
        await d.execute('CREATE TABLE results(id INTEGER PRIMARY KEY AUTOINCREMENT, student TEXT, '
            'examTitle TEXT, version INTEGER, score REAL, total REAL, date TEXT, details TEXT, '
            'examId TEXT, correctionType TEXT, answers TEXT, issues TEXT, source TEXT, edited INTEGER)');
        await _createCopies(d);
      },
      onUpgrade: (d, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          for (final col in const [
            'examId TEXT',
            'correctionType TEXT',
            'answers TEXT',
            'issues TEXT',
            'source TEXT',
            'edited INTEGER',
          ]) {
            await d.execute('ALTER TABLE results ADD COLUMN $col');
          }
          await _createCopies(d);
        }
      },
    );
    return _db!;
  }

  static Future<void> _createCopies(Database d) => d.execute(
      'CREATE TABLE copies(resultId INTEGER PRIMARY KEY, image BLOB, '
      'FOREIGN KEY(resultId) REFERENCES results(id) ON DELETE CASCADE)');

  // ---- exams --------------------------------------------------------------

  Future<List<Exam>> allExams() async {
    final d = await db;
    final rows = await d.query('exams', orderBy: 'title COLLATE NOCASE');
    final exams = <Exam>[];
    for (final r in rows) {
      try {
        var data = r['data'] as String;
        // Version 1 of the app stored the JSON URI-encoded.
        if (data.startsWith('%7B')) data = Uri.decodeComponent(data);
        exams.add(Exam.fromJson(jsonDecode(data) as Map<String, dynamic>));
      } catch (_) {
        // skip a corrupted row instead of breaking the whole list
      }
    }
    return exams;
  }

  Future<void> saveExam(Exam e) async {
    final d = await db;
    await d.insert(
      'exams',
      {
        'id': e.id,
        'title': e.title,
        'subject': e.subject,
        'duration': e.duration,
        'data': e.jsonString(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteExam(String id) async {
    final d = await db;
    await d.delete('exams', where: 'id=?', whereArgs: [id]);
  }

  // ---- corrected copies ----------------------------------------------------

  Future<int> saveResult(CorrectionRecord record, {Uint8List? image}) async {
    final d = await db;
    return d.transaction((txn) async {
      final id = await txn.insert('results', record.toRow());
      if (image != null) {
        await txn.insert('copies', {'resultId': id, 'image': image});
      }
      return id;
    });
  }

  Future<void> updateResult(CorrectionRecord record) async {
    final d = await db;
    await d.update('results', record.toRow(), where: 'id=?', whereArgs: [record.id]);
  }

  Future<List<CorrectionRecord>> results({String? examId}) async {
    final d = await db;
    final rows = await d.rawQuery(
      'SELECT r.*, CASE WHEN c.resultId IS NULL THEN 0 ELSE 1 END AS hasImage '
      'FROM results r LEFT JOIN copies c ON c.resultId = r.id '
      '${examId == null ? '' : 'WHERE r.examId = ? '}'
      'ORDER BY r.date DESC',
      examId == null ? [] : [examId],
    );
    return rows.map(CorrectionRecord.fromRow).toList();
  }

  Future<Uint8List?> copyImage(int resultId) async {
    final d = await db;
    final rows = await d.query('copies', where: 'resultId=?', whereArgs: [resultId]);
    if (rows.isEmpty) return null;
    return rows.first['image'] as Uint8List?;
  }

  Future<void> deleteResult(int id) async {
    final d = await db;
    await d.delete('copies', where: 'resultId=?', whereArgs: [id]);
    await d.delete('results', where: 'id=?', whereArgs: [id]);
  }
}
