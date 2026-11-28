import 'dart:math' as math;

/// Keeps a remote coordinate within a viewport, without moving a fitted image.
double cursorFollowOffset({
  required double offset,
  required double cursor,
  required double extent,
  required double viewport,
  required double scale,
}) {
  if (![offset, cursor, extent, viewport, scale].every((v) => v.isFinite) ||
      viewport <= 0 ||
      extent <= 0 ||
      scale <= 0 ||
      cursor < 0 ||
      cursor >= extent ||
      extent * scale <= viewport) {
    return offset;
  }
  final margin = math.min(48.0, viewport / 4);
  final position = cursor * scale + offset;
  var result = offset;
  if (position < margin) {
    result += margin - position;
  } else if (position > viewport - margin) {
    result -= position - (viewport - margin);
  }
  return result.clamp(viewport - extent * scale, 0.0).toDouble();
}
