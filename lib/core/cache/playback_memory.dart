import 'dart:io';

import 'package:flutter/widgets.dart';

/// Frees picture memory when a video starts, on iPhone only. iOS ends apps
/// that use too much RAM, and nobody is looking at posters during playback;
/// they reload from the disk cache when the user comes back.
///
/// Android and iPad are left alone on purpose.
class PlaybackMemory {
  /// True for an iPhone-sized iOS screen. [shortestSide] is in logical px.
  static bool shouldTrim({required bool isIOS, required double shortestSide}) =>
      isIOS && shortestSide < 600;

  static void trimForPlayback(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (!shouldTrim(isIOS: Platform.isIOS, shortestSide: size.shortestSide)) {
      return;
    }
    // Images on screen keep their own reference, so only unused ones go.
    PaintingBinding.instance.imageCache.clear();
  }
}
