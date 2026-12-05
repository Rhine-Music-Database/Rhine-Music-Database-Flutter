// 歌词面板布局缓存：同一份文档 + 同一宽度，第二次绘制不应重新换行。
//
// 生产路径 `BasicHud._lyricsModel` 构造 `LyricsPanelModel` 时从不传 `layout`，
// 所以 `paintLyricsPanel` 每次都会走 `cached == null` 分支重排整首歌词。基线实测
// 60 行歌词一次重建 39.8 ms、400 行 261 ms（test/perf/hud_frame_baseline_test.dart），
// 而命令数只有 90 条——成本全在换行上。这条测试把它钉住。
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/hud/modals/lyrics_panel.dart';

class _CountingGlyphs implements GlyphsPort {
  int wrapCalls = 0;

  @override
  double width(String value, double size, String weight) => value.length * size * 0.6;

  @override
  List<String> wrap(String value, double limit, double size, String weight) {
    wrapCalls += 1;
    return <String>[value];
  }
}

Map<String, Object?> _document(int lines) => <String, Object?>{
  'lines': <Object?>[
    for (int i = 0; i < lines; i += 1)
      <String, Object?>{'startMs': i * 3200, 'text': '第 $i 句歌词', 'translation': ''},
  ],
  'offsetMs': 0,
};

LyricsPanelModel _model(Map<String, Object?> document, {String coordinateSpace = 'panel'}) =>
    LyricsPanelModel(
      width: 600,
      index: 3,
      document: document,
      coordinateSpace: coordinateSpace,
    );

void main() {
  test('同宽不同 coordinateSpace 不共用同一份排版', () {
    final _CountingGlyphs glyphs = _CountingGlyphs();
    final Map<String, Object?> document = _document(60);

    paintLyricsPanel(_model(document), glyphs);
    final int panelPass = glyphs.wrapCalls;
    expect(panelPass, greaterThan(0));

    paintLyricsPanel(_model(document, coordinateSpace: 'grid'), glyphs);
    expect(
      glyphs.wrapCalls,
      greaterThan(panelPass),
      reason: '换了坐标空间却命中对方缓存：排版缓存键缺版式维度',
    );

    final int gridPass = glyphs.wrapCalls;
    paintLyricsPanel(_model(document, coordinateSpace: 'grid'), glyphs);
    expect(glyphs.wrapCalls, gridPass, reason: '同一坐标空间内仍应命中缓存');
  });

  test('同一文档第二次绘制不再重新换行', () {
    final _CountingGlyphs glyphs = _CountingGlyphs();
    final Map<String, Object?> document = _document(60);

    paintLyricsPanel(_model(document), glyphs);
    final int firstPass = glyphs.wrapCalls;
    expect(firstPass, greaterThan(0), reason: '第一次必须真的排版过，否则测试没有意义');

    paintLyricsPanel(_model(document), glyphs);
    expect(
      glyphs.wrapCalls,
      firstPass,
      reason: '第二次绘制又重排了整首歌词：布局缓存没有生效',
    );
  });

  test('文档变化时仍然重排', () {
    final _CountingGlyphs glyphs = _CountingGlyphs();

    paintLyricsPanel(_model(_document(60)), glyphs);
    final int firstPass = glyphs.wrapCalls;

    paintLyricsPanel(_model(_document(61)), glyphs);
    expect(
      glyphs.wrapCalls,
      greaterThan(firstPass),
      reason: '文档变了必须重排，否则歌词会停在旧内容',
    );
  });
}
