// 性能基线：HUD 帧构建 / 解码 / 绘制三段计时，覆盖各页面类型。只打印，不做阈值
// 断言——它是一把尺子，不是门禁。重写前后各跑一次，比较同一台机器上的数字。
//
//   flutter test test/perf/hud_frame_baseline_test.dart -r expanded
//
// 口径与限制（读数字前必看）：
//   * 跑在 Dart VM 上（flutter test），不是 Android AOT，绝对值与真机不同；
//     只能用于同一台机器、同一测试环境下的前后对比。
//   * 绘制段只到 `Picture` 录制为止，不含栅格化与合成——GPU 成本测不到。
//   * 字形用真实的 misans-glyphs.json（BasicHudResources.load），与生产一致。
//
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_hud.dart';
import 'package:rhine_music_database/basic/basic_hud_resources.dart';
import 'package:rhine_music_database/basic/basic_models.dart';
import 'package:rhine_music_database/hud/protocol/hud_frame.dart';
import 'package:rhine_music_database/hud/modals/lyrics_panel.dart';
import 'package:rhine_music_database/hud/portrait/portrait_layout.dart';
import 'package:rhine_music_database/hud/portrait/portrait_lyrics_prewarm.dart';
import 'package:rhine_music_database/hud/render/hud_painter.dart';
import 'package:rhine_music_database/hud/text/glyph_font.dart';
import 'package:rhine_music_database/hud/text/glyph_run.dart';

const int _warmup = 5;
const int _runs = 40;
const ui.Size _portraitSize = ui.Size(1080, 1920);
const ui.Size _landscapeSize = ui.Size(1920, 1080);

SirenSong _song(int i) => SirenSong(
  id: 's$i',
  title: '曲目标题 $i',
  artist: '塞壬唱片',
  album: '专辑 ${i % 6}',
  albumId: 'album-${i % 6}',
  cover: '',
  sourceUrl: 'https://example.invalid/s$i.mp3',
  lyricUrl: '',
  durationMs: 180000 + i * 137,
);

List<SirenAlbum> _albums() => <SirenAlbum>[
  for (int i = 0; i < 6; i += 1)
    SirenAlbum(
      id: 'album-$i',
      name: '专辑 $i',
      artist: '塞壬唱片',
      cover: '',
      songCount: 4,
      songs: <SirenSong>[for (int j = 0; j < 4; j += 1) _song(i * 4 + j)],
    ),
];

List<BasicLyricLine> _lyricLines(int count, {String lyricPrefix = ''}) => <BasicLyricLine>[
  for (int i = 0; i < count; i += 1)
    BasicLyricLine(
      startMs: i * 3200.0,
      text: '$lyricPrefix第 $i 句歌词，用来测量换行与字形绘制的成本',
      translation: '',
    ),
];

BasicViewState _libraryState({int songs = 20, int positionMs = 0}) => BasicViewState(
  phase: BasicPhase.library,
  songs: <SirenSong>[for (int i = 0; i < songs; i += 1) _song(i)],
  albums: _albums(),
  catalogLoaded: true,
  dark: true,
  positionMs: positionMs.toDouble(),
);

BasicViewState _lyricsState({int lines = 60, String lyricPrefix = ''}) => BasicViewState(
  phase: BasicPhase.lyrics,
  songs: <SirenSong>[for (int i = 0; i < 20; i += 1) _song(i)],
  albums: _albums(),
  catalogLoaded: true,
  dark: true,
  song: _song(0),
  playingTrack: _song(0),
  lyrics: _lyricLines(lines, lyricPrefix: lyricPrefix),
  lyricIndex: 12,
  positionMs: 40000,
  durationMs: 180000,
);

BasicViewState _queueState() => BasicViewState(
  phase: BasicPhase.library,
  songs: <SirenSong>[for (int i = 0; i < 20; i += 1) _song(i)],
  albums: _albums(),
  catalogLoaded: true,
  dark: true,
  queue: <SirenSong>[for (int i = 0; i < 14; i += 1) _song(i)],
  queueIndex: 3,
  playingTrack: _song(3),
  playing: true,
  positionMs: 30000,
  durationMs: 180000,
);

BasicHudFrame _build(
  BasicGlyphPorts ports,
  BasicViewState state, {
  bool portrait = true,
  String modal = '',
  int listPosition = 0,
  double? queueScroll,
}) => BasicHudFrame.build(
  state: state,
  ports: ports,
  width: portrait ? _portraitSize.width : _landscapeSize.width,
  height: portrait ? _portraitSize.height : _landscapeSize.height,
  portrait: portrait,
  listPosition: listPosition == 0 ? null : listPosition.toDouble(),
  modal: modal,
  queueScroll: queueScroll,
);

Map<String, Object?> _payloadOf(BasicHudFrame frame) => <String, Object?>{
  'generation': frame.generation,
  'frame': <String, Object?>{},
  'commands': frame.commands,
  'hits': <Object?>[for (final hit in frame.hits) hit.toJson()],
  'state': <String, Object?>{},
};

class _Stats {
  _Stats(this.label, List<int> micros)
    : min = micros.reduce(math.min),
      median = _pct(micros, 0.5),
      p95 = _pct(micros, 0.95),
      max = micros.reduce(math.max);

  final String label;
  final int min;
  final int median;
  final int p95;
  final int max;

  static int _pct(List<int> values, double p) {
    final List<int> sorted = List<int>.of(values)..sort();
    return sorted[((sorted.length - 1) * p).round()];
  }

  @override
  String toString() =>
      '${label.padRight(40)} min ${min.toString().padLeft(6)}  '
      'p50 ${median.toString().padLeft(6)}  '
      'p95 ${p95.toString().padLeft(6)}  '
      'max ${max.toString().padLeft(6)}';
}

_Stats _measure(String label, void Function() body) {
  for (int i = 0; i < _warmup; i += 1) {
    body();
  }
  final List<int> samples = <int>[];
  for (int i = 0; i < _runs; i += 1) {
    final Stopwatch watch = Stopwatch()..start();
    body();
    watch.stop();
    samples.add(watch.elapsedMicroseconds);
  }
  return _Stats(label, samples);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('HUD frame baseline with real glyph table', () async {
    final BasicHudResources resources = await BasicHudResources.load();
    // 字形表是可证伪的前提：空表下文字走回退路径，数字会显著偏大。
    expect(
      resources.glyphs.hasOutline('曲'),
      isTrue,
      reason: '真实字形表未加载，基线不成立',
    );

    final BasicGlyphPorts ports = resources.ports;
    final BasicViewState library = _libraryState();
    final BasicViewState lyrics = _lyricsState();
    final BasicViewState queue = _queueState();

    late BasicHudFrame portraitLibrary;
    late BasicHudFrame portraitLyrics;
    late BasicHudFrame portraitQueue;

    final List<_Stats> rows = <_Stats>[
      _measure('library portrait (20 songs)', () {
        portraitLibrary = _build(ports, library);
      }),
      _measure('library portrait, scrolled', () {
        portraitLibrary = _build(ports, library, listPosition: 7);
      }),
      _measure('library portrait (400 songs)', () {
        _build(ports, _libraryState(songs: 400));
      }),
      _measure('library landscape', () {
        _build(ports, library, portrait: false);
      }),
      _measure('lyrics portrait (60 lines)', () {
        portraitLyrics = _build(ports, lyrics);
      }),
      _measure('lyrics portrait (400 lines)', () {
        _build(ports, _lyricsState(lines: 400));
      }),
      _measure('lyrics landscape (60 lines)', () {
        _build(ports, lyrics, portrait: false);
      }),
      _measure('queue portrait (14 items)', () {
        portraitQueue = _build(ports, queue, modal: 'queue');
      }),
      _measure('queue portrait, scrolled', () {
        _build(ports, queue, modal: 'queue', queueScroll: 400);
      }),
      _measure('queue landscape', () {
        _build(ports, queue, portrait: false, modal: 'queue');
      }),
      _measure('library portrait, search modal', () {
        _build(ports, library, modal: 'search');
      }),
      _measure('library portrait, settings modal', () {
        _build(ports, library, modal: 'settings');
      }),
      _measure('library portrait (empty glyph set)', () {
        final GlyphFontSet fonts = GlyphFontSet.empty;
        _build(
          BasicGlyphPorts(glyphs: fonts, text: GlyphText.resourceOnly(fonts)),
          library,
        );
      }),
    ];

    final Map<String, Object?> payload = _payloadOf(portraitLibrary);
    final HudFrameEnvelope libraryEnvelope = HudFrameEnvelope.decode(payload);
    final HudPainterPorts painterPorts = HudPainterPorts(
      text: ports.draw,
      path: ports.pathFor,
      image: ports.imageFor,
    );
    rows.add(
      _measure('decode envelope (library)', () {
        HudFrameEnvelope.decode(payload);
      }),
    );

    // 三段分离：build 出数组 / decode 成信封 / paint 录 Picture。
    // 只有 paint 会被 RepaintBoundary 分层省掉，所以它单独占一行。
    final Map<String, Object?> lyricsPayload = _payloadOf(
      _build(ports, lyrics),
    );
    final HudFrameEnvelope lyricsEnvelope = HudFrameEnvelope.decode(lyricsPayload);
    rows.add(
      _measure('paint only (library portrait)', () {
        final ui.PictureRecorder recorder = ui.PictureRecorder();
        HudStagePainter(envelope: libraryEnvelope, ports: painterPorts)
            .paint(ui.Canvas(recorder), _portraitSize);
        recorder.endRecording().dispose();
      }),
    );
    rows.add(
      _measure('paint only (lyrics portrait, 60 lines)', () {
        final ui.PictureRecorder recorder = ui.PictureRecorder();
        HudStagePainter(envelope: lyricsEnvelope, ports: painterPorts)
            .paint(ui.Canvas(recorder), _portraitSize);
        recorder.endRecording().dispose();
      }),
    );
    // 同样的命令流，但 text 端口是一个空转函数：差值就是「逐字取轮廓 + 排版」的份额。
    final HudPainterPorts noTextPorts = HudPainterPorts(
      text: (ui.Canvas canvas, String value, double x, double y, double size,
          String weight, double tracking, ui.Color color) {},
      path: ports.pathFor,
      image: ports.imageFor,
    );
    rows.add(
      _measure('paint only (library, text port no-op)', () {
        final ui.PictureRecorder recorder = ui.PictureRecorder();
        HudStagePainter(envelope: libraryEnvelope, ports: noTextPorts)
            .paint(ui.Canvas(recorder), _portraitSize);
        recorder.endRecording().dispose();
      }),
    );
    // 只做字形查表 + 笔画推进，不 drawPath：差值就是「真正把轮廓画到画布上」的份额。
    final HudPainterPorts lookupOnlyPorts = HudPainterPorts(
      text: (ui.Canvas canvas, String value, double x, double y, double size,
          String weight, double tracking, ui.Color color) {
        for (final int unit in value.codeUnits) {
          resources.glyphs.lookup(String.fromCharCode(unit), weight);
        }
      },
      path: ports.pathFor,
      image: ports.imageFor,
    );
    rows.add(
      _measure('paint only (library, text lookup only)', () {
        final ui.PictureRecorder recorder = ui.PictureRecorder();
        HudStagePainter(envelope: libraryEnvelope, ports: lookupOnlyPorts)
            .paint(ui.Canvas(recorder), _portraitSize);
        recorder.endRecording().dispose();
      }),
    );

    // 块缓存：同一帧连画两次，第二次应命中每个纯绘制块。
    final BasicHudFrame layeredFrame = _build(ports, library);
    final List<HudLayerSlot> layerSlots = <HudLayerSlot>[];
    final HudStagePainter layeredPainter = HudStagePainter(
      envelope: HudFrameEnvelope.decode(_payloadOf(layeredFrame)),
      ports: painterPorts,
      layerSlots: layerSlots,
      rawCommands: layeredFrame.commands,
    );
    rows.add(
      _measure('paint chunked (first frame, cold)', () {
        layerSlots.clear();
        final ui.PictureRecorder recorder = ui.PictureRecorder();
        layeredPainter.paint(ui.Canvas(recorder), _portraitSize);
        recorder.endRecording().dispose();
      }),
    );
    rows.add(
      _measure('paint chunked (same frame again, cached)', () {
        final ui.PictureRecorder recorder = ui.PictureRecorder();
        layeredPainter.paint(ui.Canvas(recorder), _portraitSize);
        recorder.endRecording().dispose();
      }),
    );

    // 播放推进一帧：同一批槽位、内容变了一点。这是播放时每帧真正要付的钱。
    final BasicHudFrame advancedFrame =
        _build(ports, _libraryState(positionMs: 2000));
    final HudStagePainter advancedPainter = HudStagePainter(
      envelope: HudFrameEnvelope.decode(_payloadOf(advancedFrame)),
      ports: painterPorts,
      layerSlots: layerSlots,
      rawCommands: advancedFrame.commands,
    );
    // 先用上一帧填满槽位，再量「推进后的这一帧」。
    for (int i = 0; i < _warmup; i += 1) {
      layeredPainter.paint(
        ui.Canvas(ui.PictureRecorder()),
        _portraitSize,
      );
    }
    rows.add(
      _measure('paint chunked (next frame, position advanced)', () {
        final ui.PictureRecorder recorder = ui.PictureRecorder();
        advancedPainter.paint(ui.Canvas(recorder), _portraitSize);
        recorder.endRecording().dispose();
      }),
    );

    rows.add(
      _measure('full rebuild (build+decode+paint)', () {
        final BasicHudFrame frame = _build(ports, library);
        final HudFrameEnvelope envelope = HudFrameEnvelope.decode(
          _payloadOf(frame),
        );
        final ui.PictureRecorder recorder = ui.PictureRecorder();
        HudStagePainter(envelope: envelope, ports: painterPorts)
            .paint(ui.Canvas(recorder), _portraitSize);
        recorder.endRecording().dispose();
      }),
    );

    // ── 冷缓存首帧 vs 同文档第二帧 ─────────────────────────────────────────
    // 折行/布局缓存键里带字形端口身份，所以「新建一个端口实例 + 新文档」等于冷启动；
    // 放在既有 rows 之后跑，代码已 JIT 预热，测到的是「缓存冷」而不是「代码冷」。
    // 字形表（GlyphFontSet）本身仍共用，与生产一致：它是一次加载、长期持有。
    const int coldRounds = 3;
    void coldWarm(int lineCount) {
      final List<int> coldSamples = <int>[];
      final List<int> warmSamples = <int>[];
      for (int round = 0; round < coldRounds; round += 1) {
        final BasicGlyphPorts coldPorts = BasicGlyphPorts(
          glyphs: resources.glyphs,
          text: resources.text,
        );
        final BasicViewState coldState = _lyricsState(
          lines: lineCount,
          lyricPrefix: '冷启动 $round · ',
        );
        final Stopwatch cold = Stopwatch()..start();
        _build(coldPorts, coldState);
        cold.stop();
        coldSamples.add(cold.elapsedMicroseconds);
        final Stopwatch warm = Stopwatch()..start();
        _build(coldPorts, coldState);
        warm.stop();
        warmSamples.add(warm.elapsedMicroseconds);
      }
      final _Stats coldStats =
          _Stats('lyrics portrait ($lineCount lines) COLD first build', coldSamples);
      final _Stats warmStats =
          _Stats('lyrics portrait ($lineCount lines) warm 2nd build', warmSamples);
      // ignore: avoid_print
      print(coldStats);
      // ignore: avoid_print
      print(warmStats);
      // ignore: avoid_print
      print(
        'cold/warm: ${(coldStats.median / math.max(1, warmStats.median)).toStringAsFixed(1)}x '
        '(new ports instance + new document vs same pair rebuilt)',
      );
    }

    // ignore: avoid_print
    print('\n=== cold cache first frame vs second frame (µs, rounds=$coldRounds) ===');
    coldWarm(60);
    coldWarm(400);

    // ── 横屏歌词：冷首帧 vs 预热后首帧 ────────────────────────────────────
    // 横屏走 paintLyricsPanel 那条布局记忆，预热由 BasicHudSurface 在歌词到达时
    // 按行分片喂进去；这里直接调同一套预热门，量的是「进页首帧」拿到的收益。
    for (final int lineCount in <int>[60, 400]) {
      final List<int> coldSamples = <int>[];
      final List<int> prewarmedSamples = <int>[];
      for (int round = 0; round < coldRounds; round += 1) {
        final BasicGlyphPorts coldPorts = BasicGlyphPorts(
          glyphs: resources.glyphs,
          text: resources.text,
        );
        final BasicViewState coldState = _lyricsState(
          lines: lineCount,
          lyricPrefix: '横屏冷 $round · ',
        );
        final Stopwatch cold = Stopwatch()..start();
        _build(coldPorts, coldState, portrait: false);
        cold.stop();
        coldSamples.add(cold.elapsedMicroseconds);

        final BasicGlyphPorts warmPorts = BasicGlyphPorts(
          glyphs: resources.glyphs,
          text: resources.text,
        );
        final BasicViewState warmState = _lyricsState(
          lines: lineCount,
          lyricPrefix: '横屏预热 $round · ',
        );
        // 与 BasicHudSurface._syncLyricsPrewarm 同源：宽度口径 = width*0.44 - 59。
        final double usable = _landscapeSize.width * 0.44 - 59;
        final BasicLyricsDocument document = BasicLyricsDocument(
          lines: warmState.lyrics,
          offsetMs: warmState.lyricsOffsetMs,
          plainText: '',
          timed: warmState.lyrics.isNotEmpty,
        );
        final LyricsPanelPrewarm job = LyricsPanelPrewarm(
          document: document.toLyricsDocument(),
          glyphs: warmPorts,
          width: usable,
          lines: <LyricsPanelPrewarmLine>[
            for (final BasicLyricLine line in warmState.lyrics) (line.text, line.translation),
          ],
        );
        while (!job.done) {
          job.pumpChunk();
        }
        final Stopwatch warm = Stopwatch()..start();
        _build(warmPorts, warmState, portrait: false);
        warm.stop();
        prewarmedSamples.add(warm.elapsedMicroseconds);
      }
      // ignore: avoid_print
      print(
        '${'lyrics landscape ($lineCount lines) COLD first build'.padRight(40)} '
        'min ${coldSamples.reduce(math.min).toString().padLeft(6)}  '
        'p50 ${_Stats._pct(coldSamples, 0.5).toString().padLeft(6)}  '
        'p95 ${_Stats._pct(coldSamples, 0.95).toString().padLeft(6)}',
      );
      // ignore: avoid_print
      print(
        '${'lyrics landscape ($lineCount lines) after prewarm'.padRight(40)} '
        'min ${prewarmedSamples.reduce(math.min).toString().padLeft(6)}  '
        'p50 ${_Stats._pct(prewarmedSamples, 0.5).toString().padLeft(6)}  '
        'p95 ${_Stats._pct(prewarmedSamples, 0.95).toString().padLeft(6)}',
      );
    }

    // ── 分片预热：单次分片耗时 = 消费者实际感知的「最长一帧额外开销」 ────────
    // ignore: avoid_print
    print('\n=== chunked prewarm (400 lines, budget $portraitLyricsPrewarmBudgetMicros us, runs=3) ===');
    for (int run = 0; run < 3; run += 1) {
      final BasicGlyphPorts warmPorts = BasicGlyphPorts(
        glyphs: resources.glyphs,
        text: resources.text,
      );
      final BasicViewState warmState = _lyricsState(lines: 400, lyricPrefix: '预热 $run · ');
      final PortraitLyricsPrewarm job = PortraitLyricsPrewarm(
        metrics: basicPortraitMetrics(warmPorts),
        gridWidth: portraitGridWidth(_portraitSize.width, stageScale: 0),
        lines: <PortraitPrewarmLine>[
          for (final BasicLyricLine line in warmState.lyrics) (line.text, line.translation),
        ],
      );
      final List<int> chunks = <int>[];
      final Stopwatch total = Stopwatch()..start();
      while (!job.done) {
        final Stopwatch chunk = Stopwatch()..start();
        job.pumpChunk();
        chunk.stop();
        chunks.add(chunk.elapsedMicroseconds);
      }
      total.stop();
      final Stopwatch firstBuild = Stopwatch()..start();
      _build(warmPorts, warmState);
      firstBuild.stop();
      final List<int> rest = chunks.skip(1).toList();
      // ignore: avoid_print
      print(
        'run $run: chunks ${chunks.length}  first ${chunks.first}µs  '
        'max ${chunks.reduce(math.max)}µs  '
        'maxRest ${rest.isEmpty ? 0 : rest.reduce(math.max)}µs  '
        'p50 ${_Stats._pct(chunks, 0.5)}µs  '
        'p95 ${_Stats._pct(chunks, 0.95)}µs  '
        'over16ms ${chunks.where((int value) => value > 16000).length}  '
        'total ${total.elapsedMicroseconds}µs  '
        '| first build after prewarm ${firstBuild.elapsedMicroseconds}µs',
      );
    }

    // ignore: avoid_print
    print('\n=== HUD frame baseline (µs, samples=$_runs warmup=$_warmup) ===');
    for (final _Stats row in rows) {
      // ignore: avoid_print
      print(row);
    }
    // ignore: avoid_print
    print(
      'shape: library ${portraitLibrary.commands.length}c/'
      '${portraitLibrary.hits.length}h | '
      'lyrics ${portraitLyrics.commands.length}c/'
      '${portraitLyrics.hits.length}h | '
      'queue ${portraitQueue.commands.length}c/'
      '${portraitQueue.hits.length}h',
    );

    expect(portraitLibrary.commands, isNotEmpty);
    expect(portraitLyrics.commands, isNotEmpty);
    expect(portraitQueue.commands, isNotEmpty);
  });
}
