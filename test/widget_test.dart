import 'package:exam_manager_flutter/models/exam.dart';
import 'package:exam_manager_flutter/screens/review_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('manual correction screen computes the score live', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final exam = Exam(
      id: 'w1',
      title: 'Widget exam',
      subject: '',
      versionCount: 1,
      questions: [
        for (var i = 0; i < 20; i++)
          ExamQuestion(id: '$i', text: 'Q$i', options: ['a', 'b', 'c', 'd'], correct: {0}),
      ],
    );
    await tester.pumpWidget(MaterialApp(home: ReviewScreen(exam: exam, version: 1)));
    expect(find.text('0 / 20'), findsOneWidget);

    // Tick "A" (correct) on question 1.
    await tester.tap(find.text('A').first);
    await tester.pump();
    expect(find.text('1 / 20'), findsOneWidget);
  });
}
