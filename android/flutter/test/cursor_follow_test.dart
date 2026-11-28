import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/utils/cursor_follow.dart';

void main() {
  double follow(double offset, double cursor,
          {double extent = 1920, double viewport = 800, double scale = 1}) =>
      cursorFollowOffset(
          offset: offset,
          cursor: cursor,
          extent: extent,
          viewport: viewport,
          scale: scale);

  test('does not pan while the cursor is comfortably visible', () {
    expect(follow(-200, 600), -200);
  });
  test('reveals a cursor beyond either edge with an inset', () {
    expect(follow(0, 1000), -248);
    expect(follow(-800, 200), -152);
  });
  test('clamps at desktop boundaries and handles zoom', () {
    expect(follow(0, 1919), -1120);
    expect(follow(-800, 0), 0);
    expect(follow(0, 600, scale: 2), -448);
  });
  test('leaves fitted views and invalid or other-display positions alone', () {
    expect(follow(100, 300, extent: 600), 100);
    expect(follow(-200, -1), -200);
    expect(follow(-200, 1920), -200);
    expect(follow(-200, double.nan), -200);
    expect(follow(-200, 300, viewport: 0), -200);
  });
}
