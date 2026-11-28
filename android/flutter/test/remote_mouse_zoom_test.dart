import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/utils/remote_mouse_zoom.dart';

void main() {
  final now = DateTime(2026);
  test('requires both buttons and establishes baseline without a zoom jump',
      () {
    final gesture = RemoteMouseZoom();
    expect(gesture.update(1, 500, now), isNull);
    expect(gesture.update(2, 400, now), isNull);
    expect(gesture.update(3, 300, now), 1);
  });
  test('up and down produce inverse zoom factors', () {
    final gesture = RemoteMouseZoom();
    gesture.update(3, 500, now);
    final up = gesture.update(3, 440, now)!;
    final down = gesture.update(3, 500, now)!;
    expect(up, greaterThan(1));
    expect(down, lessThan(1));
    expect(up * down, closeTo(1, 0.000001));
  });
  test('release, stale data and reconnect reset the baseline', () {
    final gesture = RemoteMouseZoom();
    gesture.update(3, 500, now);
    expect(gesture.update(1, 400, now), isNull);
    expect(gesture.update(3, 200, now), 1);
    expect(gesture.update(3, 0, now.add(const Duration(seconds: 2))), 1);
    gesture.reset();
    expect(gesture.update(3, 900, now), 1);
  });
  test('large samples are bounded and invalid coordinates cancel', () {
    final gesture = RemoteMouseZoom();
    gesture.update(3, 900, now);
    expect(gesture.update(3, 0, now), closeTo(math.exp(0.5), 0.000001));
    expect(gesture.update(3, double.nan, now), isNull);
  });
}
