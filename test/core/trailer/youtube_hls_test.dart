import 'package:flutter_test/flutter_test.dart';
import 'package:watch_app/core/trailer/youtube_hls.dart';

const _master = '''
#EXTM3U
#EXT-X-MEDIA:URI="https://x/audio-a.m3u8",TYPE=AUDIO,GROUP-ID="a",NAME="English",DEFAULT=NO
#EXT-X-MEDIA:URI="audio-b.m3u8",TYPE=AUDIO,GROUP-ID="a",NAME="Japanese",DEFAULT=YES
#EXT-X-STREAM-INF:BANDWIDTH=300000,CODECS="vp09.00.20.08,mp4a.40.2",RESOLUTION=640x360,AUDIO="a"
https://x/360-vp9.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=250000,CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=426x240,AUDIO="a"
https://x/240-avc.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=400000,CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=640x360,AUDIO="a"
https://x/360-avc.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=900000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1920x1080,AUDIO="a"
https://x/1080-avc.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2000000,CODECS="avc1.640034,mp4a.40.2",RESOLUTION=2560x1440,AUDIO="a"
https://x/1440-avc.m3u8
''';

void main() {
  final hls = YoutubeHls.parse(
    _master,
    Uri.parse('https://x/master.m3u8'),
    master: 'https://x/master.m3u8',
  )!;

  test('banner gets the lowest H.264 rendition of at least 360p', () {
    expect(hls.lowVideo, 'https://x/360-avc.m3u8');
  });

  test('banner playlist carries the audio and the same light rendition', () {
    final text = hls.lowMasterText!;
    expect(text, contains('URI="https://x/audio-b.m3u8"'));
    expect(text, contains('RESOLUTION=640x360'));
    expect(text, contains('https://x/360-avc.m3u8'));
    expect(text, isNot(contains('1080')));
  });

  test('HD gets the best H.264 rendition up to 1080p', () {
    expect(hls.hdVideo, 'https://x/1080-avc.m3u8');
  });

  test('audio prefers the default rendition and resolves relative URIs', () {
    expect(hls.audio, 'https://x/audio-b.m3u8');
  });

  test('a playlist with no renditions is rejected', () {
    expect(
      YoutubeHls.parse('#EXTM3U', Uri.parse('https://x/m'), master: 'm'),
      isNull,
    );
  });

  test('banner playlist takes the audio of the variant\'s own group', () {
    const body = '''
#EXTM3U
#EXT-X-MEDIA:URI="a.m3u8",TYPE=AUDIO,GROUP-ID="233",NAME="x",DEFAULT=YES
#EXT-X-MEDIA:URI="b.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="x",DEFAULT=YES
#EXT-X-STREAM-INF:BANDWIDTH=400000,CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=640x360,AUDIO="234"
v360.m3u8
''';
    final h = YoutubeHls.parse(
      body,
      Uri.parse('https://x/m.m3u8'),
      master: 'm',
    )!;
    final text = h.lowMasterText!;
    expect(text, contains('GROUP-ID="234"'));
    expect(text, contains('https://x/b.m3u8'));
    expect(text, isNot(contains('GROUP-ID="233"')));
  });
}
