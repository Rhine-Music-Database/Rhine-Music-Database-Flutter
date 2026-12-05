// 竖屏歌词折行预热：把「进歌词页首帧整篇折行」挪到歌词到达时，且分片执行。
//
// 判定口径：
//   * 预热只填 PortraitCanvas 的折行缓存，命中与否不改变任何可见输出；
//   * 分片未完成时绘制照旧走完整路径（预热不是前置依赖）；
//   * 同一文档只预排一次；换文档取消旧任务；取消后不再继续。
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_hud.dart';
import 'package:rhine_music_database/basic/basic_hud_resources.dart';
import 'package:rhine_music_database/basic/basic_models.dart';
import 'package:rhine_music_database/hud/portrait/portrait_layout.dart';
import 'package:rhine_music_database/hud/portrait/portrait_lyrics_prewarm.dart';
import 'package:rhine_music_database/hud/text/glyph_font.dart';
import 'package:rhine_music_database/hud/text/glyph_run.dart';

/// 记录每次折行的输入，用来区分「歌词折行」与页面里其它折行（如页头标题）。
class _CountingPorts extends BasicGlyphPorts {
  _CountingPorts({required super.glyphs, required super.text});

  final List<String> wrappedValues = <String>[];

  @override
  List<String> wrap(String value, double limit, double size, String weight) {
    wrappedValues.add(value);
    return super.wrap(value, limit, size, weight);
  }
}

_CountingPorts _ports() {
  final GlyphFontSet fonts = GlyphFontSet.empty;
  return _CountingPorts(glyphs: fonts, text: GlyphText.resourceOnly(fonts));
}

const double _stageWidth = 1080;
final double _gridWidth = portraitGridWidth(_stageWidth, stageScale: 0);

String _lyricText(int i, {String tag = ''}) => '$tag第 $i 句歌词，用来测量换行与字形绘制的成本';

BasicViewState _state({int lines = 60, String tag = ''}) => BasicViewState(
  phase: BasicPhase.lyrics,
  songs: const <SirenSong>[],
  albums: const <SirenAlbum>[],
  catalogLoaded: true,
  dark: true,
  song: const SirenSong(
    id: 's0',
    title: '曲目标题 0',
    artist: '塞壬唱片',
    album: '专辑 0',
    albumId: 'album-0',
    cover: '',
    sourceUrl: 'https://example.invalid/s0.mp3',
    lyricUrl: '',
    durationMs: 180000,
  ),
  playingTrack: const SirenSong(
    id: 's0',
    title: '曲目标题 0',
    artist: '塞壬唱片',
    album: '专辑 0',
    albumId: 'album-0',
    cover: '',
    sourceUrl: 'https://example.invalid/s0.mp3',
    lyricUrl: '',
    durationMs: 180000,
  ),
  lyrics: <BasicLyricLine>[
    for (int i = 0; i < lines; i += 1)
      BasicLyricLine(startMs: i * 3200.0, text: _lyricText(i, tag: tag), translation: ''),
  ],
  lyricIndex: 1,
  positionMs: 40000,
  durationMs: 180000,
);

List<PortraitPrewarmLine> _asks(BasicViewState state) => <PortraitPrewarmLine>[
  for (final BasicLyricLine line in state.lyrics) (line.text, line.translation),
];

Set<String> _lyricTexts(BasicViewState state) =>
    <String>{for (final BasicLyricLine line in state.lyrics) line.text};

void _pumpToEnd(PortraitLyricsPrewarm job) {
  var guard = 0;
  while (!job.done && guard < 10000) {
    job.pumpChunk();
    guard += 1;
  }
}

void main() {
  test('预排完成后第一次 build 不再折歌词', () {
    final _CountingPorts ports = _ports();
    final BasicViewState state = _state();
    final PortraitLyricsPrewarm job = PortraitLyricsPrewarm(
      metrics: basicPortraitMetrics(ports),
      gridWidth: _gridWidth,
      lines: _asks(state),
    );
    _pumpToEnd(job);
    expect(ports.wrappedValues, isNotEmpty, reason: '预热本身必须真的折过行');

    ports.wrappedValues.clear();
    BasicHudFrame.build(
      state: state,
      ports: ports,
      width: _stageWidth,
      height: 1920,
      portrait: true,
    );

    final Set<String> lyricTexts = _lyricTexts(state);
    expect(
      ports.wrappedValues.where(lyricTexts.contains).toList(),
      isEmpty,
      reason: '预热填的键与绘制用的键不一致（宽度/字号/字重/端口身份），首帧仍在折歌词',
    );
  });

  test('同一文档重复触发只预排一次', () {
    final _CountingPorts ports = _ports();
    final BasicViewState state = _state();
    final PortraitLyricsPrewarmDriver driver = PortraitLyricsPrewarmDriver(
      metrics: () => basicPortraitMetrics(ports),
    );

    driver.sync(source: state.lyrics, gridWidth: _gridWidth, lines: () => _asks(state));
    final PortraitLyricsPrewarm? first = driver.job;
    expect(first, isNotNull);
    _pumpToEnd(first!);
    final int afterFirst = ports.wrappedValues.length;
    expect(afterFirst, greaterThan(0));

    driver.sync(source: state.lyrics, gridWidth: _gridWidth, lines: () => _asks(state));
    expect(identical(driver.job, first), isTrue, reason: '同一文档又建了一个新任务');
    expect(
      ports.wrappedValues.length,
      afterFirst,
      reason: '重复触发又折了一遍：幂等性没守住',
    );
  });

  test('换文档会取消旧任务并重新预排', () {
    final _CountingPorts ports = _ports();
    final BasicViewState firstState = _state(tag: '甲');
    final BasicViewState secondState = _state(tag: '乙');
    final PortraitLyricsPrewarmDriver driver = PortraitLyricsPrewarmDriver(
      metrics: () => basicPortraitMetrics(ports),
    );

    driver.sync(source: firstState.lyrics, gridWidth: _gridWidth, lines: () => _asks(firstState));
    final PortraitLyricsPrewarm first = driver.job!;
    _pumpToEnd(first);

    driver.sync(source: secondState.lyrics, gridWidth: _gridWidth, lines: () => _asks(secondState));
    expect(identical(driver.job, first), isFalse, reason: '换文档没换任务');
    expect(first.done, isTrue);

    final int beforeSecond = ports.wrappedValues.length;
    _pumpToEnd(driver.job!);
    expect(
      ports.wrappedValues.length,
      greaterThan(beforeSecond),
      reason: '新文档没有被预排',
    );
    expect(
      ports.wrappedValues.where(_lyricTexts(secondState).contains).toList(),
      isNotEmpty,
    );
  });

  test('分片：单次回调只处理有限行，不会一次吃完', () {
    final _CountingPorts ports = _ports();
    final BasicViewState state = _state(lines: 60);
    final PortraitLyricsPrewarm job = PortraitLyricsPrewarm(
      metrics: basicPortraitMetrics(ports),
      gridWidth: _gridWidth,
      lines: _asks(state),
    );

    final int handled = job.pumpChunk();
    expect(handled, greaterThan(0), reason: '一片都不处理等于没预热');
    expect(
      handled,
      lessThan(60),
      reason: '一次吃完整篇 = 42 ms 尖峰还在，分片没生效',
    );
    expect(job.pendingLines, 60 - handled);
    expect(job.done, isFalse);
  });

  test('取消后未完成的分片不再继续', () async {
    final _CountingPorts ports = _ports();
    final BasicViewState state = _state(lines: 400);
    final PortraitLyricsPrewarm job = PortraitLyricsPrewarm(
      metrics: basicPortraitMetrics(ports),
      gridWidth: _gridWidth,
      lines: _asks(state),
    );
    job.start();
    job.cancel();

    final int afterCancel = ports.wrappedValues.length;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(
      ports.wrappedValues.length,
      afterCancel,
      reason: '取消后定时器仍在跑：dispose/切歌会继续折过期歌词',
    );
    expect(job.pumpChunk(), 0);
    expect(job.done, isTrue);
  });
}
