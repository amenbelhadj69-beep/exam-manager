/// Geometry of one printed answer grid ("grille").
///
/// The PDF generator and the photo reader (OMR) both use these numbers, so a
/// printed grid and the reader always agree. All values are millimetres in the
/// *frame* coordinate system: the origin is the centre of the top-left black
/// corner square, x grows to the right and y grows downwards.
///
/// Six grids fit on one A4 page (2 columns x 3 rows).
class SheetLayout {
  SheetLayout._();

  static const int questionCount = 20;
  static const int optionCount = 4;
  static const List<String> letters = ['A', 'B', 'C', 'D'];

  // Distance between the centres of the 4 corner squares.
  static const double frameW = 84;
  static const double frameH = 80;
  static const double markerSize = 5;

  // QR code (top-right corner of the grid).
  static const double qrLeft = 64;
  static const double qrTop = 3;
  static const double qrSize = 17;
  static double get qrCenterX => qrLeft + qrSize / 2;
  static double get qrCenterY => qrTop + qrSize / 2;

  // Answer boxes: 2 blocks of 10 questions.
  static const double boxSize = 4;
  static const double firstRowY = 30; // centre of the boxes of question 1
  static const double rowPitch = 4.8;
  static const double optionPitch = 6.2;
  static const List<double> blockNumberX = [3, 45];
  static const List<double> blockFirstBoxX = [12, 54];
  static const double lettersY = 25.5;

  /// Centre of the box for [question] (0..19) / [option] (0..3).
  static (double, double) boxCenter(int question, int option) {
    final block = question ~/ 10;
    final row = question % 10;
    return (
      blockFirstBoxX[block] + option * optionPitch,
      firstRowY + row * rowPitch,
    );
  }

  /// Text stored in the QR code of each grid.
  static String qrPayload(String examId, int version) => 'EXM|$examId|$version';

  /// Parses a QR payload. Returns null when it was not produced by this app.
  static ({String examId, int version})? parseQr(String text) {
    final parts = text.split('|');
    if (parts.length != 3 || parts[0] != 'EXM') return null;
    final version = int.tryParse(parts[2]);
    if (version == null || version < 1) return null;
    return (examId: parts[1], version: version);
  }

  // ---- A4 page placement -------------------------------------------------
  static const double pageW = 210;
  static const double pageH = 297;
  static const double pageMargin = 8;
  static const int gridsPerRow = 2;
  static const int gridsPerColumn = 3;
  static const int gridsPerPage = gridsPerRow * gridsPerColumn;
  static double get cellW => (pageW - 2 * pageMargin) / gridsPerRow;
  static double get cellH => (pageH - 2 * pageMargin) / gridsPerColumn;

  /// Position (mm, from the page's top-left) of the frame origin of the
  /// grid at [index] (0..5) on a page.
  static (double, double) frameOriginOnPage(int index) {
    final col = index % gridsPerRow;
    final row = index ~/ gridsPerRow;
    final cellLeft = pageMargin + col * cellW;
    final cellTop = pageMargin + row * cellH;
    return (cellLeft + (cellW - frameW) / 2, cellTop + (cellH - frameH) / 2);
  }
}
