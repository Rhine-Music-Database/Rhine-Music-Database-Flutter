/// 竖屏歌词渐进排版：只精排「已折前缀 + 视口」时，可见区必须与整篇精排逐条一致。
///
/// 这条不变量成立，冷启动首帧才能只付视口那几十行的折行成本
/// （本机 400 行整篇约 285 ms，见 test/perf/hud_frame_baseline_test.dart），
/// 剩下的行由预热推进后宿主重绘补上。
///
/// 为什么可见区能一致：`y = top + tops[index] - resolved`，而
/// `resolved = tops[active] + heights[active] / 2 - height / 2`，
/// 于是 `y = top + (tops[index] - tops[active]) - heights[active] / 2 + height / 2`——
/// 前缀累计的估算误差被同一个 `tops[active]` 抵消掉。只要精排窗口连续覆盖视口，
/// 窗口内的相对位置就与整篇精排完全相同。
library;

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/hud/portrait/portrait_canvas.dart';
import 'package:rhine_music_database/hud/portrait/portrait_lyrics_layout.dart';
import 'package:rhine_music_database/hud/portrait/portrait_pages_song.dart';
import 'package:rhine_music_database/hud/protocol/hud_hit.dart';

/// 确定性字形端口：每 12 字符折一行，`wrap` 调用可计数。
class _Glyphs {
  int wrapCalls = 0;

  double width(String value, double size, String weight) =>
      value.length * size * .6;

  List<String> wrap(String value, double limit, double size, String weight) {
    wrapCalls += 1;
    final List<String> rows = <String>[];
    for (int start = 0; start < value.length; start += 12) {
      rows.add(value.substring(start, math.min(value.length, start + 12)));
    }
    return rows.isEmpty ? <String>[value] : rows;
  }
}

PortraitMetrics _metrics(_Glyphs glyphs, Object owner) => PortraitMetrics(
  owner: owner,
  width: glyphs.width,
  wrap: glyphs.wrap,
  bounds: (String value, double size, String weight) =>
      PortraitGlyphBounds(width: glyphs.width(value, size, weight), height: size),
);

/// 每第 3 句写成折成两行的长句、每第 5 句带译文：让「估算前缀」与真值真的不等，
/// 否则测试测不出估算误差有没有被抵消。
List<(int, String, String)> _lines(int count) => <(int, String, String)>[
  for (int index = 0; index < count; index++)
    (
      index * 1000,
      index % 3 == 0 ? '第 $index 句${'很长的歌词' * 8}' : '第 $index 句歌词',
      index % 5 == 0 ? '第 $index 句译文' : '',
    ),
];

PortraitCanvas _canvas(_Glyphs glyphs, Object owner) => PortraitCanvas(
  metrics: _metrics(glyphs, owner),
  unit: 1,
  gridWidth: 393,
  height: 852,
  dark: true,
);

PortraitCanvas _paintLyrics(
  _Glyphs glyphs,
  Object owner, {
  required List<(int, String, String)> lines,
  required int activeLine,
  int prewarmedLines = -1,
}) {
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
    activeLine: activeLine,
    prewarmedLines: prewarmedLines,
  );
  return c;
}

/// 阅读区上下沿（与 `paintPortraitLyricsPage` 同源：viewTop 118、沉浸条占 125）。
const double _viewTop = 118;
double _bandTop(PortraitCanvas c) =>
    math.max(_viewTop + 96, c.height - c.gestureInset - 125);

/// 只取阅读区内的 `text` 命令（命令形状 `['text', value, x, y, ...]`）。
List<List<Object?>> _visibleTexts(PortraitCanvas c) {
  final double bandTop = _bandTop(c);
  return <List<Object?>>[
    for (final List<Object?> command in c.commands)
      if (command.first == 'text' &&
          (command[3] as double) >= _viewTop - 40 &&
          (command[3] as double) <= bandTop + 20)
        command,
  ];
}

/// 命中矩形投影成可比字符串（`HudHit` 没有值相等语义）。
List<String> _hitKeys(PortraitCanvas c) => <String>[
  for (final HudHit hit in c.hits)
    '${hit.action} ${hit.x} ${hit.y} ${hit.width} ${hit.height}',
];

void main() {
  group('整篇精排（exact = null，与拆分前同口径）', () {
    test('行高/顶部/内容总高/上界按 26-30-20 体系累计', () {
      final _Glyphs glyphs = _Glyphs();
      final PortraitCanvas c = _canvas(glyphs, Object());
      final PortraitLyricsLayout layout = buildPortraitLyricsLayout(
        c,
        lines: <(int, String, String)>[
          for (int index = 0; index < 6; index++) (index * 1000, '第 $index 句', ''),
        ],
        activeLine: 2,
        viewportHeight: 100,
      );

      // 普通行 26、当前行 30，行间呼吸 20。
      expect(layout.heights, <double>[26, 26, 30, 26, 26, 26]);
      expect(layout.tops, <double>[0, 46, 92, 142, 188, 234]);
      expect(layout.contentHeight, 260, reason: '内容总高 = 累计 - 行间呼吸');
      expect(layout.maximum, 260 - 100 + 24, reason: '上界 = 总高 - 视口 + 24');
      expect(layout.complete, isTrue);
    });

    test('空正文按三个点占位，空译文不占行', () {
      final _Glyphs glyphs = _Glyphs();
      final PortraitCanvas c = _canvas(glyphs, Object());
      final PortraitLyricsLayout layout = buildPortraitLyricsLayout(
        c,
        lines: <(int, String, String)>[(0, '', '')],
        activeLine: -1,
        viewportHeight: 100,
      );
      expect(layout.bodies.single, <String>['•••']);
      expect(layout.translations.single, isEmpty);
      expect(layout.heights.single, 26);
    });
  });

  group('渐进排版', () {
    test('窗口外的行不折行、不画字，按估算行高占位', () {
      final _Glyphs glyphs = _Glyphs();
      final PortraitCanvas c = _canvas(glyphs, Object());
      final List<(int, String, String)> lines = _lines(40);
      final PortraitLyricsLayout layout = buildPortraitLyricsLayout(
        c,
        lines: lines,
        activeLine: 20,
        viewportHeight: 300,
        exact: const <PortraitLyricsExactRange>[(19, 21)],
      );

      expect(glyphs.wrapCalls, lessThan(10), reason: '只该折窗口内的三行');
      for (int index = 0; index < lines.length; index++) {
        final bool inside = index >= 19 && index <= 21;
        expect(layout.exact[index], inside, reason: '第 $index 行的精排标记不对');
        if (!inside) {
          expect(layout.bodies[index], isEmpty, reason: '未排行不该有折行结果');
          // 估算：正文 1 行 (+ 有译文再加 1 行)。
          final double expected = 26 + (lines[index].$3.isEmpty ? 0 : 17);
          expect(layout.heights[index], expected, reason: '第 $index 行估算行高不对');
        }
      }
      expect(layout.complete, isFalse);
      expect(layout.exactLines, 3);
    });

    test('区间越界/倒序/重叠都能被夹取合并', () {
      expect(
        normalizePortraitLyricsExactRanges(
          const <PortraitLyricsExactRange>[(-5, 3), (2, 6), (20, 40), (9, 9)],
          10,
        ),
        <PortraitLyricsExactRange>[(0, 6), (9, 9)],
      );
      expect(
        normalizePortraitLyricsExactRanges(
          const <PortraitLyricsExactRange>[(5, 2)],
          10,
        ),
        <PortraitLyricsExactRange>[(2, 5)],
        reason: '倒序区间按上下界交换，不是丢弃',
      );
      expect(
        normalizePortraitLyricsExactRanges(
          const <PortraitLyricsExactRange>[(7, 7), (6, 8)],
          10,
        ),
        <PortraitLyricsExactRange>[(6, 8)],
        reason: '相邻/重叠段合成一段',
      );
    });
  });

  group('首帧视觉：渐进与整篇必须一致', () {
    test('可见区文字与命中矩形逐条相同', () {
      final List<(int, String, String)> lines = _lines(40);

      final _Glyphs fullGlyphs = _Glyphs();
      final PortraitCanvas full = _paintLyrics(
        fullGlyphs,
        Object(),
        lines: lines,
        activeLine: 20,
      );

      final _Glyphs windowGlyphs = _Glyphs();
      final PortraitCanvas windowed = _paintLyrics(
        windowGlyphs,
        Object(),
        lines: lines,
        activeLine: 20,
        prewarmedLines: 0,
      );

      expect(
        _visibleTexts(windowed),
        _visibleTexts(full),
        reason: '可见区文字必须与整篇精排完全一致（估算误差应被 tops[active] 抵消）',
      );
      expect(_hitKeys(windowed), _hitKeys(full), reason: '可见区命中矩形也必须一致');
    });

    test('确实少折了行：渐进路径的折行次数远小于整篇', () {
      final List<(int, String, String)> lines = _lines(400);

      final _Glyphs fullGlyphs = _Glyphs();
      _paintLyrics(fullGlyphs, Object(), lines: lines, activeLine: 200);

      final _Glyphs windowGlyphs = _Glyphs();
      _paintLyrics(
        windowGlyphs,
        Object(),
        lines: lines,
        activeLine: 200,
        prewarmedLines: 0,
      );

      expect(
        windowGlyphs.wrapCalls * 4,
        lessThan(fullGlyphs.wrapCalls),
        reason: '渐进路径至少要省掉 3/4 的折行，否则这条优化没有意义',
      );
    });

    test('预热补完后与整篇精排完全收敛（含上界）', () {
      final List<(int, String, String)> lines = _lines(60);

      final _Glyphs fullGlyphs = _Glyphs();
      final PortraitCanvas full = _paintLyrics(
        fullGlyphs,
        Object(),
        lines: lines,
        activeLine: 30,
      );

      final PortraitCanvas completed = _paintLyrics(
        _Glyphs(),
        Object(),
        lines: lines,
        activeLine: 30,
        prewarmedLines: lines.length,
      );

      // 全部 text 命令（不只可见区）都要一致：预热折完后画面不再有占位行。
      expect(
        <List<Object?>>[
          for (final List<Object?> command in completed.commands)
            if (command.first == 'text') command,
        ],
        <List<Object?>>[
          for (final List<Object?> command in full.commands)
            if (command.first == 'text') command,
        ],
      );
      expect(_hitKeys(completed), _hitKeys(full), reason: '上界收敛后命中/滚动口径一致');
    });
  });
}
