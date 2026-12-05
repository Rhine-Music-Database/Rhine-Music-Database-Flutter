/// 竖屏歌词冷启动首帧：渐进排版（只精排「已折前缀 + 视口」）对比整篇精排。
///
///   flutter test test/perf/lyrics_cold_first_frame_test.dart -r expanded
///
/// 口径与限制（读数字前必看）：
///   * 跑在 Dart VM 上（flutter test），不是 Android AOT；只用于同机前后对比。
///   * 每轮换歌词前缀 + 新建 `BasicGlyphPorts`，强制冷折行缓存；字形表
///     （`GlyphFontSet`）共用，与生产一致（一次加载、长期持有）。
///   * `prewarm 0` 是**最常见的竞态**：歌词刚到就点进歌词页，预热还一行没折。
library;

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_hud.dart';
import 'package:rhine_music_database/basic/basic_hud_resources.dart';
import 'package:rhine_music_database/basic/basic_models.dart';
import 'package:rhine_music_database/hud/portrait/portrait_layout.dart';
import 'package:rhine_music_database/hud/portrait/portrait_lyrics_prewarm.dart';

SirenSong _song(int i) => SirenSong(
  id: 's$i',
  title: '曲目标题 $i',
  artist: '塞壬唱片',
  album: '专辑 0',
  albumId: 'album-0',
  cover: '',
  sourceUrl: 'https://example.invalid/s$i.mp3',
  lyricUrl: '',
  durationMs: 180000,
);

BasicViewState _lyricsState({required int lines, required String prefix}) =>
    BasicViewState(
      phase: BasicPhase.lyrics,
      songs: <SirenSong>[for (int i = 0; i < 20; i += 1) _song(i)],
      albums: const <SirenAlbum>[],
      catalogLoaded: true,
      dark: true,
      song: _song(0),
      playingTrack: _song(0),
      lyrics: <BasicLyricLine>[
        for (int i = 0; i < lines; i += 1)
          BasicLyricLine(
            startMs: i * 3200.0,
            text: '$prefix第 $i 句歌词，用来测量换行与字形绘制的成本',
            translation: '',
          ),
      ],
      lyricIndex: 12,
      positionMs: 40000,
      durationMs: 180000,
    );

/// 一次冷启动首帧的耗时（µs）。
///
/// [prewarmLines] > 0 时先用**同一个 ports** 跑预热门折这么多行——预热门与绘制必须
/// 共用字形端口身份，折行缓存才会命中（`_wrapMemo` 以 `metrics.owner` 为键）。
/// 换一份 ports 预热再接绘制，等于把预热成果扔掉，测出来的数字是失真的。
int _firstFrameMicros({
  required BasicHudResources resources,
  required int lines,
  required int prewarmedLines,
  required String prefix,
}) {
  final BasicGlyphPorts ports = BasicGlyphPorts(
    glyphs: resources.glyphs,
    text: resources.text,
  );
  final BasicViewState state = _lyricsState(lines: lines, prefix: prefix);
  if (prewarmedLines > 0) {
    final PortraitLyricsPrewarm job = PortraitLyricsPrewarm(
      metrics: basicPortraitMetrics(ports),
      // 页宽必须与 `BasicHudFrame.build` 同口径：它默认 `stageScale: 0`，
      // 退回设计稿宽度 393。宽度差一点，折行缓存的 key 就整片不命中
      // （key 里含 width），预热等于白跑。
      gridWidth: portraitGridWidth(1080),
      lines: <PortraitPrewarmLine>[
        for (final BasicLyricLine line in state.lyrics)
          (line.text, line.translation),
      ],
    );
    while (!job.done && job.foldedLines < prewarmedLines) {
      job.pumpChunk();
    }
  }
  final Stopwatch watch = Stopwatch()..start();
  BasicHudFrame.build(
    state: state,
    ports: ports,
    width: 1080,
    height: 1920,
    portrait: true,
    lyricsPrewarmedLines: prewarmedLines,
  );
  watch.stop();
  return watch.elapsedMicroseconds;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('竖屏歌词冷启动首帧：渐进排版对比整篇精排', () async {
    final BasicHudResources resources = await BasicHudResources.load();
    expect(
      resources.glyphs.hasOutline('曲'),
      isTrue,
      reason: '真实字形表未加载，数字不成立',
    );

    const int rounds = 3;
    final Map<int, List<int>> samples = <int, List<int>>{
      for (final int lines in <int>[60, 400]) lines: <int>[-1, 0, lines ~/ 2],
    };

    final Map<int, Map<int, int>> best = <int, Map<int, int>>{};
    for (final int lines in samples.keys) {
      final Map<int, int> perMode = <int, int>{};
      for (final int mode in samples[lines]!) {
        int fastest = 1 << 62;
        for (int round = 0; round < rounds; round += 1) {
          fastest = math.min(
            fastest,
            _firstFrameMicros(
              resources: resources,
              lines: lines,
              prewarmedLines: mode,
              // 每轮换前缀：折行缓存不命中，测的才是真冷启动。
              prefix: '线路$lines-预热$mode-$round · ',
            ),
          );
        }
        perMode[mode] = fastest;
      }
      best[lines] = perMode;
      // ignore: avoid_print
      print(
        'lyrics portrait ${lines.toString().padLeft(3)} lines  '
        'first frame min µs  '
        'full ${perMode[-1].toString().padLeft(7)}  '
        'prewarm 0 ${perMode[0].toString().padLeft(7)}  '
        'prewarm ${(lines ~/ 2).toString().padLeft(3)} '
        '${perMode[lines ~/ 2].toString().padLeft(7)}',
      );
    }

    final int longFull = best[400]![-1]!;
    final int longCold = best[400]![0]!;
    expect(
      longCold * 5,
      lessThan(longFull * 3),
      reason: '400 行渐进首帧应显著快于整篇精排（实测应在 1/10 量级）',
    );

    final int shortFull = best[60]![-1]!;
    final int shortCold = best[60]![0]!;
    expect(
      shortCold,
      lessThan(shortFull + shortFull ~/ 5),
      reason: '60 行的窗口覆盖了大半篇，渐进不该比整篇更慢',
    );
  });
}
