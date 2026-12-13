// [file] lite_player_bar.dart - 区块索引: [bar] [layout] [actions]
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../../basic/basic_models.dart';
import '../../basic/siren_controller.dart';
import '../../domain/player/sleep_timer_controller.dart';
import '../app/lite_theme.dart';
import '../debug/lite_perf.dart';
import 'lite_controls.dart';
import 'lite_detail_flight.dart';
import 'lite_frosted.dart';
import 'lite_infinity_loader.dart';
import 'lite_media_row.dart';
import 'lite_sleep_timer_sheet.dart';

// [player] 对应 Full `portrait_layout.dart` 的播放条。
class LitePlayerBar extends StatefulWidget {
  const LitePlayerBar({
    super.key,
    required this.controller,
    required this.onTrack,
    required this.onQueue,
    this.onTogglePlay,
    this.onCaptureReady,
  });

  final BasicController controller;

  /// 点曲目信息区进详情。[flight] 是点击瞬间捕获的入场起点（播放条/封面/
  /// 标题/艺术家的全局矩形），供展开式入场动画使用；捕获失败为 null，
  /// 打开方回退普通方式。
  final void Function(SirenSong song, LiteFlightSource? flight) onTrack;
  final VoidCallback onQueue;
  final VoidCallback? onTogglePlay;

  /// [flight] 注册条子的实时捕获函数（[_LitePlayerBarState._captureFlight]）：
  /// 详情退场时按当前播放曲目重新捕获条子现状，退场共享元素副本改飞当前
  /// 这首——否则副本还是打开时那份，旧封面会在返回瞬间闪现。见
  /// [LiteDetailFlight.liveSource]。
  final void Function(LiteFlightSource? Function(SirenSong track))?
  onCaptureReady;

  @override
  State<LitePlayerBar> createState() => _LitePlayerBarState();
}

/// [boot] 主键位显示状态机：true = ∞ 加载标识，false = 播放/暂停键。
///
/// 显示规则：
/// - 出现沿（queue 空 → 非空）：默认 ∞（无论当帧状态，先转起来）；
/// - 换曲边沿（已认领曲目 id 变化）：立即 ∞——换曲必经加载；
/// - 加载/未知（buffering、无曲目、status 处于「正在准备」）：∞；
/// - playing == true 且无保持期挂起：立即显示播放键（II）；
/// - 其余稳定暂停帧：保持期确认后才显示播放键 ▶——「缓冲结束、已就绪
///   未起播」的瞬时暂停帧不闪键；保持期内回到加载类则取消切换，∞ 续转。
class _LitePlayerBarState extends State<LitePlayerBar>
    with TickerProviderStateMixin {
  bool _showLoader = true;
  bool _wasVisible = false;

  /// 已认领的播放曲目 id：非空且 id 变化 = 换曲边沿。
  String? _claimedTrackId;

  /// ∞ → 播放键 的保持期：暂停样式的帧 / 乐观换曲都要稳定这么久才真的
  /// 切键；到期时若状态已回到加载类则继续 ∞。
  static const Duration _kSwitchGrace = Duration(milliseconds: 450);

  // [swipe] 左右滑动切歌：曲目信息区跟手滚动，松手按位移/速度判定切换或
  // 回弹。偏移走 ValueNotifier——拖动/回弹每帧只重排槽位（Positioned），
  // 封面/文字子树作为常量 child 不随帧重建。
  static const double _kSwitchFraction = 0.35; // 位移过信息区宽度的比例
  static const double _kFlingVelocity = 700;   // 甩动速度阈值（逻辑像素/s）
  static const Duration _kSettleDuration = Duration(milliseconds: 240);

  final ValueNotifier<double> _swipe = ValueNotifier<double>(0);
  AnimationController? _settle;
  double _swipeWidth = 0;

  /// 滑动候场槽（build 时按播放模式重算）：null = 该侧锁死（无相邻行）。
  _Neighbor? _prevNeighbor;
  _Neighbor? _nextNeighbor;

  Timer? _grace;

  @override
  void initState() {
    super.initState();
    widget.onCaptureReady?.call(_captureFlight);
  }

  @override
  void didUpdateWidget(LitePlayerBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onCaptureReady != widget.onCaptureReady) {
      widget.onCaptureReady?.call(_captureFlight);
    }
  }

  // [flight] 入场起点捕获钥匙：面板（含进度线的磨砂面）、封面、标题、艺术家。
  final GlobalKey _panelKey = GlobalKey();
  final GlobalKey _coverKey = GlobalKey();
  final GlobalKey _titleKey = GlobalKey();
  final GlobalKey _artistKey = GlobalKey();

  // [flight] 条子封面当前上屏的本地文件 + 它对应的封面地址。展开动画的封面
  // 副本拿这条路径当垫图（同一 ImageProvider 键 → 首帧同步出图），所以
  // 必须认准「这条路径画的确实是当前这首歌」，否则宁可不用。
  String? _coverPath;
  String _coverPathOf = '';

  /// `LiteCover.onPath`：封面解析出本地文件时回报。只做字段赋值——
  /// 这个回调可能在 build 期间触发，不能 setState。
  void _rememberCoverPath(String cover, String? path) {
    _coverPath = path;
    _coverPathOf = path == null ? '' : cover;
  }

  Rect? _rectOfKey(GlobalKey key) {
    final BuildContext? ctx = key.currentContext;
    if (ctx == null) return null;
    final RenderObject? ro = ctx.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
    // [flight] 整树可能存在显示缩放（LiteDisplayScaleViewport 的
    // Transform.scale）：矩形必须经完整变换映射到全局。只拿
    // localToGlobal(origin) 再拼本地 size 会得到「缩放原点+未缩放尺寸」
    // 的混合矩形——捕获的播放条矩形整体缩小 1/缩放系数，展开表面的
    // 右缘缺口与共享元素错位都源于此。
    return MatrixUtils.transformRect(
      ro.getTransformTo(null),
      Offset.zero & ro.size,
    );
  }

  /// 点曲目信息区的瞬间捕获展开式入场的起点；任何一块矩形拿不到就
  /// 返回 null（打开方回退普通打开，不做动画）。
  LiteFlightSource? _captureFlight(SirenSong track) {
    final Rect? panel = _rectOfKey(_panelKey);
    final Rect? cover = _rectOfKey(_coverKey);
    final Rect? title = _rectOfKey(_titleKey);
    final Rect? artist = _rectOfKey(_artistKey);
    if (panel == null || cover == null || title == null || artist == null) {
      return null;
    }
    return LiteFlightSource(
      panel: panel,
      cover: cover,
      title: title,
      artist: artist,
      song: track,
      artCache: widget.controller.artCache,
      // 垫图只认「当前这首歌」的路径：换曲瞬间还没解析出新路径时宁可不垫
      // （退回落位淡入），也不要拿上一首的封面去垫。
      coverPath: track.cover == _coverPathOf ? _coverPath : null,
    );
  }

  /// 当帧状态是否应显示 ∞（换曲边沿按上一帧认领的曲目判断）。
  bool _stateWantsLoader(BasicViewState state) {
    if (state.buffering || state.playingTrack == null) {
      return true;
    }
    if (_claimedTrackId != null && state.playingTrack!.id != _claimedTrackId) {
      return true;
    }
    return state.playerStatus.startsWith('正在准备');
  }

  /// 排一个保持期：期间 ∞ 保持不动，到期重估——状态仍是加载类则续转
  /// （不切），否则切播放键。暂停帧确认与乐观换曲共用。
  void _startHold() {
    _grace?.cancel();
    _grace = Timer(_kSwitchGrace, () {
      if (!mounted) return;
      if (_stateWantsLoader(widget.controller.state)) return;
      setState(() => _showLoader = false);
    });
  }

  /// 播放条上发起换曲（下一首等）：乐观切 ∞，不等缓冲发布——
  /// 消掉「点按后旧 II 再停留一小段」的闪现。
  void _beginSwitch() {
    if (!mounted) return;
    _claimedTrackId = null;
    if (_showLoader) {
      _startHold();
      return;
    }
    setState(() => _showLoader = true);
    _startHold();
  }

  // ---- [swipe] 滑动切歌 ----

  /// 候场槽按播放模式重算（与 MusicPlayer.navigate 的语义对齐）：
  /// - 顺序：相邻行，边界外锁死（next 会报「队列已播放完」）；
  /// - 列表循环：取模相邻，首尾互通；
  /// - 随机：下一首由 Random 抽取、上一首走实际播放历史，都无法预知
  ///   → 未知占位槽（可切，内容交给引擎）；
  /// - 单曲循环：navigate 前后皆当前曲 → 滑动切歌禁用。
  void _updateNeighbors(BasicViewState state) {
    _prevNeighbor = null;
    _nextNeighbor = null;
    final SirenSong? track = state.playingTrack;
    final List<SirenSong> queue = state.queue;
    final int index = state.queueIndex;
    if (track == null || queue.length < 2 || index < 0 || index >= queue.length) {
      return;
    }
    switch (state.queueMode) {
      case 'one':
        break;
      case 'shuffle':
        _prevNeighbor = const _Neighbor.unknown();
        _nextNeighbor = const _Neighbor.unknown();
      case 'off':
        if (index > 0) {
          _prevNeighbor = _Neighbor.song(queue[index - 1]);
        }
        if (index < queue.length - 1) {
          _nextNeighbor = _Neighbor.song(queue[index + 1]);
        }
      default:
        _prevNeighbor = _Neighbor.song(
          queue[(index - 1 + queue.length) % queue.length],
        );
        _nextNeighbor = _Neighbor.song(queue[(index + 1) % queue.length]);
    }
  }

  void _swipeStart() {
    // 进行中的回弹/补完动画被新手势接管：停在当前偏移继续跟手。
    _settle?.stop();
  }

  void _swipeUpdate(double delta) {
    if (_swipeWidth <= 0) return;
    double dx = _swipe.value + delta;
    // 锁死侧不产生位移（「拉不动」）。
    if (dx > 0 && _prevNeighbor == null) dx = 0;
    if (dx < 0 && _nextNeighbor == null) dx = 0;
    _swipe.value = dx.clamp(-_swipeWidth, _swipeWidth);
  }

  void _swipeEnd(DragEndDetails details) {
    final double dx = _swipe.value;
    if (dx == 0 || _swipeWidth <= 0) return;
    final bool leftward = dx < 0; // 左滑 → 下一首，右滑 → 上一首
    final _Neighbor? neighbor = leftward ? _nextNeighbor : _prevNeighbor;
    if (neighbor == null) {
      _settleSwipe(0);
      return;
    }
    final double velocity = details.velocity.pixelsPerSecond.dx;
    final bool sameDirection = leftward ? velocity <= 0 : velocity >= 0;
    final bool enough =
        dx.abs() >= _swipeWidth * _kSwitchFraction && sameDirection;
    final bool fling =
        sameDirection && velocity.abs() >= _kFlingVelocity;
    if (enough || fling) {
      _settleSwipe(leftward ? -_swipeWidth : _swipeWidth,
          then: () => _commitSwitch(leftward ? 1 : -1));
    } else {
      _settleSwipe(0);
    }
  }

  /// 回弹 / 补完动画：easeOutCubic 滑向目标；补完到边界后回调真正切歌。
  void _settleSwipe(double target, {VoidCallback? then}) {
    _settle?.dispose();
    _settle = null;
    final double from = _swipe.value;
    if ((target - from).abs() < 0.5) {
      _swipe.value = target;
      then?.call();
      return;
    }
    final AnimationController controller = AnimationController(
      vsync: this,
      duration: _kSettleDuration,
    );
    _settle = controller;
    controller.addListener(() {
      final double t = Curves.easeOutCubic.transform(controller.value);
      _swipe.value = from + (target - from) * t;
      // 判定完成放在 listener 里而非 statusListener：elapsed == duration
      // 的边界帧 statusListener 不触发（真机与测试都踩过），listener 在
      // v=1.0 的同一帧必然回调，补完与切歌同帧衔接无跳变。
      if (controller.value >= 1.0) {
        _settle?.dispose();
        _settle = null;
        then?.call();
      }
    });
    controller.forward();
  }

  /// 滑动切换提交：内容区先归位（候场槽正好滑到 0 位），随即乐观 ∞ +
  /// 调控制器换曲——controller.next/previous 内同步发布新状态，同一帧
  /// 内完成「槽位归位 + 新曲上屏」，无中间帧。
  void _commitSwitch(int direction) {
    _swipe.value = 0;
    _beginSwitch();
    if (direction > 0) {
      unawaited(widget.controller.next());
    } else {
      unawaited(widget.controller.previous());
    }
  }

  @override
  void dispose() {
    _grace?.cancel();
    _settle?.dispose();
    _swipe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, child) {
      if (kDebugMode) LitePerfMonitor.count('player_bar_build');
      final BasicViewState state = widget.controller.state;
      if (state.queue.isEmpty) {
        // 隐藏沿：下次出现重新走「默认 ∞」。
        _wasVisible = false;
        _grace?.cancel();
        _claimedTrackId = null;
        return const SizedBox.shrink();
      }
      final SirenSong? track = state.playingTrack;
      _updateNeighbors(state);
      final LitePalette palette = LitePalette.of(context);
      final bool stateWantsLoader = _stateWantsLoader(state);
      final bool appeared = !_wasVisible;
      _wasVisible = true;
      if (appeared) {
        // [boot] 出现沿：默认显示 ∞ 加载动画（先转起来，状态更新再纠正）。
        _showLoader = true;
        _grace?.cancel();
      } else if (_showLoader != stateWantsLoader) {
        if (stateWantsLoader) {
          _showLoader = true;
          _grace?.cancel();
        } else if (state.playing && (_grace?.isActive ?? false) != true) {
          // 起播确认（无保持期挂起）：立即切播放键。
          _grace?.cancel();
          _showLoader = false;
        } else if (!(_grace?.isActive ?? false)) {
          // 暂停样式的帧：排保持期确认，防瞬时帧闪键。
          _startHold();
        }
        // 保持期活跃时：∞ 保持，到期重估。
      } else if (stateWantsLoader && (_grace?.isActive ?? false)) {
        // 保持期内回到加载类（缓冲/起播）：取消切键，∞ 无缝续转。
        _grace?.cancel();
      }
      if (appeared &&
          _showLoader &&
          !stateWantsLoader &&
          !(_grace?.isActive ?? false)) {
        // 出现帧兜底：默认 ∞ 之后当帧就是稳定的播放/暂停样式也要排保持期，
        // 否则没有后续发布（narrow notify 下播放中不广播）时 ∞ 会一直挂着。
        _startHold();
      }
      _claimedTrackId = track?.id;
      // [frost] 条子浮在页面内容之上（见 lite_shell），所以这层磨砂下面是
      // 真的列表像素：滚动时行会从条子后面糊过去。
      return Material(
        type: MaterialType.transparency,
        child: RepaintBoundary(
          child: LiteFrostedPanel(
            key: _panelKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // [frost] 进度线独立成层：播放 ticker 每 100ms 改一次 value，
                // 不加边界的话每次都把磨砂面板的层划伤，BackdropFilter 跟着重糊。
                // [perf] 进度线只听窄通道（playbackPosition），不再随外层
                // ListenableBuilder 每 100ms 重建整条 bar。
                RepaintBoundary(
                  child:
                      ValueListenableBuilder<
                        ({double positionMs, double durationMs})
                      >(
                        valueListenable: widget.controller.playbackPosition,
                        builder: (context, progress, _) {
                          final double fraction = progress.durationMs > 0
                              ? (progress.positionMs / progress.durationMs)
                                    .clamp(0.0, 1.0)
                              : 0;
                          return LinearProgressIndicator(
                            value: fraction,
                            minHeight: 2,
                            color: LitePalette.amber,
                            backgroundColor: palette.line.withValues(alpha: .5),
                            semanticsLabel: '播放进度',
                          );
                        },
                      ),
                ),
                SizedBox(
                  height: litePlayerBarInset - 2,
                  child: Row(
                    children: [
                      // [swipe] 曲目信息区：左右拖动跟手滚动切换上/下一首。
                      // ClipRect 裁掉滑出边界的槽；GestureDetector 只注册
                      // 水平拖动，tap 仍由槽内的 InkWell 处理（打开详情）。
                      Expanded(
                        child: ClipRect(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onHorizontalDragStart: (_) => _swipeStart(),
                            onHorizontalDragUpdate: (DragUpdateDetails d) =>
                                _swipeUpdate(d.delta.dx),
                            onHorizontalDragEnd: _swipeEnd,
                            child: LayoutBuilder(
                              builder: (BuildContext context, BoxConstraints constraints) {
                                final double width = constraints.maxWidth;
                                _swipeWidth = width;
                                final Widget currentSlot = _currentContent(
                                  track,
                                  palette,
                                );
                                final Widget? prevSlot =
                                    _prevNeighbor == null
                                    ? null
                                    : _neighborContent(_prevNeighbor!, palette);
                                final Widget? nextSlot =
                                    _nextNeighbor == null
                                    ? null
                                    : _neighborContent(_nextNeighbor!, palette);
                                return ValueListenableBuilder<double>(
                                  valueListenable: _swipe,
                                  builder: (BuildContext context, double dx, _) {
                                    return Stack(
                                      children: <Widget>[
                                        if (prevSlot != null)
                                          Positioned(
                                            left: dx - width,
                                            top: 0,
                                            bottom: 0,
                                            width: width,
                                            child: prevSlot,
                                          ),
                                        if (nextSlot != null)
                                          Positioned(
                                            left: dx + width,
                                            top: 0,
                                            bottom: 0,
                                            width: width,
                                            child: nextSlot,
                                          ),
                                        Positioned(
                                          left: dx,
                                          top: 0,
                                          bottom: 0,
                                          width: width,
                                          child: currentSlot,
                                        ),
                                      ],
                                    );
                                  },
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                      // [boot] 主键位三态：默认/加载/未知 → ∞ 加载标识（与下拉
                      // 刷新同款，progress 为 null 直接进循环动画），不可点；
                      // 状态更新后切到播放/暂停键（见 _showLoader 状态机）。
                      if (_showLoader)
                        const _PlayerBarLoader()
                      else
                        _PlayerBarAction(
                          tooltip: state.playing ? '暂停' : '播放',
                          glyph: state.playing
                              ? LiteGlyph.pause
                              : LiteGlyph.play,
                          onTap: widget.onTogglePlay ?? widget.controller.togglePlay,
                          primary: true,
                        ),
                      _PlayerBarTimerAction(
                        timer: widget.controller.sleepTimer,
                        onTap: () => showLiteSleepTimerSheet(
                          context,
                          widget.controller.sleepTimer,
                        ),
                      ),
                      _PlayerBarAction(
                        tooltip: '播放队列',
                        glyph: LiteGlyph.queue,
                        onTap: widget.onQueue,
                      ),
                      const SizedBox(width: 12),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  // ---- [swipe] 滑动槽内容 ----

  /// 当前曲目槽：tap 打开详情（捕获 flight 起点），flight 钥匙只挂在这里。
  Widget _currentContent(SirenSong? track, LitePalette palette) {
    return InkWell(
      onTap: track == null
          ? null
          : () => widget.onTrack(track, _captureFlight(track)),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 7, 8, 7),
        child: Row(
          children: [
            LiteCover(
              key: _coverKey,
              cover: track?.cover ?? '',
              artCache: widget.controller.artCache,
              glyph: LiteGlyph.music,
              dimension: kLiteBarCoverSize,
              // [flight] 回报上屏文件：展开动画的封面副本用它当垫图（同一
              // ImageProvider 键 → 首帧同步出图，不再闪一次占位块）。
              onPath: _rememberCoverPath,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: track == null
                  ? Text(
                      '当前没有播放曲目',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    )
                  : _trackTexts(
                      track,
                      titleKey: _titleKey,
                      artistKey: _artistKey,
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// 候场槽：与当前槽同样的信息布局（封面/标题/艺术家跟手滚动入场）；
  /// 随机模式的未知槽只给一枚淡色音乐符——切歌结果交给引擎，不预渲染
  /// 猜测内容。候场槽不挂 flight 钥匙（GlobalKey 全树唯一）。
  Widget _neighborContent(_Neighbor neighbor, LitePalette palette) {
    final SirenSong? song = neighbor.song;
    if (song == null) {
      return Center(
        child: LiteIcon(LiteGlyph.music, size: 22, color: palette.muted),
      );
    }
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(20, 7, 8, 7),
      child: Row(
        children: [
          LiteCover(
            cover: song.cover,
            artCache: widget.controller.artCache,
            glyph: LiteGlyph.music,
            dimension: 38,
          ),
          const SizedBox(width: 10),
          Expanded(child: _trackTexts(song)),
        ],
      ),
    );
  }

  Widget _trackTexts(
    SirenSong song, {
    Key? titleKey,
    Key? artistKey,
  }) {
    final LitePalette palette = LitePalette.of(context);
    // 副标题与列表行/详情页同式：`艺术家 - 专辑`（任一侧为空则只剩另一侧，
    // 都空则不显示）。flight 副本本来就按这个全式渲染，两边一致后展开时
    // 副标题文本不再跳变。
    final String subtitle = liteSongSubtitle(song.artist, song.album);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          song.title,
          key: titleKey,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: palette.ink,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (subtitle.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            subtitle,
            key: artistKey,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.muted, fontSize: 9),
          ),
        ],
      ],
    );
  }
}

/// 主键位的加载态：与下拉刷新同款 ∞ 加载标识，progress 为 null——
/// 组件出生即进循环动画（起点停顿 → 加速 → 中点峰值 → 减速），无拖动跟手段。
class _PlayerBarLoader extends StatelessWidget {
  const _PlayerBarLoader();

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '加载中',
      child: Container(
        width: 43,
        height: 43,
        margin: const EdgeInsetsDirectional.only(start: 5),
        alignment: Alignment.center,
        // [perf] 加载标识逐帧重绘：独立 RepaintBoundary 隔离，避免把
        // 磨砂面板的 BackdropFilter 层每帧拖着重画。
        child: RepaintBoundary(
          child: LiteInfinityLoader(
            // 与下拉刷新头（width 65 / 默认线宽 6）同比例缩到 43 槽位。
            width: 43,
            strokeWidth: 4,
            color: LitePalette.of(context).ink,
          ),
        ),
      ),
    );
  }
}

class _PlayerBarAction extends StatelessWidget {
  const _PlayerBarAction({
    required this.glyph,
    required this.tooltip,
    required this.onTap,
    this.primary = false,
  });

  final LiteGlyph glyph;
  final String tooltip;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 43,
          height: 43,
          margin: const EdgeInsetsDirectional.only(start: 5),
          alignment: Alignment.center,
          child: LiteIcon(
            glyph,
            size: primary ? 22 : 20,
            color: onTap == null ? palette.muted : palette.ink,
          ),
        ),
      ),
    );
  }
}

class _PlayerBarTimerAction extends StatelessWidget {
  const _PlayerBarTimerAction({required this.timer, required this.onTap});

  final SleepTimerController timer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    final String badge = timer.badgeText();
    return Tooltip(
      message: '定时停止播放',
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 43,
          height: 43,
          margin: const EdgeInsetsDirectional.only(start: 5),
          alignment: Alignment.center,
          child: Text(
            badge.isEmpty ? '定时' : badge,
            maxLines: 1,
            style: TextStyle(
              color: timer.active ? LitePalette.amber : palette.ink,
              fontSize: badge.isEmpty ? 12 : 10.5,
              fontWeight: FontWeight.w600,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

/// [swipe] 滑动候场槽：song = 相邻行内容；unknown = 随机模式下上一首/
/// 下一首由抽取与播放历史决定、无法预知 → 占位槽。
class _Neighbor {
  const _Neighbor.song(this.song) : unknown = false;
  const _Neighbor.unknown() : song = null, unknown = true;
  final SirenSong? song;
  final bool unknown;
}
