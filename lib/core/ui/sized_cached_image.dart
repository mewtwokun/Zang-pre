import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// A [CachedNetworkImage] that decodes at the size it is drawn, not at the
/// size of the file. Flutter decodes the whole picture unless told otherwise,
/// so a 1500px cover in a 60px thumbnail cost the same memory as full screen.
///
/// The size comes from the layout, so nothing has to be passed in. It decodes
/// with some margin (the box width, or 16:9 of the box height, whichever is
/// bigger) because `BoxFit.cover` can need more width than the box has for a
/// wide picture in a tall box. If the layout gives no size, nothing changes.
class SizedCachedImage extends StatelessWidget {
  const SizedCachedImage({
    super.key,
    required this.imageUrl,
    this.cacheManager,
    this.httpHeaders,
    this.width,
    this.height,
    this.fit,
    this.alignment = Alignment.center,
    this.fadeInDuration = const Duration(milliseconds: 500),
    this.placeholder,
    this.errorWidget,
  });

  final String imageUrl;
  final BaseCacheManager? cacheManager;
  final Map<String, String>? httpHeaders;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final Alignment alignment;
  final Duration fadeInDuration;
  final PlaceholderWidgetBuilder? placeholder;
  final LoadingErrorWidgetBuilder? errorWidget;

  /// Never decode wider than this, whatever the layout says.
  static const int maxDecodeWidth = 1280;

  /// Decode width in pixels for a box, or null when the layout has no usable
  /// size (then the image decodes as before).
  static int? decodeWidthFor(BoxConstraints c, double devicePixelRatio) {
    final w = c.maxWidth.isFinite ? c.maxWidth : 0.0;
    final h = c.maxHeight.isFinite ? c.maxHeight * 16 / 9 : 0.0;
    final logical = w > h ? w : h;
    if (logical <= 0) return null;
    final px = (logical * devicePixelRatio).ceil();
    return px > maxDecodeWidth ? maxDecodeWidth : px;
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) => CachedNetworkImage(
        imageUrl: imageUrl,
        cacheManager: cacheManager,
        httpHeaders: httpHeaders,
        // An explicit width/height wins over what the parent offers.
        memCacheWidth: decodeWidthFor(
          constraints.tighten(width: width, height: height),
          dpr,
        ),
        width: width,
        height: height,
        fit: fit,
        alignment: alignment,
        fadeInDuration: fadeInDuration,
        placeholder: placeholder,
        errorWidget: errorWidget,
      ),
    );
  }
}
