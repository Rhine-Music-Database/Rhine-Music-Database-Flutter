// 页面切换基线：资料库 → 详情 → 歌词 → 回资料库，逐段计时。
//
// 现有基线量的是「同一页的稳态帧」；切换慢通常落在换页首帧——缓存键一换，
// 整篇排版要重做（歌词 400 行冷首帧是 281 ms 量级）。
//
//   flutter test test/perf/page_switch_test.dart -r expanded
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_hud.dart';
import 'package:rhine_music_database/basic/basic_hud_resources.dart';
import 'package:rhine_music_database/basic/basic_models.dart';
import 'package:rhine_music_database/hud/modals/lyrics_panel.dart';
import 'package:rhine_music_database/hud/portrait/portrait_layout.dart';
import 'package:rhine_music_database/hud/portrait/portrait_lyrics_prewarm.dart';

const int _warmup = 3;
const int _runs = 20;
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

List<BasicLyricLine> _lyrics(int count) => <BasicLyricLine>[
      for (int i = 0; i < count; i += 1)
        BasicLyricLine(
          startMs: i * 3200.0,
          text: '第 $i 句歌词，用来测量换行与字形绘制的成本',
          translation: '',
        ),
    ];

BasicViewState _state(BasicPhase phase, {int lines = 60, int positionMs = 0}) => BasicViewState(
      phase: phase,
      songs: <SirenSong>[for (int i = 0; i < 20; i += 1) _song(i)],
      albums: _albums(),
      catalogLoaded: true,
      dark: true,
      song: phase == BasicPhase.library ? null : _song(0),
      playingTrack: phase == BasicPhase.lyrics ? _song(0) : null,
      lyrics: phase == BasicPhase.lyrics ? _lyrics(lines) : const <BasicLyricLine>[],
      lyricIndex: phase == BasicPhase.lyrics ? 4 : -1,
      positionMs: positionMs.toDouble(),
      durationMs: phase == BasicPhase.lyrics ? 180000 : 0,
    );

int _pct(List<int> values, double p) {
  final List<int> sorted = List<int>.of(values)..sort();
  return sorted[((sorted.length - 1) * p).round()];
}

String _row(String label, List<int> micros) =>
    '${label.padRight(40)} min ${micros.reduce(math.min).toString().padLeft(7)}  '
    'p50 ${_pct(micros, 0.5).toString().padLeft(7)}  '
    'p95 ${_pct(micros, 0.95).toString().padLeft(7)}';

List<int> _measure(void Function() body) {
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
  return samples;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('page switch baseline', () async {
    final BasicHudResources resources = await BasicHudResources.load();
    expect(resources.glyphs.hasOutline('曲'), isTrue, reason: '真实字形表未加载');
    final BasicGlyphPorts ports = resources.ports;

    // 顺序有意义：每轮都会往歌词折行/排版缓存里写东西，后跑的那一轮是在更重的堆上测的。
    // 实测把两轮对调，横屏从 3.8 ms 掉到 0.6 ms、竖屏反过来升到 2.8 ms —— 两组数字**不能横比**，
    // 只能拿同一取向跨提交纵向比。要横向比必须让两轮在同样干净的堆上各跑一次。
    for (final bool portrait in <bool>[true, false]) {
      final ui.Size size = portrait ? _portraitSize : _landscapeSize;
      BasicHudFrame buildFrame(BasicViewState state) => BasicHudFrame.build(
            state: state,
            ports: ports,
            width: size.width,
            height: size.height,
            portrait: portrait,
          );

      // ignore: avoid_print
      print('\n=== page switch (${portrait ? 'portrait' : 'landscape'}) µs ===');

      // 换页首帧：每次换到该页之前先跑另一页，保证这次 build 是「本页冷」。
      for (final (String label, BasicPhase from, BasicPhase to) in <(String, BasicPhase, BasicPhase)>[
        ('library -> detail', BasicPhase.library, BasicPhase.detail),
        ('detail -> lyrics', BasicPhase.detail, BasicPhase.lyrics),
        ('lyrics -> library', BasicPhase.lyrics, BasicPhase.library),
      ]) {
        final BasicViewState source = _state(from);
        final BasicViewState target = _state(to);
        // ignore: avoid_print
        print(_row(label, _measure(() {
          buildFrame(source);
          buildFrame(target);
        })));
      }

      BasicHudFrame buildFrameModal(BasicViewState state, String modal) => BasicHudFrame.build(
            state: state,
            ports: ports,
            width: size.width,
            height: size.height,
            portrait: portrait,
            modal: modal,
          );

      // 底栏选项卡：横屏的「我的音乐 / 发现」走 portraitOverlay 重采样，这才是切 tab 的主路径。
      for (final (String label, String from, String to) in <(String, String, String)>[
        ('tab: library -> saved', '', 'saved'),
        ('tab: saved -> library', 'saved', ''),
        ('tab: saved -> saved (steady)', 'saved', 'saved'),
      ]) {
        final BasicViewState core = _state(BasicPhase.library);
        // ignore: avoid_print
        print(_row(label, _measure(() {
          buildFrameModal(core, from);
          buildFrameModal(core, to);
        })));
      }

      // 单页构建：切换那一行是「源页 + 目标页」两次 build 的和，这里拆开各自付的钱。
      for (final (String label, BasicPhase phase) in <(String, BasicPhase)>[
        ('single build: library', BasicPhase.library),
        ('single build: detail', BasicPhase.detail),
        ('single build: lyrics', BasicPhase.lyrics),
      ]) {
        final BasicViewState single = _state(phase);
        buildFrame(single);
        // ignore: avoid_print
        print(_row(label, _measure(() => buildFrame(single))));
      }

      // 同页稳态：切换后再连画同一页。
      final BasicViewState lyrics = _state(BasicPhase.lyrics);
      buildFrame(lyrics);
      // ignore: avoid_print
      print(_row('lyrics steady frame (cached)', _measure(() => buildFrame(lyrics))));

      // 400 行歌词：换页首帧的最坏情况，以及预热之后同一帧。
      final BasicViewState longLyrics = _state(BasicPhase.lyrics, lines: 400);
      // ignore: avoid_print
      print(_row('lyrics 400 lines, first frame', _measure(() {
        buildFrame(_state(BasicPhase.library));
        buildFrame(longLyrics);
      })));

      // 冷文档：每轮换一份没见过的歌词（文本不同 = 缓存键全变），这才是「第一次
      // 进这首歌的歌词页」要付的钱。
      int round = 0;
      List<int> coldDocument(int lines) => _measure(() {
            round += 1;
            buildFrame(BasicViewState(
              phase: BasicPhase.library,
              songs: <SirenSong>[for (int i = 0; i < 20; i += 1) _song(i)],
              albums: _albums(),
              catalogLoaded: true,
              dark: true,
            ));
            buildFrame(BasicViewState(
              phase: BasicPhase.lyrics,
              songs: <SirenSong>[for (int i = 0; i < 20; i += 1) _song(i)],
              albums: _albums(),
              catalogLoaded: true,
              dark: true,
              song: _song(0),
              playingTrack: _song(0),
              lyrics: <BasicLyricLine>[
                for (int i = 0; i < lines; i += 1)
                  BasicLyricLine(startMs: i * 3200.0, text: '第 $round 轮 · 第 $i 句歌词文本', translation: ''),
              ],
              lyricIndex: 4,
              positionMs: 15000,
              durationMs: 180000,
            ));
          });
      // ignore: avoid_print
      print(_row('lyrics 60 lines, unseen document', coldDocument(60)));
      // ignore: avoid_print
      print(_row('lyrics 400 lines, unseen document', coldDocument(400)));

      // 竖屏预热：先按 1 ms 预算分片折完，再画同一帧。
      if (portrait) {
        int warmRound = 0;
        List<int> prewarmedColdDocument(int lines) => _measure(() {
              warmRound += 1;
              final BasicViewState target = BasicViewState(
                phase: BasicPhase.lyrics,
                songs: <SirenSong>[for (int i = 0; i < 20; i += 1) _song(i)],
                albums: _albums(),
                catalogLoaded: true,
                dark: true,
                song: _song(0),
                playingTrack: _song(0),
                lyrics: <BasicLyricLine>[
                  for (int i = 0; i < lines; i += 1)
                    BasicLyricLine(
                      startMs: i * 3200.0,
                      text: '预热 $warmRound 轮 · 第 $i 句歌词文本',
                      translation: '',
                    ),
                ],
                lyricIndex: 4,
                positionMs: 15000,
                durationMs: 180000,
              );
              final BasicViewState source = _state(BasicPhase.library);
              final PortraitLyricsPrewarm job = PortraitLyricsPrewarm(
                metrics: basicPortraitMetrics(ports),
                gridWidth: portraitGridWidth(size.width, stageScale: 0),
                lines: <PortraitPrewarmLine>[
                  for (final BasicLyricLine line in target.lyrics) (line.text, line.translation),
                ],
              );
              while (!job.done) {
                job.pumpChunk();
              }
              buildFrame(source);
              buildFrame(target);
            });
        // ignore: avoid_print
        print(_row('lyrics 60 lines, unseen + portrait prewarm', prewarmedColdDocument(60)));
        // ignore: avoid_print
        print(_row('lyrics 400 lines, unseen + portrait prewarm', prewarmedColdDocument(400)));
      }

      if (!portrait) {
        final double usable = size.width * 0.44 - 59;
        final LyricsPanelPrewarm job = LyricsPanelPrewarm(
          document: BasicLyricsDocument(
            lines: longLyrics.lyrics,
            offsetMs: longLyrics.lyricsOffsetMs,
            plainText: '',
            timed: true,
          ).toLyricsDocument(),
          glyphs: ports,
          width: usable,
          lines: <LyricsPanelPrewarmLine>[
            for (final BasicLyricLine line in longLyrics.lyrics) (line.text, line.translation),
          ],
        );
        while (!job.done) {
          job.pumpChunk();
        }
        // ignore: avoid_print
        print(_row('lyrics 400 lines, first frame after prewarm', _measure(() {
          buildFrame(_state(BasicPhase.library));
          buildFrame(longLyrics);
        })));
      }

      // 本轮跑完把歌词缓存清干净：下一轮就站在同样的起点上，否则后跑的那一轮测的是
      // 「上一轮留下的堆」，两组数字没有可比性（见循环上方注释）。
      clearLyricsPanelCaches();
    }
  });
}
