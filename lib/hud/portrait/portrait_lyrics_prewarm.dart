/// 竖屏歌词折行预热：在歌词数据到达时把整首歌词按当前页宽分片折好，
/// 提前填进 `PortraitCanvas` 的折行缓存，避免用户进歌词页时首帧一次性付掉
/// 整篇折行的成本（60 行约 42 ms，见 test/perf/hud_frame_baseline_test.dart）。
///
/// 它只是**提前填缓存**，不是绘制的前置条件：分片没跑完用户就进了歌词页，
/// 绘制照旧走自己那条完整计算（宁可慢一次，也不能画错半篇）。
library;

import 'dart:async';

import 'portrait_canvas.dart';
import 'portrait_lyrics_layout.dart';

/// 单个分片的时间预算（µs）。超过就交还事件循环，下一轮再继续。
///
/// 一片最多超出一行的成本（预算在行首检查），所以单帧额外开销 ≈ 本预算 + 一行
/// 折行（0.7–1.5 ms）。4000 µs 实测稳态 4.7–5.5 ms（60 Hz 帧预算的 30%+），
/// 2000 µs 实测 p50 2.4 ms 但仍有 10 ms 级离群片，故收到 1000 µs：稳态约
/// 1.7–2.5 ms，代价是分片数翻倍、总时长不变。
const int portraitLyricsPrewarmBudgetMicros = 1000;

/// 预热推进多少行才值得让宿主重绘一次歌词页（宿主侧节流粒度）。
///
/// 每片都重绘会让 400 行歌词首屏付 400 次占位布局（每次约 0.4 ms），按 24 行
/// 一档只剩十几次，肉眼看不出差别。
const int portraitLyricsRepaintStep = 24;

/// 一段待预排的歌词：正文 + 译文。
typedef PortraitPrewarmLine = (String text, String translation);

/// 一首歌的预热任务：分片折行，可取消，重复 start 不重复计算。
class PortraitLyricsPrewarm {
  PortraitLyricsPrewarm({
    required PortraitMetrics metrics,
    required double gridWidth,
    required this._lines,
    this.budgetMicros = portraitLyricsPrewarmBudgetMicros,
  }) : _canvas = PortraitCanvas(
         metrics: metrics,
         unit: 1,
         gridWidth: gridWidth,
         height: 1,
         dark: false,
       ),
       _width = gridWidth - portraitLyricsGutter;

  final PortraitCanvas _canvas;
  final double _width;
  final List<PortraitPrewarmLine> _lines;
  final int budgetMicros;

  Timer? _timer;
  int _next = 0;
  bool _running = false;
  bool _cancelled = false;

  /// 每折完一片回调一次，参数是已折行数。
  ///
  /// 宿主用它触发重绘：歌词页的渐进排版只精排「已折前缀 + 视口」，进度推进
  /// 意味着下一帧能补上更多行。留空则纯预热（不影响正确性）。
  void Function(int folded)? onFolded;

  /// 已折行数。**取消后仍然保留**：折好的结果在字形端口的折行记忆里，
  /// 绘制照样能命中，把它清零等于让页面重排一遍。
  int get foldedLines => _next;

  /// 是否还有分片在排队（或正在执行）。
  bool get running => _running;

  /// 还没折的行数。
  int get pendingLines => _cancelled ? 0 : _lines.length - _next;

  /// 全部折完（或已取消）时为 true。
  bool get done => _cancelled || _next >= _lines.length;

  /// 开始（或继续）分片；已开始过、已结束或已取消都直接返回。
  void start() {
    if (_running || _cancelled || _next >= _lines.length) {
      return;
    }
    _running = true;
    _scheduleNext();
  }

  /// 取消未完成的分片：定时器立刻释放，之后的 [pumpChunk] 一律空转。
  void cancel() {
    _timer?.cancel();
    _timer = null;
    _running = false;
    _cancelled = true;
  }

  /// 执行一个分片，返回本片折了几行。
  ///
  /// 测试可以直接连续调它，不必等定时器；[start] 是给宿主用的循环入口。
  int pumpChunk() {
    if (_cancelled || _next >= _lines.length) {
      return 0;
    }
    final Stopwatch watch = Stopwatch()..start();
    int handled = 0;
    while (_next < _lines.length) {
      // 预算在行首检查：保证一片最多多付一行，而不是把整篇塞进一帧。
      if (handled > 0 && watch.elapsedMicroseconds >= budgetMicros) {
        break;
      }
      final (String text, String translation) = _lines[_next];
      _next += 1;
      handled += 1;
      _canvas.wrap(text, _width, portraitLyricsBodySize, 'regular');
      // 当前行是 22 demibold：哪一行成为当前行都要能命中，两种字重都先折。
      _canvas.wrap(text, _width, portraitLyricsActiveBodySize, 'demibold');
      if (translation.isNotEmpty) {
        _canvas.wrap(
          translation,
          _width,
          portraitLyricsTranslationSize,
          'regular',
        );
      }
    }
    if (_next < _lines.length) {
      if (_running) {
        _scheduleNext();
      }
    } else {
      _running = false;
      _timer?.cancel();
      _timer = null;
    }
    if (handled > 0) {
      onFolded?.call(_next);
    }
    return handled;
  }

  void _scheduleNext() {
    _timer?.cancel();
    _timer = Timer(Duration.zero, () {
      _timer = null;
      if (_running) {
        pumpChunk();
      }
    });
  }
}

/// 宿主侧的预热驱动：按「歌词文档身份 + 页宽」决定要不要新建任务。
///
/// 同一份文档重复调用 [sync] 不会再建任务；文档或宽度变了先取消旧的再建新的，
/// 保证过期文档的分片不会继续跑。
class PortraitLyricsPrewarmDriver {
  PortraitLyricsPrewarmDriver({required this._metrics});

  final PortraitMetrics Function() _metrics;

  /// 透传给新任务的分片回调：宿主在 `sync` 前设一次即可。
  void Function(int folded)? onFolded;

  Object? _source;
  double? _width;
  PortraitLyricsPrewarm? _job;

  /// 当前任务的实例（同一文档重复 [sync] 时保持不变）。
  PortraitLyricsPrewarm? get job => _job;

  /// 当前文档已折好的行数；没有任务（或已取消）时为 0。
  ///
  /// 注意 [cancel] 之后这里回到 0，这是**有意**的：`cancel` 只在换歌/换页宽时调用，
  /// 那时旧的折行结果与当前文档无关，不能拿它当已折前缀。
  int get foldedLines => _job?.foldedLines ?? 0;

  void sync({
    required Object source,
    required double gridWidth,
    required List<PortraitPrewarmLine> Function() lines,
  }) {
    // 身份命中时连待排列表都不构造：播放时每帧都会走到这里，构造是纯浪费。
    if (identical(_source, source) && _width == gridWidth && _job != null) {
      return;
    }
    cancel();
    final List<PortraitPrewarmLine> payload = lines();
    if (payload.isEmpty) {
      return;
    }
    _source = source;
    _width = gridWidth;
    _job = PortraitLyricsPrewarm(
      metrics: _metrics(),
      gridWidth: gridWidth,
      lines: payload,
    )
      ..onFolded = onFolded
      ..start();
  }

  void cancel() {
    _job?.cancel();
    _job = null;
    _source = null;
    _width = null;
  }
}
