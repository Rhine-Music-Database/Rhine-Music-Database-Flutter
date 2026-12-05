// 布局记忆的容量：连着切换多首歌再切回来时，能不能直接命中。
//
// `_lyricsLayoutMemo` 是进程级缓存，原容量 4：连切 5 首以上再回到第一首，
// 整篇排版要重做（60 行约 20 ms、400 行约 1.2 s）。这条测试把它变成可观测数字。
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/hud/modals/lyrics_panel.dart';

class _CountingGlyphs implements GlyphsPort {
  int wraps = 0;

  @override
  double width(String value, double size, String weight) => value.length.toDouble();

  @override
  List<String> wrap(String value, double limit, double size, String weight) {
    wraps += 1;
    return <String>[value];
  }
}

Map<String, Object?> _document(int seed, {int lines = 60}) => <String, Object?>{
      'version': 1,
      'timing': 'line',
      'lines': <Map<String, Object?>>[
        for (int i = 0; i < lines; i += 1)
          <String, Object?>{
            'startMs': i * 1000,
            'text': '第 $seed 首 · 第 $i 句歌词',
            'translation': '',
          },
      ],
      'plainText': '',
      'offsetMs': 0.0,
    };

LyricsPanelView _resolve(Map<String, Object?> document, GlyphsPort glyphs) =>
    resolveLyricsView(
      LyricsPanelModel(width: 400, document: document, index: 0),
      glyphs,
      motion: const _NullMotion(),
    );

class _NullMotion implements LyricsMotionPort {
  const _NullMotion();

  @override
  ReelCurve curve({
    required double from,
    required double target,
    required double velocity,
    required double start,
    required double duration,
  }) =>
      ReelCurve(from: from, target: target, velocity: velocity, start: start, duration: duration);

  @override
  List<double> sample(ReelCurve curve, double time) => <double>[curve.from, 0.0];
}

void main() {
  test('连切 6 首之后切回第一首仍应命中布局记忆', () {
    final _CountingGlyphs glyphs = _CountingGlyphs();
    final List<Map<String, Object?>> documents = <Map<String, Object?>>[
      for (int i = 0; i < 6; i += 1) _document(i),
    ];

    for (final Map<String, Object?> document in documents) {
      _resolve(document, glyphs);
    }
    expect(glyphs.wraps, greaterThan(0), reason: '第一次必然要排');

    // 切回第一首：容量足够时应完全命中，不再折行。
    glyphs.wraps = 0;
    _resolve(documents.first, glyphs);
    expect(
      glyphs.wraps,
      0,
      reason: '切回第一首又重排了 ${glyphs.wraps} 次折行——布局记忆容量不够（连切 6 首）',
    );
  });
}
