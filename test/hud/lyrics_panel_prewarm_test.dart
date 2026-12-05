// 横屏歌词预热的验收：预热必须真的喂到 paintLyricsPanel 走的同一条缓存，
// 且换文档后不能误命中。
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/hud/modals/lyrics_panel.dart';

/// 逐 code unit 计宽、记录 wrap 调用次数的度量替身。
class CountingGlyphs implements GlyphsPort {
  CountingGlyphs({this.unit = 1.0});

  final double unit;
  int wraps = 0;

  @override
  double width(String value, double size, String weight) => value.length * unit;

  @override
  List<String> wrap(String value, double limit, double size, String weight) {
    wraps += 1;
    final List<String> rows = <String>[];
    String line = '';
    for (final String cluster in value.split('')) {
      if (line.isNotEmpty && width(line + cluster, size, weight) > limit) {
        rows.add(line);
        line = cluster;
      } else {
        line += cluster;
      }
    }
    rows.add(line);
    return rows;
  }
}

class _FrozenMotion implements LyricsMotionPort {
  const _FrozenMotion();

  @override
  ReelCurve curve({
    required double from,
    required double target,
    required double velocity,
    required double start,
    required double duration,
  }) =>
      ReelCurve(
        from: from,
        target: target,
        velocity: velocity,
        start: start,
        duration: duration,
      );

  @override
  List<double> sample(ReelCurve curve, double time) => <double>[curve.from, 0.0];
}

Map<String, Object?> document(int lineCounts, {String prefix = ''}) =>
    <String, Object?>{
      'version': 1,
      'timing': 'line',
      'lines': <Map<String, Object?>>[
        for (int i = 0; i < lineCounts; i += 1)
          <String, Object?>{
            'startMs': i * 1000,
            'text': '$prefix第 $i 句歌词用来测量换行成本',
            'translation': i.isEven ? '$prefix译文 $i' : '',
          },
      ],
      'plainText': '',
      'offsetMs': 0.0,
    };

List<LyricsPanelPrewarmLine> prewarmLines(Map<String, Object?> doc) =>
    <LyricsPanelPrewarmLine>[
      for (final Map<String, Object?> line in (doc['lines']! as List<Object?>).cast<Map<String, Object?>>())
        (line['text']! as String, line['translation']! as String),
    ];

LyricsPanelView resolve(
  Map<String, Object?> doc,
  GlyphsPort glyphs,
  double width,
) =>
    resolveLyricsView(
      LyricsPanelModel(width: width, document: doc, index: 0),
      glyphs,
      motion: const _FrozenMotion(),
    );

void main() {
  test('预热折好的行会被绘制路径直接命中：首帧不重建、不再调 wrap', () {
    final CountingGlyphs glyphs = CountingGlyphs();
    final Map<String, Object?> doc = document(120, prefix: '预热·');
    final LyricsPanelPrewarm job = LyricsPanelPrewarm(
      document: doc,
      glyphs: glyphs,
      width: 400,
      lines: prewarmLines(doc),
    );
    while (!job.done) {
      job.pumpChunk();
    }
    expect(glyphs.wraps, greaterThan(0), reason: '预热本身必须折过行');

    glyphs.wraps = 0;
    final LyricsPanelView view = resolve(doc, glyphs, 400);
    expect(glyphs.wraps, 0, reason: '预热已把每行折好，绘制不该再调 wrap');
    expect(view.layout!.rows.length, 120);
    // 布局整份已在记忆里：再次解析拿到的是同一个实例，而不是重新拼一遍。
    expect(identical(resolve(doc, glyphs, 400).layout, view.layout), isTrue);
  });

  test('没有预热时首帧仍然自己折完（预热不是绘制前置条件）', () {
    final CountingGlyphs glyphs = CountingGlyphs();
    final Map<String, Object?> doc = document(40, prefix: '冷·');
    final LyricsPanelView view = resolve(doc, glyphs, 401);
    expect(view.layoutRebuilt, isTrue);
    expect(glyphs.wraps, greaterThanOrEqualTo(40));
    expect(view.layout!.rows.length, 40);
  });

  test('换文档后不命中预热结果', () {
    final CountingGlyphs glyphs = CountingGlyphs();
    final Map<String, Object?> first = document(30, prefix: '甲·');
    final LyricsPanelPrewarm job = LyricsPanelPrewarm(
      document: first,
      glyphs: glyphs,
      width: 400,
      lines: prewarmLines(first),
    );
    while (!job.done) {
      job.pumpChunk();
    }
    glyphs.wraps = 0;
    final LyricsPanelView warm = resolve(first, glyphs, 400);
    expect(glyphs.wraps, 0, reason: '预热过的文档首帧不该再折行');
    expect(warm.layout!.rows.length, 30);

    glyphs.wraps = 0;
    final Map<String, Object?> second = document(30, prefix: '乙·');
    final LyricsPanelView other = resolve(second, glyphs, 400);
    expect(other.layoutRebuilt, isTrue, reason: '换了文档就必须重排');
    expect(glyphs.wraps, greaterThan(0), reason: '换文档后必须自己折');
    expect(other.layout!.signature, isNot(equals(warm.layout!.signature)));
  });

  test('换字形端口不命中预热结果（键带端口身份）', () {
    final CountingGlyphs a = CountingGlyphs();
    final Map<String, Object?> doc = document(20, prefix: '端口·');
    final LyricsPanelPrewarm job = LyricsPanelPrewarm(
      document: doc,
      glyphs: a,
      width: 400,
      lines: prewarmLines(doc),
    );
    while (!job.done) {
      job.pumpChunk();
    }
    final CountingGlyphs b = CountingGlyphs();
    expect(resolve(doc, b, 400).layoutRebuilt, isTrue);
  });

  test('驱动：同一份歌词重复 sync 不换任务，换页宽才换', () {
    final CountingGlyphs glyphs = CountingGlyphs();
    final Map<String, Object?> doc = document(10, prefix: '驱动·');
    final List<LyricsPanelPrewarmLine> lines = prewarmLines(doc);
    final LyricsPanelPrewarmDriver driver = LyricsPanelPrewarmDriver();
    driver.sync(
      source: lines,
      document: () => doc,
      glyphs: glyphs,
      width: 400,
      lines: () => lines,
    );
    final LyricsPanelPrewarm? first = driver.job;
    expect(first, isNotNull);

    driver.sync(
      source: lines,
      document: () => doc,
      glyphs: glyphs,
      width: 400,
      lines: () => lines,
    );
    expect(identical(driver.job, first), isTrue);

    driver.sync(
      source: lines,
      document: () => doc,
      glyphs: glyphs,
      width: 500,
      lines: () => lines,
    );
    expect(identical(driver.job, first), isFalse);

    driver.cancel();
    expect(driver.job, isNull);
    expect(first!.done, isTrue, reason: '取消后旧任务应停止');
  });
}
