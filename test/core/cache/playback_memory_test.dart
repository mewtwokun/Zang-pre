import 'package:flutter_test/flutter_test.dart';
import 'package:watch_app/core/cache/playback_memory.dart';

void main() {
  test('trims on an iPhone', () {
    expect(PlaybackMemory.shouldTrim(isIOS: true, shortestSide: 390), isTrue);
  });

  test('leaves an iPad alone', () {
    expect(PlaybackMemory.shouldTrim(isIOS: true, shortestSide: 820), isFalse);
  });

  test('never trims on Android, whatever the screen size', () {
    expect(PlaybackMemory.shouldTrim(isIOS: false, shortestSide: 390), isFalse);
    expect(PlaybackMemory.shouldTrim(isIOS: false, shortestSide: 820), isFalse);
  });
}
