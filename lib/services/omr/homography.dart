/// Perspective transform (3x3 homography) built from 4 point pairs.
class Homography {
  final List<double> h; // 9 values, row-major, h[8] == 1

  const Homography(this.h);

  /// Builds the transform that maps each src[i] to dst[i].
  static Homography? fromPoints(
      List<(double, double)> src, List<(double, double)> dst) {
    assert(src.length == 4 && dst.length == 4);
    final a = List.generate(8, (_) => List<double>.filled(9, 0));
    for (var i = 0; i < 4; i++) {
      final (x, y) = src[i];
      final (u, v) = dst[i];
      a[2 * i] = [x, y, 1, 0, 0, 0, -u * x, -u * y, u];
      a[2 * i + 1] = [0, 0, 0, x, y, 1, -v * x, -v * y, v];
    }
    // Gaussian elimination with partial pivoting.
    for (var col = 0; col < 8; col++) {
      var pivot = col;
      for (var r = col + 1; r < 8; r++) {
        if (a[r][col].abs() > a[pivot][col].abs()) pivot = r;
      }
      if (a[pivot][col].abs() < 1e-12) return null;
      final tmp = a[col];
      a[col] = a[pivot];
      a[pivot] = tmp;
      for (var r = 0; r < 8; r++) {
        if (r == col) continue;
        final f = a[r][col] / a[col][col];
        if (f == 0) continue;
        for (var c = col; c < 9; c++) {
          a[r][c] -= f * a[col][c];
        }
      }
    }
    final h = List<double>.generate(8, (i) => a[i][8] / a[i][i])..add(1);
    return Homography(h);
  }

  (double, double) map(double x, double y) {
    final w = h[6] * x + h[7] * y + h[8];
    return ((h[0] * x + h[1] * y + h[2]) / w, (h[3] * x + h[4] * y + h[5]) / w);
  }
}
