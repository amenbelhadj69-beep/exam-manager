// Drives the real app: Dashboard -> Exams (load sample) -> Correction
// (manual copy saved through the Review screen) -> Dashboard figures ->
// Results -> copy detail.
//
// Run on the Android emulator:  flutter test integration_test/app_flow_test.dart -d emulator-5554
// or on the desktop:            flutter test integration_test/app_flow_test.dart -d windows
//
// WARNING: it starts from an empty database (the app's data on that device is
// erased).
import 'dart:io';

import 'package:exam_manager_flutter/main.dart';
import 'package:exam_manager_flutter/models/correction.dart';
import 'package:exam_manager_flutter/services/database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    await deleteDatabase(join(await getDatabasesPath(), 'exam_manager.db'));
  });

  Future<void> settle(WidgetTester t) async {
    // DB calls are real async work: let them finish, then let the UI settle.
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 10));
  }

  Future<void> openTab(WidgetTester t, String label) async {
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
    await settle(t);
  }

  testWidgets('dashboard, exams, manual correction, results', timeout: const Timeout(Duration(minutes: 4)), (t) async {
    await t.pumpWidget(const ExamManagerApp());
    await settle(t);

    debugPrint('STEP 1');
    // 1. Empty dashboard points to the Exams tab.
    expect(find.text('Dashboard'), findsWidgets);
    expect(find.text('Start by creating or importing an exam.'), findsOneWidget);
    await t.tap(find.text('Go to Exams'));
    await settle(t);

    debugPrint('STEP 2');
    // 2. Load the sample exam.
    expect(find.text('No exams yet'), findsOneWidget);
    await t.tap(find.text('Load a sample exam'));
    await settle(t);
    expect(find.text('Sample QCM - Mobile development'), findsOneWidget);

    debugPrint('STEP 3');
    // 3. Dashboard now suggests correcting.
    await openTab(t, 'Dashboard');
    expect(find.text('No corrected copy yet. Correct a few copies to see the statistics here.'), findsOneWidget);
    await t.tap(find.text('Start correcting'));
    await settle(t);
    expect(find.text('START CORRECTING'), findsOneWidget);

    debugPrint('STEP 4');
    // 4. Manual correction through the real Review screen.
    await t.tap(find.text('Enter answers by hand (without photo)'));
    await settle(t);
    expect(find.text('Manual correction'), findsOneWidget);
    await t.tap(find.text('Continue'));
    await settle(t);
    await t.enterText(find.byType(TextField).first, 'Test Student');
    await t.pump();
    final save = find.text('Save');
    await t.ensureVisible(save);
    await settle(t);
    await t.tap(save);
    await settle(t);
    expect(find.textContaining('Saved: Test Student'), findsOneWidget);

    debugPrint('STEP 5');
    // 5. Add two scanned-like copies straight in the database (a photo is
    //    not possible here) so the statistics have something to show.
    final db = DatabaseService.instance;
    final exam = (await t.runAsync(db.allExams))!.single;
    for (final (name, wrong) in [('Alice', 2), ('Bob', 12)]) {
      final key = exam.answerKey(1);
      final answers = [for (var i = 0; i < 20; i++) i < wrong ? {(key[i].first + 1) % 4} : key[i]];
      await t.runAsync(() => db.saveResult(CorrectionRecord(
            examId: exam.id,
            examTitle: exam.title,
            student: name,
            version: 1,
            score: (20 - wrong).toDouble(),
            total: 20,
            correctionType: exam.correctionType.key,
            date: DateTime.now(),
            answers: answers,
          )));
    }

    debugPrint('STEP 6');
    // 6. Dashboard figures.
    await openTab(t, 'Dashboard');
    expect(find.text('Copies corrected'), findsOneWidget);
    expect(find.text('3'), findsWidgets); // 3 copies
    expect(find.text('Score distribution'), findsOneWidget);
    // Average = (0 + 18 + 8) / 3 = 8.7 ; 1 of 3 passed.
    expect(find.text('8.7/20'), findsWidgets);
    expect(find.text('33%'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Hardest questions'), 200);
    expect(find.text('Hardest questions'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Latest corrections'), 200);
    await t.scrollUntilVisible(find.text('Test Student'), 200);
    expect(find.text('Test Student'), findsOneWidget);

    debugPrint('STEP 7');
    // 7. Open a recent copy from the dashboard, then go back.
    await t.tap(find.text('Alice'));
    await settle(t);
    expect(find.textContaining('18'), findsWidgets);
    await t.pageBack();
    await settle(t);

    debugPrint('STEP 8');
    // 8. Results tab lists the 3 copies.
    await openTab(t, 'Results');
    expect(find.text('Test Student'), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Bob'), findsOneWidget);
  });
}
