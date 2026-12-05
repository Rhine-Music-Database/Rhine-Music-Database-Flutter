/// 竖屏歌词页的排版：把「逐行折行 + 行高累计」从 `_lyricsRows` 的绘制循环里
/// 拆成独立一步，让调用方能只精排一部分行、其余行按估算高度占位。
///
/// 为什么要拆：整篇精排的成本几乎全在折行上（本机实测 60 行约 40 ms、400 行约
/// 285 ms，见 test/perf/hud_frame_baseline_test.dart）。冷启动时预热往往还没把
/// 整首折完用户就进了歌词页，这份成本会原样压在首帧上。
///
/// 渐进模式（[PortraitLyricsLayout] 的 `exact` 只给部分区间）下，未排行按
/// 「正文 1 行 + 译文 1 行」估算高度参与累计。估算只影响两件事：
///
///   1. 未排行**不画字**（拖到那里时才会被那一帧就地排上）；
///   2. 内容总高偏小 → 可拖范围偏小，预热补完即收敛。
///
/// **当前行居中不受影响**：`resolved` 由同一份 tops 推出，
/// `y = top + tops[index] - resolved` 里 `tops[active]` 的误差自动抵消。
library;

import 'dart:math' as math;

import 'portrait_canvas.dart';

/// 正文左内缩：正文宽度一律 `gridWidth - 40`（与 `_lyricsRows` 同口径）。
const double portraitLyricsGutter = 40;

/// 三档字号：普通行 18 / 当前行 22 / 译文 11（Qt compact 歌词页口径）。
const double portraitLyricsBodySize = 18;
const double portraitLyricsActiveBodySize = 22;
const double portraitLyricsTranslationSize = 11;

/// 三档行高：普通 26 / 当前 30 / 译文 17；行间呼吸 20（`cursor += rowHeight + 20`）。
const double portraitLyricsLineHeight = 26;
const double portraitLyricsActiveLineHeight = 30;
const double portraitLyricsTranslationLineHeight = 17;
const double portraitLyricsRowGap = 20;

/// 滚动上界的呼吸余量（Qt 的 `maximum = max(0, contentHeight - height + 24)`）。
const double portraitLyricsScrollBreathing = 24;

/// 未精排行的一行估算高（正文 1 行 + 无译文）。
///
/// 中文歌词一句一行，折行只发生在长句上，所以它是**下界**：估算出的总高偏小，
/// 可拖范围在预热补完前会略短，补完即回到真值。
const double portraitLyricsEstimatedRowHeight =
    portraitLyricsLineHeight + portraitLyricsRowGap;

/// 一段需要精排的行区间（含两端）。
typedef PortraitLyricsExactRange = (int from, int to);

/// 一次排版的结果：逐行 top / 行高 / 折好的正文与译文，外加滚动上界。
///
/// `tops`/`heights` 对**全部**行都有值（未排行是估算），`bodies`/`translations`
/// 只有精排行有内容（未排行为空表，绘制必须跳过它们）。
class PortraitLyricsLayout {
  PortraitLyricsLayout({
    required this.tops,
    required this.heights,
    required this.bodies,
    required this.translations,
    required this.exact,
    required this.contentHeight,
    required this.maximum,
  });

  /// 每行在内容坐标系里的顶部（累计行高，不含自身）。
  final List<double> tops;

  /// 每行行高（正文折行数 × 行高 + 译文行数 × 17）。
  final List<double> heights;

  /// 每行折好的正文；未排行为空表。
  final List<List<String>> bodies;

  /// 每行折好的译文；无译文或未排行为空表。
  final List<List<String>> translations;

  /// 每行是否已精排。
  final List<bool> exact;

  /// 内容总高（`cursor - 行间呼吸`）。
  final double contentHeight;

  /// 滚动上界（`max(0, contentHeight - 视口高 + 24)`）。
  final double maximum;

  /// 行数。
  int get length => tops.length;

  /// 已精排的行数（测试与宿主据此判断还要不要继续补）。
  int get exactLines {
    int count = 0;
    for (final bool row in exact) {
      if (row) {
        count += 1;
      }
    }
    return count;
  }

  /// 整篇都精排了吗（= 预热已完成或调用方没走渐进模式）。
  bool get complete => exactLines == exact.length;
}

/// 排一次歌词：精排 [exact] 覆盖的行，其余行按估算高度占位。
///
/// [exact] 为 null 表示**整篇精排**（与拆分前的行为逐字节相同）；给了区间但
/// 区间互相重叠、越界都会被夹到 `[0, count)`，不需要调用方自己整理。
///
/// [activeLine] 允许是 -1（没有当前行），也允许越界：越界按 -1 处理。
PortraitLyricsLayout buildPortraitLyricsLayout(
  PortraitCanvas c, {
  required List<(int startMs, String text, String translation)> lines,
  required int activeLine,
  required double viewportHeight,
  List<PortraitLyricsExactRange>? exact,
}) {
  final int count = lines.length;
  final List<double> tops = List<double>.filled(count, 0);
  final List<double> heights = List<double>.filled(count, 0);
  final List<List<String>> bodies = List<List<String>>.filled(
    count,
    const <String>[],
  );
  final List<List<String>> translations = List<List<String>>.filled(
    count,
    const <String>[],
  );
  final List<bool> exactRow = List<bool>.filled(count, false);
  final int active = activeLine >= 0 && activeLine < count ? activeLine : -1;
  final double width = c.gridWidth - portraitLyricsGutter;
  // 先夹再合并：调用方给的区间可能越界、倒序或大面积重叠（预热前缀 + 视口），
  // 合并后 `_covered` 的扫描段数保持最少。
  final List<PortraitLyricsExactRange>? ranges = exact == null
      ? null
      : normalizePortraitLyricsExactRanges(exact, count);

  double cursor = 0;
  for (int index = 0; index < count; index++) {
    final bool isActive = index == active;
    final double size = isActive
        ? portraitLyricsActiveBodySize
        : portraitLyricsBodySize;
    final double lineHeight = isActive
        ? portraitLyricsActiveLineHeight
        : portraitLyricsLineHeight;
    final String source = lines[index].$3;
    final bool precise = ranges == null || _covered(ranges, index);
    double rowHeight;
    if (precise) {
      // 空正文用三个点占位（Qt 对纯音乐段的画法），保持可点可读。
      final String body = lines[index].$2.isEmpty ? '•••' : lines[index].$2;
      bodies[index] = c.wrap(
        body,
        width,
        size,
        isActive ? 'demibold' : 'regular',
      );
      translations[index] = source.isEmpty
          ? const <String>[]
          : c.wrap(source, width, portraitLyricsTranslationSize);
      rowHeight =
          bodies[index].length * lineHeight +
          translations[index].length * portraitLyricsTranslationLineHeight;
    } else {
      // 未精排：不折行，按「正文 1 行 + 有译文再加 1 行」占位。
      // 折行只取决于这套字形，这里省掉的正是量字成本。
      rowHeight =
          lineHeight +
          (source.isEmpty ? 0 : portraitLyricsTranslationLineHeight);
    }
    tops[index] = cursor;
    heights[index] = rowHeight;
    exactRow[index] = precise;
    cursor += rowHeight + portraitLyricsRowGap;
  }

  final double contentHeight = math.max(0, cursor - portraitLyricsRowGap);
  return PortraitLyricsLayout(
    tops: tops,
    heights: heights,
    bodies: bodies,
    translations: translations,
    exact: exactRow,
    contentHeight: contentHeight,
    maximum: math.max(
      0.0,
      contentHeight - viewportHeight + portraitLyricsScrollBreathing,
    ),
  );
}

/// [index] 是否落在任一精排区间内。
///
/// 区间段数极少（预热前缀 + 当前视口，最多两段），线性扫描比排序二分更划算。
bool _covered(List<PortraitLyricsExactRange> ranges, int index) {
  for (final (int from, int to) in ranges) {
    if (index >= from && index <= to) {
      return true;
    }
  }
  return false;
}

/// 把 [requested] 区间夹进 `[0, count)`，丢掉空区间并按起点排序合并重叠段。
///
/// 合并是为了让 [_covered] 的扫描段数保持最少：预热前缀与视口窗口大面积重叠时
/// 不合并会退化成两段重复判断。
List<PortraitLyricsExactRange> normalizePortraitLyricsExactRanges(
  List<PortraitLyricsExactRange> requested,
  int count,
) {
  final List<PortraitLyricsExactRange> clamped = <PortraitLyricsExactRange>[];
  for (final (int rawFrom, int rawTo) in requested) {
    final int from = math.max(0, math.min(rawFrom, rawTo));
    final int to = math.min(count - 1, math.max(rawFrom, rawTo));
    if (from <= to) {
      clamped.add((from, to));
    }
  }
  if (clamped.length <= 1) {
    return clamped;
  }
  clamped.sort(((int, int) a, (int, int) b) => a.$1.compareTo(b.$1));
  final List<PortraitLyricsExactRange> merged = <PortraitLyricsExactRange>[];
  int from = clamped.first.$1;
  int to = clamped.first.$2;
  for (int index = 1; index < clamped.length; index++) {
    final (int nextFrom, int nextTo) = clamped[index];
    if (nextFrom <= to + 1) {
      to = math.max(to, nextTo);
      continue;
    }
    merged.add((from, to));
    from = nextFrom;
    to = nextTo;
  }
  merged.add((from, to));
  return merged;
}

/// 估算某一行的顶部偏移（不折行），供宿主挑选「视口窗口」时反查行号。
///
/// 只用于决定窗口落在哪几行，多估几行只是多排几行，不影响正确性。
double portraitLyricsEstimatedOffset(int index) =>
    index * portraitLyricsEstimatedRowHeight;
