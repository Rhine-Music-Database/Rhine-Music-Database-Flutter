// 竖屏歌词页折行缓存：同一套字形端口 + 同一份歌词，第二帧不应再逐行折一遍。
//
// 生产路径每帧都 `basicPortraitMetrics(ports)` 现造一份闭包，而 `_lyricsRows`
// 对每一行都调 `c.wrap(...)` 算行高（lib/hud/portrait/portrait_pages_song.dart:741），
// 所以折行缓存的身份必须落在长期持有的字形端口上（`PortraitMetrics.owner`），
// 否则 60 行歌词每帧都是 60 次真实折行（基线 39.8 ms，见
// test/perf/hud_frame_baseline_test.dart）。
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_hud_resources.dart';
import 'package:rhine_music_database/hud/portrait/portrait_canvas.dart';
import 'package:rhine_music_database/hud/portrait/portrait_pages_song.dart';
import 'package:rhine_music_database/hud/text/glyph_font.dart';
import 'package:rhine_music_database/hud/text/glyph_run.dart';

class _CountingGlyphs {
  int wrapCalls = 0;

  double width(String value, double size, String weight) => value.length * size * .6;

  List<String> wrap(String value, double limit, double size, String weight) {
    wrapCalls += 1;
    return <String>[value];
  }
}

PortraitMetrics _metrics(_CountingGlyphs glyphs, Object owner) => PortraitMetrics(
  owner: owner,
  width: glyphs.width,
  wrap: glyphs.wrap,
  bounds: (String value, double size, String weight) =>
      PortraitGlyphBounds(width: glyphs.width(value, size, weight), height: size),
);

PortraitCanvas _canvas(_CountingGlyphs glyphs, Object owner) => PortraitCanvas(
  metrics: _metrics(glyphs, owner),
  unit: 1,
  gridWidth: 393,
  height: 852,
  dark: true,
);

List<(int, String, String)> _lines(int count) => <(int, String, String)>[
  for (int i = 0; i < count; i += 1) (i * 3200, '第 $i 句歌词', ''),
];

/// 每帧新建画布与 metrics，只保留 owner——与生产路径（BasicHud 每帧重建）同形。
void _paintLyrics(
  _CountingGlyphs glyphs,
  Object owner,
  List<(int, String, String)> lines,
) {
  final PortraitCanvas c = _canvas(glyphs, owner);
  paintPortraitLyricsPage(
    c,
    title: '标题',
    artist: '艺人',
    cover: '',
    playing: true,
    positionMs: 0,
    durationMs: 180000,
    lines: lines,
    activeLine: 3,
  );
}

void main() {
  test('生产路径把字形端口身份传进缓存键', () {
    final GlyphFontSet glyphs = GlyphFontSet.empty;
    final BasicGlyphPorts ports = BasicGlyphPorts(
      glyphs: glyphs,
      text: GlyphText.resourceOnly(glyphs),
    );
    expect(
      identical(basicPortraitMetrics(ports).owner, ports),
      isTrue,
      reason: 'owner 没接上：键退化成每次新建的闭包，生产路径缓存永远不命中',
    );
  });

  test('同一份歌词第二次绘制不再重新折行', () {
    final _CountingGlyphs glyphs = _CountingGlyphs();
    final Object ports = Object();
    final List<(int, String, String)> lines = _lines(60);

    _paintLyrics(glyphs, ports, lines);
    final int firstPass = glyphs.wrapCalls;
    expect(firstPass, 60, reason: '60 行歌词每行折一次；多出来说明有别处重复折行');

    _paintLyrics(glyphs, ports, lines);
    expect(
      glyphs.wrapCalls,
      firstPass,
      reason: '第二帧又逐行折了一遍：折行缓存的身份没落在长期持有的字形端口上',
    );
  });

  test('歌词文本变了必须重排', () {
    final _CountingGlyphs glyphs = _CountingGlyphs();
    final Object ports = Object();

    _paintLyrics(glyphs, ports, _lines(60));
    final int firstPass = glyphs.wrapCalls;

    _paintLyrics(glyphs, ports, _lines(61));
    expect(
      glyphs.wrapCalls,
      firstPass + 1,
      reason: '只应补折新增那一行，旧行仍命中；全部重折说明缓存键含了不该含的东西',
    );
  });

  test('wrappedLines 与 wrap 共用同一份记忆', () {
    final _CountingGlyphs glyphs = _CountingGlyphs();
    final PortraitCanvas c = _canvas(glyphs, Object());

    final int first = c.wrappedLines('一段比较长的歌词文本', 353, 18);
    final int calls = glyphs.wrapCalls;
    final int second = c.wrappedLines('一段比较长的歌词文本', 353, 18);

    expect(glyphs.wrapCalls, calls, reason: 'wrappedLines 没走记忆化：每次重建都重新折行');
    expect(second, first);
  });

  test('缓存返回值不可写，调用方改不动全局缓存', () {
    final _CountingGlyphs glyphs = _CountingGlyphs();
    final PortraitCanvas c = _canvas(glyphs, Object());

    final List<String> lines = c.wrap('一段比较长的歌词文本', 353, 18);
    expect(
      () => lines[0] = '被改写了',
      throwsUnsupportedError,
      reason: '返回的是缓存内同一实例：写入会污染所有后续帧',
    );
    expect(c.wrap('一段比较长的歌词文本', 353, 18).first, isNot('被改写了'));
  });
}
