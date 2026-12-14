import 'dart:math' as math;

/// Zoom deltas from the physical host mouse, independent of local touch input.
class RemoteMouseZoom {
  double? _previousY;
  DateTime? _previousAt;

  double? update(int buttons, double y, DateTime now) {
    if (buttons & 3 != 3 || !y.isFinite) {
      reset();
      return null;
    }
    final previous = _previousY;
    final at = _previousAt;
    _previousY = y;
    _previousAt = now;
    if (previous == null ||
        at == null ||
        now.difference(at) > const Duration(seconds: 1)) {
      return 1;
    }
    // Up zooms in; cap a single sample to avoid jumps after dropped events.
    final delta = (previous - y).clamp(-120.0, 120.0);
    return math.exp(delta / 240.0);
  }

  void reset() {
    _previousY = null;
    _previousAt = null;
  }
}
