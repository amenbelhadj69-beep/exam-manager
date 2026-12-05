# Exam Manager

**A Flutter app that helps teachers prepare multiple-choice exams and correct them from a phone photo.** It works fully offline.

Exams have 20 questions with 4 options (A–D), and a question can have one or more correct answers. Each exam can have several versions with the questions shuffled. The app prints answer grids with a QR code. To correct a copy, you take a photo of the grid. The app reads the QR code to know the exam and version, detects the ticked boxes, gives a mark, and keeps the photo with the result.

<p align="center">
  <img src="docs/screenshots/01_dashboard.png" width="200" alt="Dashboard">
  <img src="docs/screenshots/07_copy_detail.png" width="200" alt="A corrected copy with its photo">
  <img src="docs/screenshots/04_exam_detail.png" width="200" alt="Exam settings and PDFs">
  <img src="docs/screenshots/02_dashboard_questions.png" width="200" alt="Hardest questions">
</p>

The screenshots use demo data: fictional students and simulated photos. See [Demo data](#demo-data).

## Features

### Dashboard
- **Key figures:** number of exams, number of copies corrected (with how many in the last 7 days), average mark, and pass rate (10/20 or more).
- **Score distribution chart.**
- **Summary per exam.**
- **The 5 hardest questions.** These are the questions with the lowest share of exact answers. Each answer is mapped back to the original question, even when versions shuffle the order.
- **How copies were read:** from a photo, entered by hand, fixed by hand after reading, or saved with warnings.

### Preparing exams
- **Create or import.** Create an exam in the app, or import a JSON file (format below). *Load a sample exam* lets you try the app in one tap.
- **Number of versions:** 1 to 26.
- **Shuffle the order of questions:** yes or no. Version 1 keeps the original order.
- **Type of correction:** strict, proportional, penalised (the penalty can be set), or all-or-nothing.
- **PDFs:**
  - exam papers, one per version
  - **answer grids, 6 per A4 page**, each with a QR code (exam and version) and 4 corner markers
  - an answer key for every version

<p align="center"><img src="docs/screenshots/08_answer_grids.png" width="420" alt="Answer grids, 6 per A4 page"></p>

### Correction
- **START CORRECTING** opens the camera or the gallery.
- The photo is shown with coloured boxes:
  - green = right
  - red = wrong
  - dashed green = correct answer missed
  - amber = unclear mark

  Tap a box to change it, then **Save** or **Save & next copy**.
- **When a copy can't be read, the app says why and how to fix it.** The reasons are:
  - the QR code can't be read
  - a corner marker is missing, or the grid is cut off
  - there are several grids in one photo
  - the photo is too dark, too bright, low contrast, or blurry
  - the exam isn't on this phone, or the version doesn't exist
  - a mark is light, two boxes are ticked on a one-answer question, or the copy is blank
- You can also enter the answers by hand.

### Results
- History of all corrected copies, which you can filter by exam. It shows the average, best and lowest mark.
- Open a copy to see its saved photo with the boxes redrawn. You can correct it by hand, rename the student, or delete it.
- **CSV export** for Excel.

## How the photo reading works

The reader is written in pure Dart, in `lib/services/omr/`. It uses no native computer-vision library. It runs in a background isolate.

1. **Prepare the photo.** Apply the EXIF orientation, resize, convert to grey, and check the quality: brightness, contrast, and blur (variance of the Laplacian).
2. **Find the 4 corner markers.** An adaptive threshold (using an integral image) and connected components find candidate squares. Groups of 4 are then scored to pick the grid.
3. **Correct the perspective.** A homography maps the grid's millimetre layout onto the photo's pixels.
4. **Read the QR code** with `zxing2`, trying the 4 rotations. The QR code identifies the exam and version, and its position also tells which way up the sheet is.
5. **Check the layout.** The app checks that box edges are where they should be, so a wrong set of 4 squares is rejected.
6. **Measure each box.** For each box, compare the dark-pixel ratio inside it with the local white level of the paper. The result is ticked, empty, or unclear.

The PDF generator and the reader use **one shared layout file**, `lib/services/sheet_layout.dart`, so the printed grid and the reader always match.

## Getting started

You need [Flutter](https://docs.flutter.dev/get-started/install) (tested with 3.24.5), plus an Android phone or emulator.

```
flutter pub get
flutter run                 # Android phone or emulator
flutter build apk           # APK in build/app/outputs/flutter-apk/
```

The app also runs on Windows with `flutter run -d windows`. There, the photo comes from a file. This was used for testing.

### JSON import format
```json
{
  "title": "Flutter TP Exam",
  "subject": "Mobile Development",
  "duration": 60,
  "versionCount": 4,
  "shuffleQuestions": true,
  "correctionType": "strict",
  "penalty": 0.25,
  "questions": [
    { "text": "Which language does Flutter use?",
      "options": ["Kotlin", "Dart", "Swift", "Java"],
      "correctAnswers": ["B"],
      "points": 1 }
  ]
}
```
The file needs exactly 20 questions. These variants are also accepted:
- `examTitle` instead of `title`
- `options` as `{"A": .., "B": .., "C": .., "D": ..}`
- `correct` or `answer`, given as letters or 0-based indexes
- `correctionType` values: `strict`, `proportional`, `penalized`, `all_or_nothing`

See [`assets/sample_exam.json`](assets/sample_exam.json) for a full example.

## Tests

```
flutter test                                   # grading, versions, JSON, PDF, photo reader, dashboard
flutter test integration_test -d windows       # real PDF -> image -> simulated photo -> reading, and a full app run
flutter test integration_test/app_flow_test.dart -d <android-device>   # full app run on Android
```

- **Photo reader tests** use simulated photos: rotation (including 90° and 180°), perspective, uneven light, noise and blur. Bad photos, a cut grid and invalid files must be refused with the right reason.
- **End-to-end test** renders the real answer-grid PDF to an image, ticks boxes like a student, distorts the photo, and checks the exam, the version and all 20 answers.
- **Full app test** loads the sample exam, saves a correction through the review screen, and checks the dashboard and the results. It **erases the app's data** on the device it runs on.

### Demo data
- `flutter test tool/make_demo_db_test.dart` builds `tool/out/demo/exam_manager_demo.db`. It holds 2 exams and 14 copies with fictional names. Each copy comes from a simulated photo read by the real scanner. The screenshots above were taken with this database.
- `flutter test tool/make_demo_photos_test.dart` writes an exam JSON, a good photo and a blurry photo of a copy, and `expected.txt` with the expected results. Use them to try the correction by hand on a phone: *Import a JSON file*, then *START CORRECTING › Choose from gallery*.

## Code layout
| Path | What it does |
|---|---|
| `lib/services/sheet_layout.dart` | Position of every element on an answer grid, shared by the PDF and the reader |
| `lib/services/omr/` | Photo reader: corner markers, homography, QR code, ticked boxes, error reasons |
| `lib/services/pdf_service.dart` | Exam papers, answer grids, answer key |
| `lib/services/grading.dart` | The 4 correction types |
| `lib/services/dashboard_stats.dart` | Dashboard statistics |
| `lib/services/database.dart` | SQLite: exams, results, photos of copies |
| `lib/screens/` | Dashboard, Exams, exam editor and detail, Correction, Review, Results |
| `test/`, `integration_test/` | Unit, widget and end-to-end tests |
| `tool/` | Demo-data generators, and the iPhone build helper |

## Limitations
- **The reader has been tested on rendered and simulated photos.** Phone photos of printed sheets vary more (lighting, paper, pens), so check the first copies of a real exam on the review screen.
- **The student's name is not read automatically.** You type it when you save the copy.
- **iPhone is experimental.** A debug build was made from Windows with [xcross](https://github.com/arxdeus/xcross) (see below), but it has not been run on a device yet. On iPhone, printing falls back to *Save to Files*, because the `printing` plugin is CocoaPods-only.

### iPhone build from Windows (experimental)
iOS apps normally need a Mac. [xcross](https://github.com/arxdeus/xcross) builds a **debug** version from Windows, for an iPhone on iOS 17 or later. One-time setup:
1. Install the iOS SDK: run `xcross sdk install <Xcode.xip>`. The Xcode file comes from Apple, with an Apple ID sign-in.
2. Sign in: run `xcross auth`. With a free Apple ID, the app has to be reinstalled every 7 days.
3. Prepare the iPhone: connect it by USB, tap *Trust*, and turn on Developer Mode.
4. Start the tunnel: run `xcross tunnel` in an Administrator terminal, and leave it open.

Then run `.\tool\ios.ps1 flutter run`. The script does three things:
- loads the Visual Studio developer environment
- uses Visual Studio's LLVM linker
- uses a recent Flutter (3.50.1 was used; 3.24.5 can't build iOS without Xcode)

Edit the paths at the top of the script to match your machine.
