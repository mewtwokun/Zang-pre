import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:watch_app/core/ui/sized_cached_image.dart';

void main() {
  int? w(BoxConstraints c, [double dpr = 3]) =>
      SizedCachedImage.decodeWidthFor(c, dpr);

  test('a bounded box decodes at its pixel width', () {
    expect(w(BoxConstraints.tight(const Size(100, 40))), 300);
  });

  test('a tall box keeps room for a wide picture (16:9 of the height)', () {
    // 100 wide, 150 tall: cover on a 16:9 picture needs ~267 logical px wide.
    expect(
      w(BoxConstraints.tight(const Size(100, 150))),
      (150 * 16 / 9 * 3).ceil(),
    );
  });

  test('never decodes wider than the cap', () {
    expect(
      w(BoxConstraints.tight(const Size(1200, 800))),
      SizedCachedImage.maxDecodeWidth,
    );
  });

  test('no usable size leaves the image decoding as before', () {
    expect(w(const BoxConstraints()), isNull);
    expect(w(BoxConstraints.tight(Size.zero)), isNull);
  });

  test('only the height bounded still sizes from it', () {
    expect(w(const BoxConstraints(maxHeight: 90)), (90 * 16 / 9 * 3).ceil());
  });

  testWidgets('an explicit width/height sizes the decode, not the parent', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(devicePixelRatio: 2),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            child: SizedCachedImage(
              imageUrl: 'https://x/a.jpg',
              width: 52,
              height: 52,
            ),
          ),
        ),
      ),
    );
    final img = tester.widget<CachedNetworkImage>(
      find.byType(CachedNetworkImage),
    );
    // 52 px box at 2x: the 16:9 margin (52 * 16/9 * 2 = 185 px) beats 104 px.
    expect(img.memCacheWidth, 185);
  });
}
