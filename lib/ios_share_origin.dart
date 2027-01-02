import 'package:flutter/material.dart';

/// iPad requires an anchor for its native share popover. Use a point within
/// the active page, not a cached window size from another route or device.
Rect? nexaShareOrigin(BuildContext context) {
  final box = context.findRenderObject();
  if (box is RenderBox && box.hasSize &&
      box.size.width > 1 && box.size.height > 1) {
    final centre = box.localToGlobal(box.size.center(Offset.zero));
    if (centre.dx.isFinite && centre.dy.isFinite) {
      return Rect.fromCenter(center: centre, width: 1, height: 1);
    }
  }
  final size = MediaQuery.sizeOf(context);
  return Rect.fromCenter(center: size.center(Offset.zero), width: 1, height: 1);
}
