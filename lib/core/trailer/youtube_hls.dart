import 'dart:convert';
import 'dart:io';

/// One video rendition from a YouTube HLS master playlist.
class HlsVariant {
  const HlsVariant({
    required this.url,
    required this.height,
    required this.bandwidth,
    required this.avc,
    this.info = '',
    this.audioGroup,
  });

  final String url;

  /// The variant's own `#EXT-X-STREAM-INF` line, kept so a smaller playlist
  /// can be written back out.
  final String info;

  /// The `AUDIO="…"` group this variant plays with.
  final String? audioGroup;
  final int height;
  final int bandwidth;

  /// H.264, which every phone decodes in hardware. VP9/AV1 renditions of the
  /// same height are skipped when an H.264 one exists.
  final bool avc;
}

/// A trailer's HLS playlist: the master (video + audio, any quality), the
/// individual video renditions, and one audio rendition.
class YoutubeHls {
  const YoutubeHls({
    required this.master,
    required this.variants,
    required this.audio,
    this.audioLines = const {},
  });

  final String master;
  final List<HlsVariant> variants;
  final String? audio;

  /// Audio `#EXT-X-MEDIA` lines (absolute URIs) by their GROUP-ID.
  final Map<String, String> audioLines;

  List<HlsVariant> get _pool {
    final avc = variants.where((v) => v.avc).toList();
    return List.of(avc.isNotEmpty ? avc : variants)
      ..sort((a, b) => a.height.compareTo(b.height));
  }

  /// Light video-only rendition for the muted, cover-fitted banner: the lowest
  /// one of at least 360p, else the lowest there is.
  String? get lowVideo {
    final pool = _pool;
    if (pool.isEmpty) return null;
    return pool
        .firstWhere((v) => v.height >= 360, orElse: () => pool.first)
        .url;
  }

  /// A one-variant master playlist: the same light rendition as [lowVideo]
  /// plus the audio. The banner player can't attach a separate audio track,
  /// so without this its unmute button would play nothing.
  String? get lowMasterText {
    final pool = _pool;
    if (pool.isEmpty) return null;
    final v = pool.firstWhere((v) => v.height >= 360, orElse: () => pool.first);
    // The variant only plays the audio of its own group, so take that line.
    final a = audioLines[v.audioGroup];
    if (v.info.isEmpty || a == null) return null;
    return '#EXTM3U\n$a\n${v.info}\n${v.url}\n';
  }

  /// Best video-only rendition up to 1080p (a trailer needs no more).
  String? get hdVideo {
    final pool = _pool;
    if (pool.isEmpty) return null;
    final fit = pool.where((v) => v.height <= 1080).toList();
    return (fit.isNotEmpty ? fit.last : pool.first).url;
  }

  /// Parses a master playlist. Relative URIs are resolved against [base].
  static YoutubeHls? parse(String body, Uri base, {required String master}) {
    final lines = const LineSplitter().convert(body);
    final variants = <HlsVariant>[];
    String? audio;
    final audioLines = <String, String>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.startsWith('#EXT-X-MEDIA:') && line.contains('TYPE=AUDIO')) {
        final attrs = _attrs(line);
        final uri = attrs['URI'];
        if (uri != null && (audio == null || attrs['DEFAULT'] == 'YES')) {
          audio = base.resolve(uri).toString();
          final group = attrs['GROUP-ID'];
          if (group != null &&
              (attrs['DEFAULT'] == 'YES' || !audioLines.containsKey(group))) {
            audioLines[group] = line.replaceFirst(
              uri,
              base.resolve(uri).toString(),
            );
          }
        }
      } else if (line.startsWith('#EXT-X-STREAM-INF:')) {
        final next = i + 1 < lines.length ? lines[i + 1].trim() : '';
        if (next.isEmpty || next.startsWith('#')) continue;
        final attrs = _attrs(line);
        final res = RegExp(
          r'^(\d+)x(\d+)$',
        ).firstMatch(attrs['RESOLUTION'] ?? '');
        if (res == null) continue;
        variants.add(
          HlsVariant(
            url: base.resolve(next).toString(),
            height: int.parse(res.group(2)!),
            bandwidth: int.tryParse(attrs['BANDWIDTH'] ?? '') ?? 0,
            avc: (attrs['CODECS'] ?? '').contains('avc1'),
            info: line,
            audioGroup: attrs['AUDIO'],
          ),
        );
      }
    }
    if (variants.isEmpty) return null;
    return YoutubeHls(
      master: master,
      variants: variants,
      audio: audio,
      audioLines: audioLines,
    );
  }

  /// `KEY=value,KEY2="quoted, value"` → map, quotes stripped.
  static Map<String, String> _attrs(String line) {
    final out = <String, String>{};
    final rest = line.substring(line.indexOf(':') + 1);
    for (final m in RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)').allMatches(rest)) {
      var v = m.group(2)!;
      if (v.startsWith('"') && v.endsWith('"')) {
        v = v.substring(1, v.length - 1);
      }
      out[m.group(1)!] = v;
    }
    return out;
  }

  // ── Fetch ────────────────────────────────────────────────────────────────

  static const _watchUserAgent =
      'Mozilla/5.0 (Linux; Android 12; Android TV) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36';

  // The visionOS client is the one YouTube still hands working HLS playlists
  // to. The Android/iOS/TV identities get stream links that answer 403.
  static const _clientUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 '
      '(KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  static const _clientContext = {
    'clientName': 'VISIONOS',
    'clientVersion': '1.02',
    'deviceMake': 'Apple',
    'deviceModel': 'RealityDevice17,1',
    'osName': 'visionOS',
    'osVersion': '26.5.23O471',
    'hl': 'en',
    'gl': 'US',
  };

  /// Resolves [videoId] to its HLS playlist. Throws a readable error on any
  /// failure so the caller can log why. Runs fine inside an isolate.
  static Future<YoutubeHls> fetch(String videoId) async {
    final http = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 5);
    try {
      final watch = await _send(
        http,
        'GET',
        'https://www.youtube.com/watch?v=$videoId&hl=en',
        {'user-agent': _watchUserAgent, 'accept-language': 'en-US,en;q=0.9'},
      );
      final key = RegExp(
        r'"INNERTUBE_API_KEY":"([^"]+)"',
      ).firstMatch(watch)?.group(1);
      if (key == null) throw StateError('no API key on the watch page');
      final visitor = RegExp(
        r'"visitorData":"([^"]+)"',
      ).firstMatch(watch)?.group(1);

      final player = await _send(
        http,
        'POST',
        'https://www.youtube.com/youtubei/v1/player?key=$key',
        {
          'content-type': 'application/json',
          'origin': 'https://www.youtube.com',
          'x-youtube-client-name': '101',
          'x-youtube-client-version': '1.02',
          'user-agent': _clientUserAgent,
          'x-goog-visitor-id': ?visitor,
        },
        body: jsonEncode({
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
          'context': {'client': _clientContext},
          'playbackContext': {
            'contentPlaybackContext': {'html5Preference': 'HTML5_PREF_WANTS'},
          },
        }),
      );
      final json = jsonDecode(player) as Map<String, dynamic>;
      final status = (json['playabilityStatus'] as Map?)?['status'];
      final master =
          (json['streamingData'] as Map?)?['hlsManifestUrl'] as String?;
      if (master == null) {
        throw StateError('no HLS playlist (playability: $status)');
      }

      final body = await _send(http, 'GET', master, {
        'user-agent': _watchUserAgent,
      });
      final hls = parse(body, Uri.parse(master), master: master);
      if (hls == null) throw StateError('HLS playlist had no video renditions');
      return hls;
    } finally {
      http.close(force: true);
    }
  }

  static Future<String> _send(
    HttpClient http,
    String method,
    String url,
    Map<String, String> headers, {
    String? body,
  }) async {
    final req = await http.openUrl(method, Uri.parse(url));
    headers.forEach(req.headers.set);
    if (body != null) req.add(utf8.encode(body));
    final res = await req.close().timeout(const Duration(seconds: 12));
    final text = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw StateError('HTTP ${res.statusCode} from ${Uri.parse(url).host}');
    }
    return text;
  }
}
