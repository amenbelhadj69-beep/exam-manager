import 'dart:io';

import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'screens/correction_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/exams_screen.dart';
import 'screens/results_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // On Windows / Linux / macOS desktop (used for testing) SQLite goes through FFI.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  runApp(const ExamManagerApp());
}

class ExamManagerApp extends StatelessWidget {
  const ExamManagerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Exam Manager',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff6250a4)),
          useMaterial3: true,
          inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
        ),
        home: const HomePage(),
      );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0;

  // Bumped so the Dashboard / Results tabs reload their data when shown or
  // after a correction is saved.
  int dashboardRevision = 0;
  int resultsRevision = 0;

  void openTab(int i) => setState(() {
        tab = i;
        if (i == 0) dashboardRevision++;
        if (i == 3) resultsRevision++;
      });

  @override
  Widget build(BuildContext context) {
    final pages = [
      DashboardScreen(key: ValueKey(dashboardRevision), onOpenTab: openTab),
      const ExamsScreen(),
      CorrectionScreen(onSaved: () => setState(() {
            resultsRevision++;
            dashboardRevision++;
          })),
      ResultsScreen(key: ValueKey(resultsRevision)),
    ];
    return Scaffold(
      body: IndexedStack(index: tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: openTab,
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Dashboard'),
          NavigationDestination(icon: Icon(Icons.quiz_outlined), selectedIcon: Icon(Icons.quiz), label: 'Exams'),
          NavigationDestination(
              icon: Icon(Icons.document_scanner_outlined),
              selectedIcon: Icon(Icons.document_scanner),
              label: 'Correction'),
          NavigationDestination(icon: Icon(Icons.history), label: 'Results'),
        ],
      ),
    );
  }
}
