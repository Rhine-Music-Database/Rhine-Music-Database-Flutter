// [file] lite_player_page.dart - 区块索引: [detail] [lyrics] [queue] [seek]
import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui show Image;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
// [reorder] RenderRepaintBoundary：真身渲染快照（toImage）。
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../basic/basic_art_cache.dart' show BasicArtCache;
import '../../basic/basic_art_cache_worker.dart'
    show basicArtOriginalRequestUrl, basicArtRequestUrl;
import '../../basic/basic_models.dart';
import '../../basic/siren_controller.dart';
import '../../platform/gallery.dart';
import '../app/lite_theme.dart';
import '../audio/lite_audio_link.dart';
import '../widgets/lite_controls.dart';
import '../widgets/lite_detail_flight.dart';
import '../widgets/lite_frosted.dart';
import '../widgets/lite_infinity_loader.dart';
import '../widgets/lite_media_row.dart';

// [detail] 对应 Full 竖屏歌曲详情与歌词页。
class LiteSongPage extends StatefulWidget {
  const LiteSongPage({
    super.key,
    required this.controller,
    required this.song,
    this.followPlaying = false,
    this.flightKeys,
    this.audioLink,
    this.onOpenQueue,
    this.onOpenComments,
    this.onOpenAudioSettings,
    this.onTogglePlay,
    this.gallery = const GalleryPort(),
  });

  final BasicController controller;

  /// 音频链路（LiteAudioLink）：底部品牌位显示当前音频流信息的真值源。
  /// 为 null（旧测试装配）时底部回落 RHINE。
  final LiteAudioLink? audioLink;

  /// 打开时传入的曲目：固定模式下就是显示的曲；跟随模式下是
  /// playingTrack 为空（未播/已停）时的回退显示。
  final SirenSong song;

  /// true = 播放条点进来的详情：跟随当前播放曲目（切歌时页面整体换曲）；
  /// false = 点条目进来的详情：固定显示打开时的那首（原逻辑）。
  final bool followPlaying;

  /// 展开式入场的落点钥匙（仅播放条入口的 flight 提供）：挂到封面/标题/
  /// 艺术家-专辑上供 flight 实测目标矩形；页面自己的三件套在交接窗口前
  /// 藏起来（[LiteFlightFade]），等飞行副本淡出时接棒。
  final LiteSongFlightKeys? flightKeys;

  /// 播放详情底部的「播放队列」入口。
  final VoidCallback? onOpenQueue;

  /// 底部工具栏的「评论」入口：携带当前展示的曲目（follow 模式下是
  /// 跟随解析后的曲）。
  final void Function(SirenSong song)? onOpenComments;

  /// 底部工具栏的「高级音频设置」入口。
  final VoidCallback? onOpenAudioSettings;
  final VoidCallback? onTogglePlay;

  /// [cover] 长按封面「保存封面」的落盘端口（测试注入假通道）。
  final GalleryPort gallery;

  @override
  State<LiteSongPage> createState() => _LiteSongPageState();
}

class _LiteSongPageState extends State<LiteSongPage> {
  /// [lyrics] 歌词展开态：工具栏「歌词」在展开/收起间切换。仅当前曲且有
  /// 歌词时可展开（无歌词不响应；单行歌词展开后停在第 1 行）。
  bool _lyricsExpanded = false;

  /// [lyrics] 中部区域高度（封面垂直居中换算用）：区域是 Expanded 布局，
  /// 高度构建期不可得（SliverFillRemaining 子树里不能用 LayoutBuilder——
  /// 内在尺寸查询会抛异常），只能挂 GlobalKey 帧后实测。
  final GlobalKey _lyricRegionKey = GlobalKey();
  double? _lyricRegionExtent;

  /// [lyrics] 页面固定开销（标题区 + 播放控制区 + 上下间距 + 工具栏）：
  /// 这些块的高度不随 sliver 扩展变化，帧后实测，用于封面避让预算。
  final GlobalKey _titleKey = GlobalKey();
  final GlobalKey _controlsKey = GlobalKey();
  double? _fixedOverhead;

  /// LayoutBuilder 视口高度（构建期记录，测量里换算分数间距用）。
  double _pageExtent = 0;

  /// 帧后实测：中部区域高度（居中换算）与固定开销（封面避让预算）。
  /// 变化超过 0.5px 才刷新，避免重建循环。
  void _measureLayout() {
    final double? regionExtent = _lyricRegionKey.currentContext?.size?.height;
    if (regionExtent != null) {
      final double? current = _lyricRegionExtent;
      if (current == null || (regionExtent - current).abs() > .5) {
        setState(() => _lyricRegionExtent = regionExtent);
      }
    }
    final double? titleH = _titleKey.currentContext?.size?.height;
    final double? controlsH = _controlsKey.currentContext?.size?.height;
    if (titleH == null || controlsH == null) {
      return;
    }
    final double gapTop = (_pageExtent * .035).clamp(18.0, 32.0);
    final double gapBottom = (_pageExtent * .018).clamp(12.0, 22.0);
    // 24 = SliverFillRemaining 子树的左右上下 padding（12+12）；顶部空隙
    // 与外层 build 同式（屏幕高 * .025）；72 = _PlayerToolbar 固定高。
    final double overhead =
        24 +
        MediaQuery.sizeOf(context).height * .025 +
        titleH +
        gapTop +
        controlsH +
        gapBottom +
        72;
    final double? current = _fixedOverhead;
    if (current == null || (overhead - current).abs() > .5) {
      setState(() => _fixedOverhead = overhead);
    }
  }

  void _toggleLyrics() {
    setState(() => _lyricsExpanded = !_lyricsExpanded);
  }

  // [cover] 长按封面「保存封面」：封面矩形实测键 + 上屏文件记录（onPath
  // 契约：只赋值不 setState）。保存目标在长按时刻快照锁定；浮层存续期间
  // 发生曲目切换则立即自动取消（浮层键用于精准 pop 这一条路由）。
  final GlobalKey _coverKey = GlobalKey();
  final GlobalKey _coverSheetKey = GlobalKey();
  String? _displayedCover;
  String? _displayedCoverPath;

  /// 浮层打开状态与打开时的曲目 id（切歌自动取消的判据）。
  bool _coverSheetOpen = false;
  String? _coverSheetSongId;

  /// 长按封面：锁定封面矩形与快照，弹出「保存封面」按钮。按钮以外任意
  /// 区域点击（barrier）即取消；切歌同样取消。
  void _openCoverSaveSheet(SirenSong song) {
    final BuildContext? ctx = _coverKey.currentContext;
    if (ctx == null) return;
    final RenderBox? box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || box.size.isEmpty) return;
    final Rect coverRect = box.localToGlobal(Offset.zero) & box.size;
    final _CoverSnapshot snapshot = _CoverSnapshot(
      song: song,
      cover: song.cover,
      path: _displayedCover == song.cover ? _displayedCoverPath : null,
    );
    _coverSheetOpen = true;
    _coverSheetSongId = song.id;
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭保存封面',
      barrierColor: Colors.transparent,
      pageBuilder: (_, _, _) => KeyedSubtree(
        key: _coverSheetKey,
        child: _SaveCoverSheet(
          coverRect: coverRect,
          onSave: () => _saveCover(snapshot),
        ),
      ),
    ).whenComplete(() {
      _coverSheetOpen = false;
      _coverSheetSongId = null;
    });
  }

  /// 精准取消「保存封面」浮层：经浮层自身 context pop，不会误关其他路由；
  /// 浮层已不在（手动点过按钮/barrier）则跳过。
  void _cancelCoverSheet() {
    if (!_coverSheetOpen) return;
    final BuildContext? ctx = _coverSheetKey.currentContext;
    if (ctx == null) return;
    Navigator.of(ctx).pop();
  }

  /// 保存长按时刻的封面：解析字节 → 通道落盘 → 轻提示。失败如实提示并带
  /// 具体原因，不假装成功。
  Future<void> _saveCover(_CoverSnapshot snapshot) async {
    (Uint8List, String)? resolved;
    String? failure;
    try {
      resolved = await _coverBytes(snapshot);
    } on _CoverSourceError catch (error) {
      failure = error.detail;
    }
    if (!mounted) return;
    if (resolved == null) {
      _toast('封面保存失败：$failure');
      return;
    }
    final (Uint8List bytes, String mime) = resolved;
    final String? error = await widget.gallery.save(
      bytes: bytes,
      name: _coverFileName(snapshot.song),
      mime: mime,
    );
    if (!mounted) return;
    _toast(error == null ? '已保存到相册' : '封面保存失败：$error');
  }

  /// 解析封面字节与 MIME：上屏本地文件优先（详情页原图未到时快照里是
  /// 缩略图，再试一次原图缓存）；直链文件与 data: URI 兜底。失败抛
  /// [_CoverSourceError]（带具体原因），由 [_saveCover] 收敛成提示。
  Future<(Uint8List, String)> _coverBytes(_CoverSnapshot snapshot) async {
    final String cover = snapshot.cover.trim();
    if (cover.isEmpty) {
      throw const _CoverSourceError('封面地址为空');
    }
    if (cover.startsWith('data:image/')) {
      final UriData data;
      try {
        data = UriData.parse(cover);
      } on FormatException {
        throw const _CoverSourceError('封面数据解析失败');
      }
      final Uint8List bytes = data.contentAsBytes();
      if (bytes.isEmpty) {
        throw const _CoverSourceError('封面数据为空');
      }
      final String mime = data.mimeType == 'text/plain'
          ? 'image/png'
          : data.mimeType;
      return (bytes, _sniffMime(bytes, mime));
    }
    // 缓存链路只认 http(s)：file:/// 与本地路径单独读。
    String? path = snapshot.path;
    final Uri? uri = Uri.tryParse(cover);
    final bool remote =
        uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
    if (remote) {
      final BasicArtCache? cache = widget.controller.artCache;
      if (cache == null) {
        throw const _CoverSourceError('封面缓存不可用');
      }
      // 原图缓存 → 缩略图缓存 → 上屏文件，逐级回退。
      path =
          await cache.localPath(
            basicArtOriginalRequestUrl(cover),
            original: true,
          ) ??
          await cache.localPath(basicArtRequestUrl(cover)) ??
          path;
      if (path == null || path.isEmpty) {
        throw const _CoverSourceError('封面尚未缓存完成，请稍后重试');
      }
    } else if (path == null && cover.startsWith('file://')) {
      path = uri?.toFilePath();
      if (path == null || path.isEmpty) {
        throw const _CoverSourceError('封面路径无效');
      }
    } else if (cover.startsWith('/')) {
      path = cover;
    } else {
      throw const _CoverSourceError('无法识别的封面地址');
    }
    final File file = File(path);
    if (!await file.exists()) {
      throw _CoverSourceError('封面文件不存在：$path');
    }
    final Uint8List bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      throw _CoverSourceError('封面文件为空：$path');
    }
    return (bytes, _sniffMime(bytes, null));
  }

  /// 魔数嗅探图片类型；无法识别时退回调用方给出的 MIME（data URI）或 jpg。
  static String _sniffMime(Uint8List bytes, String? fallback) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 12 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return 'image/gif';
    }
    return fallback ?? 'image/jpeg';
  }

  /// 相册里的展示名：`艺术家 - 曲名`（路径非法字符收敛成 `_`）。
  static String _coverFileName(SirenSong song) {
    final String raw = '${song.artist} - ${song.title}'.trim();
    final String safe = raw.replaceAll(RegExp(r'[\\/:*?"<>|\n\r]'), '_');
    return safe.isEmpty ? 'cover' : safe;
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// [seek] 详情页内所有 seek 入口（拖动条提交、点歌词行）的共享目标：
  /// native 回报追上目标之前，进度条与时间标签保持显示目标值——缓冲期
  /// native 会先回报 0/旧位置，直接跟回报会来回跳。
  final ValueNotifier<_SeekTarget?> seekTarget = ValueNotifier<_SeekTarget?>(
    null,
  );

  @override
  void dispose() {
    seekTarget.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, child) {
      final BasicController controller = widget.controller;
      final BasicViewState state = controller.state;
      // [follow] 播放条进来的详情跟随 playingTrack——控制器重建即整体换曲；
      // 点条目进来的固定显示打开时的那首。playingTrack 为空时回退到
      // 打开时的曲，此时页面按「非当前曲」渲染（中央键变回播放）。
      final SirenSong song = widget.followPlaying
          ? (state.playingTrack ?? widget.song)
          : widget.song;
      final bool isCurrent = state.playingTrack?.id == song.id;
      final bool showLyrics = isCurrent && state.lyricsPreviewId.isEmpty;
      // [lyrics] 展开生效条件：当前曲且有歌词；不满足时一律按收起渲染，
      // 工具栏按钮也无手势（无歌词/非当前曲不响应点击）。
      final bool lyricsExpanded =
          _lyricsExpanded && showLyrics && state.lyrics.isNotEmpty;
      final String subtitle = liteSongSubtitle(song.artist, song.album);
      final LitePalette palette = LitePalette.of(context);
      // [cover] 曲目切换即取消「保存封面」浮层：build 期间不动导航栈，
      // 帧后经浮层自身 context 精准 pop（清掉判据防重入）。
      if (_coverSheetOpen && _coverSheetSongId != song.id) {
        _coverSheetSongId = null;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _cancelCoverSheet(),
        );
      }
      // [lyrics] 帧后实测中部区域高度（封面居中换算依赖它），变化才刷新。
      WidgetsBinding.instance.addPostFrameCallback((_) => _measureLayout());
      return LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          // [lyrics] 视口高度记录：帧后实测固定开销时换算分数间距用。
          _pageExtent = constraints.maxHeight;
          // 参考图里的封面占页面主体的大部分，但窄屏或矮屏仍要为歌词、进度
          // 和两组控制留足空间；尺寸同时受可用宽高约束。
          // [lyrics] 封面动态避让：固定开销（标题区/播放控制区/上下间距/
          // 工具栏）帧后实测——这些块的高度不随 sliver 扩展变化，用它从
          // 视口高度反推封面预算：cover ≤ 视口 - 固定开销 - 封面/摘要间距
          // - 摘要槽。小屏上封面自动缩小让位，列内在高度恒 ≤ 视口，标题/
          // 底部控件不再被挤出。首帧实测未到时沿用旧上限，下一帧校正。
          final double lyricGap = (constraints.maxHeight * .024).clamp(
            16.0,
            28.0,
          );
          final double? overhead = _fixedOverhead;
          final double coverSize = math.min(
            560,
            math.min(
              math.max(120, constraints.maxWidth - 48),
              math.min(
                math.max(140, constraints.maxHeight * .43),
                math.max(
                  96,
                  overhead == null
                      ? double.infinity
                      : constraints.maxHeight -
                            overhead -
                            lyricGap -
                            _LyricSummary.kExtent -
                            4,
                ),
              ),
            ),
          );
          return CustomScrollView(
            key: PageStorageKey<String>('lite-song-${song.id}'),
            physics: const AlwaysScrollableScrollPhysics(
              parent: LiteScrollPhysics(),
            ),
            slivers: <Widget>[
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      SizedBox(
                        height: (MediaQuery.sizeOf(context).height) * .025,
                      ),
                      // [lyrics] 标题行（键供帧后实测固定开销）。
                      Row(
                        key: _titleKey,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                // [flight] 共享元素二：标题。
                                LiteFlightFade(
                                  child: Text(
                                    key: widget.flightKeys?.title,
                                    song.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: palette.ink,
                                      fontSize: 26,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (subtitle.isNotEmpty) ...<Widget>[
                                  const SizedBox(height: 7),
                                  // [flight] 共享元素三：艺术家-专辑。
                                  LiteFlightFade(
                                    child: Text(
                                      key: widget.flightKeys?.artist,
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: palette.muted,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 16),
                          // 参考图右上角扩散波标志的占位：纯白圆点，不接手势。
                          // Container(
                          //   key: const ValueKey<String>('lite-detail-orb'),
                          //   width: 36,
                          //   height: 36,
                          //   decoration: const BoxDecoration(
                          //     color: Colors.white,
                          //     shape: BoxShape.circle,
                          //   ),
                          // ),
                        ],
                      ),
                      SizedBox(
                        height: (constraints.maxHeight * .035).clamp(
                          18.0,
                          32.0,
                        ),
                      ),
                      // [lyrics] 中部区域三明治：① 底层封面列（展开时
                      // 封面缩到 75% 垫底，摘要让位）② 磨砂玻璃铺满
                      // 中部区域并向外溢 16px——模糊只落在封面与周边
                      // 底色上，标题/进度条/工具栏都在区域外保持清晰；
                      // 边缘用 ShaderMask 渐隐，不留硬边（BackdropFilter
                      // 的模糊逃不出遮罩，但平铺底色上模糊边缘不可见）
                      // ③ 歌词面板盖在玻璃上。f=0 时不上 BackdropFilter
                      // （Opacity 0 拦不住它，必须整层摘掉）。
                      Expanded(
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: <Widget>[
                            Column(
                              key: _lyricRegionKey,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                // [lyrics] 展开时封面垂直移到区域正中（与
                                // 活动歌词行同轴）：顶部预留 (区域高 - 缩放
                                // 后封面)/2 的动画空隙，收起时为 0；区域高
                                // 来自帧后实测。封面槽与下方空隙用同一条
                                // 320ms 曲线，收起态两者为 0/原值，布局与
                                // 旧版逐像素一致。
                                AnimatedContainer(
                                  height: lyricsExpanded
                                      ? (((_lyricRegionExtent ?? 0) -
                                                    coverSize * .75) /
                                                2)
                                            .clamp(0.0, double.infinity)
                                      : 0,
                                  duration: const Duration(milliseconds: 320),
                                  curve: Curves.easeInOutCubic,
                                ),
                                Center(
                                  // [flight] 共享元素一：封面（落点钥匙挂这里）。
                                  child: LiteFlightFade(
                                    // [lyrics] 展开歌词时封面缩到 75% 垫底
                                    // （磨砂玻璃盖上来，见下方中部三明治）。
                                    //
                                    // 缩放用 FittedBox（scaleDown，比例恰为
                                    // t）；封面 dimension 不随动画改——它参与
                                    // cacheWidth 解码键，逐帧改值会反复解码。
                                    child: TweenAnimationBuilder<double>(
                                      tween: Tween<double>(
                                        end: lyricsExpanded ? .75 : 1,
                                      ),
                                      duration: const Duration(
                                        milliseconds: 320,
                                      ),
                                      curve: Curves.easeInOutCubic,
                                      builder:
                                          (
                                            BuildContext context,
                                            double t,
                                            Widget? cover,
                                          ) {
                                            final double visual = coverSize * t;
                                            return SizedBox(
                                              width: visual,
                                              height: visual,
                                              child: Center(
                                                child: FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  child: cover!,
                                                ),
                                              ),
                                            );
                                          },
                                      child: GestureDetector(
                                        key: _coverKey,
                                        // [cover] 长按封面弹出「保存封面」。
                                        onLongPress: () =>
                                            _openCoverSaveSheet(song),
                                        child: LiteCover(
                                          key: widget.flightKeys?.cover,
                                          cover: song.cover,
                                          artCache: controller.artCache,
                                          glyph: LiteGlyph.album,
                                          dimension: coverSize,
                                          // [cover] 详情页要原图：播放时已预热
                                          // 进缓存目录，命中就不再下载。
                                          source: LiteCoverSource.original,
                                          // [cover] 上屏文件记录（保存封面用）：
                                          // onPath 契约——只赋值，不 setState。
                                          onPath: (String cover, String? path) {
                                            _displayedCover = cover;
                                            _displayedCoverPath = path;
                                          },
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                // [lyrics] 封面与歌词块间距：展开时收拢为 0，
                                // 让封面正中不受扰动；收起时为原值（与封面
                                // 避让上限共用同一 lyricGap 取值）。
                                AnimatedContainer(
                                  height: lyricsExpanded ? 0 : lyricGap,
                                  duration: const Duration(milliseconds: 320),
                                  curve: Curves.easeInOutCubic,
                                ),
                                // [center] 收起态歌词块在封面与进度条之间的
                                // 剩余空间里垂直居中：上下两个 Spacer 平分
                                // 空隙。展开态摘要让位（玻璃+面板接管）。
                                const Spacer(),
                                if (lyricsExpanded)
                                  const SizedBox.shrink()
                                else
                                  // [lyrics] 摘要槽恒定占住两行高度（原文 +
                                  // 翻译/下一行预览）：歌词异步加载完成前就
                                  // 预留到位，列的内在高度不再随加载变化——
                                  // 小屏上摘要晚出现时不会把底部控件挤出
                                  // SliverFillRemaining 视口。内容垂直居中，
                                  // 单行态（暂无歌词/加载中）也落在同一中心。
                                  SizedBox(
                                    height: _LyricSummary.kExtent,
                                    width: double.infinity,
                                    child: Center(
                                      child: _LyricSummary(
                                        controller: controller,
                                        state: state,
                                        available: showLyrics,
                                        palette: palette,
                                      ),
                                    ),
                                  ),
                                const Spacer(),
                              ],
                            ),
                            // [lyrics] 磨砂玻璃：模糊/着色参数与底栏、
                            // 播放条面板（LiteFrostedPanel 默认值）一致，
                            // 强度随展开/收起在同一条插值曲线上过渡。
                            // 向外溢 16px 保证缩小后的封面完整落在玻璃
                            // 内；IgnorePointer 让事件穿透到底层。
                            if (showLyrics && state.lyrics.isNotEmpty)
                              Positioned(
                                top: -16,
                                bottom: -16,
                                left: -16,
                                right: -16,
                                child: IgnorePointer(
                                  child: TweenAnimationBuilder<double>(
                                    tween: Tween<double>(
                                      end: lyricsExpanded ? 1 : 0,
                                    ),
                                    duration: const Duration(milliseconds: 320),
                                    curve: Curves.easeInOutCubic,
                                    builder:
                                        (
                                          BuildContext context,
                                          double f,
                                          Widget? _,
                                        ) => f <= 0
                                        ? const SizedBox.shrink()
                                        // 模糊与着色拆层：BackdropFilter 不能
                                        // 包进 ShaderMask（saveLayer 内只能采
                                        // 到层内内容，模糊会消失）——模糊走
                                        // LiteFrostedBlur（sigma 随 f），着色
                                        // 单独包 ShaderMask 渐隐边缘。
                                        : Stack(
                                            fit: StackFit.expand,
                                            children: <Widget>[
                                              LiteFrostedBlur(blur: 26 * f),
                                              ShaderMask(
                                                shaderCallback: (Rect bounds) =>
                                                    const LinearGradient(
                                                      begin:
                                                          Alignment.topCenter,
                                                      end: Alignment
                                                          .bottomCenter,
                                                      colors: <Color>[
                                                        Colors.transparent,
                                                        Colors.white,
                                                        Colors.white,
                                                        Colors.transparent,
                                                      ],
                                                      stops: <double>[
                                                        0,
                                                        .12,
                                                        .88,
                                                        1,
                                                      ],
                                                    ).createShader(bounds),
                                                blendMode: BlendMode.dstIn,
                                                child: LiteFrostedTint(
                                                  tintTop: .3 * f,
                                                  tintBottom: .52 * f,
                                                  // 模式背景色垫底：深色掺黑、亮色掺白。
                                                  backdropAlpha: .9 * f,
                                                ),
                                              ),
                                            ],
                                          ),
                                  ),
                                ),
                              ),
                            // [lyrics] 歌词面板：玻璃之上、只占中部区域
                            // ——标题/进度条/工具栏在区域外，照常可点。
                            if (lyricsExpanded)
                              Positioned.fill(
                                child: _LyricPane(
                                  controller: controller,
                                  palette: palette,
                                  seekTarget: seekTarget,
                                ),
                              ),
                          ],
                        ),
                      ),
                      // [lyrics] 播放控制区打包（键供帧后实测固定开销）；
                      // stretch 与拆散版布局逐像素一致。
                      Column(
                        key: _controlsKey,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          if (isCurrent) ...[
                            _SeekControl(
                              controller: controller,
                              state: state,
                              seekTarget: seekTarget,
                            ),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                _RoundAction(
                                  glyph: LiteGlyph.previous,
                                  onTap: controller.previous,
                                ),
                                const SizedBox(width: 24),
                                // 加载中/未知态与播放条主键同款：∞ 加载标识、
                                // 不可点（判定对齐 LitePlayerBar 的加载类状态：
                                // buffering 或 playerStatus 正在准备）。
                                _RoundAction(
                                  glyph: state.playing
                                      ? LiteGlyph.pause
                                      : LiteGlyph.play,
                                  primary: true,
                                  loading:
                                      state.buffering ||
                                      state.playerStatus.startsWith('正在准备'),
                                  onTap:
                                      state.buffering ||
                                          state.playerStatus.startsWith('正在准备')
                                      ? null
                                      : widget.onTogglePlay ??
                                            controller.togglePlay,
                                ),
                                const SizedBox(width: 24),
                                _RoundAction(
                                  glyph: LiteGlyph.next,
                                  onTap: controller.next,
                                ),
                              ],
                            ),
                          ] else ...<Widget>[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                const _RoundAction(
                                  glyph: LiteGlyph.previous,
                                  onTap: null,
                                ),
                                const SizedBox(width: 24),
                                _RoundAction(
                                  glyph: LiteGlyph.play,
                                  primary: true,
                                  onTap: () => controller.openSong(song),
                                ),
                                const SizedBox(width: 24),
                                const _RoundAction(
                                  glyph: LiteGlyph.next,
                                  onTap: null,
                                ),
                              ],
                            ),
                          ],
                          if (isCurrent && state.playbackError.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                state.playbackError,
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: palette.muted,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                        ],
                      ),
                      SizedBox(
                        height: (constraints.maxHeight * .018).clamp(
                          12.0,
                          22.0,
                        ),
                      ),
                      _PlayerToolbar(
                        onOpenQueue: widget.onOpenQueue,
                        queueMode: state.queueMode,
                        // 底部品牌位改为当前音频流信息（2s 轮询链路真值）；
                        // 无音频链路时回落 RHINE。
                        streamInfo: widget.audioLink?.streamInfo,
                        onOpenLoopMode: () =>
                            _chooseQueueMode(context, controller),
                        onOpenComments: widget.onOpenComments == null
                            ? null
                            : () => widget.onOpenComments!(song),
                        onOpenAudioSettings: widget.onOpenAudioSettings,
                        // [lyrics] 当前曲且有歌词才可切换展开；无歌词/非当前
                        // 曲不响应。
                        onOpenLyrics: showLyrics && state.lyrics.isNotEmpty
                            ? _toggleLyrics
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

/// 参考图封面下方的双行歌词摘要。
///
/// 第一行是当前句；第二行优先取该句翻译，没有翻译时取下一句原文。
/// 活动行只订阅 `lyricLineIndex` 窄通道，播放进度 tick 不会重建整页。
class _LyricSummary extends StatelessWidget {
  const _LyricSummary({
    required this.controller,
    required this.state,
    required this.available,
    required this.palette,
  });

  /// 摘要槽恒定高度：两行（原文 18·1.25 + 间距 7 + 次行 13·1.25）≈46px，
  /// 取 48 留微余量。加载前就占位，列内在高度不随加载变化。
  static const double kExtent = 48;

  final BasicController controller;
  final BasicViewState state;
  final bool available;
  final LitePalette palette;

  @override
  Widget build(BuildContext context) {
    if (!available) {
      return const Text('', key: ValueKey<String>('lite-lyric-message'));
    }
    if (state.lyrics.isEmpty) {
      return Text(
        state.lyricMessage.isEmpty ? '暂无歌词' : state.lyricMessage,
        key: const ValueKey<String>('lite-lyric-message'),
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: palette.muted, fontSize: 13),
      );
    }
    return ValueListenableBuilder<int>(
      valueListenable: controller.lyricLineIndex,
      builder: (BuildContext context, int activeLine, _) {
        final List<BasicLyricLine> lines = state.lyrics;
        final int resolved = activeLine >= 0 && activeLine < lines.length
            ? activeLine
            : (state.lyricIndex >= 0 && state.lyricIndex < lines.length
                  ? state.lyricIndex
                  : 0);
        final BasicLyricLine current = lines[resolved];
        final BasicLyricLine? next = resolved + 1 < lines.length
            ? lines[resolved + 1]
            : null;
        final String translation = current.translation.trim().isNotEmpty
            ? current.translation
            : (next?.text ?? '');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Text(
              current.text,
              key: const ValueKey<String>('lite-lyric-primary'),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: palette.ink,
                fontSize: 18,
                fontWeight: FontWeight.w600,
                height: 1.25,
              ),
            ),
            if (translation.isNotEmpty) ...<Widget>[
              const SizedBox(height: 7),
              Text(
                translation,
                key: const ValueKey<String>('lite-lyric-secondary'),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 13,
                  height: 1.25,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// [lyrics] 展开态歌词面板：整份歌词可滚动、点行跳转播放、6 秒无操作
/// 自动回中当前行。
///
/// 挂在详情页中部 Stack 的 Positioned.fill 上——盖在缩小+模糊后的封面
/// 之上，占据封面顶到进度条之间的全部空间（Stack 的内在尺寸只算非
/// positioned 子树，懒加载视口不会牵连 SliverFillRemaining 的内在查询）。
///
/// - 焦点行与缩小态摘要同一真值（窄通道 → 发布态 → 第 1 行），不自建
///   行号语义；回中按行高直接换算偏移（懒加载视口里远处行未挂载也能
///   跟随），单行歌词（不具备滚动条件）自然停在第 1 行；
/// - 用户拖拽（dragDetails 非空）即上 6 秒保持锁：期间活动行变化不跟随，
///   锁满自动回中当前行；外部 seek（位置突变 >1.5s）提前解除锁并回中；
/// - 打开面板与活动行切换（未锁时）都平滑回中。
class _LyricPane extends StatefulWidget {
  const _LyricPane({
    required this.controller,
    required this.palette,
    required this.seekTarget,
  });

  final BasicController controller;
  final LitePalette palette;

  /// 详情页共享的 seek 目标：点行跳转写入，进度条在 native 追上前保持目标。
  final ValueNotifier<_SeekTarget?> seekTarget;

  @override
  State<_LyricPane> createState() => _LyricPaneState();
}

class _LyricPaneState extends State<_LyricPane> {
  /// 行高（含上下呼吸位）：与 ListView.itemExtent 锁同，行框稳定。有翻译
  /// 的曲目行高含翻译行；无翻译的曲目收紧行高，不给翻译行留高度。
  /// 展开态行间距减半：72/56 的呼吸位压缩到 56/40（内容高不变）。
  static const double _kLineExtent = 56;

  static const double _kLineExtentPlain = 40;

  /// 首尾垫行数：上下各垫 2 行空白，让第 1 行/最后一行也能滚到视口正中，
  /// 不被顶部/底部渐变遮罩切虚。
  static const int _kEdgePadLines = 2;

  /// 用户滚动后的保持窗口：期间不跟随活动行，超时回中当前行。
  static const Duration _idleReturn = Duration(seconds: 6);

  static const Duration _followDuration = Duration(milliseconds: 380);

  /// 跳转判定阈值：进度窄通道 tick 是 100ms 一拍，位置突变超过它即视为
  /// 外部 seek（进度条/上一首/下一首等）——展开态必须立刻解除保持锁并
  /// 回中焦点行（与缩小态摘要显示的行保持一致）。
  static const double _kSeekJumpMs = 1500;

  final ScrollController _scroll = ScrollController();

  /// 用户交互后的保持锁：true = 活动行变化不自动回中（外部 seek 会解除）。
  bool _userHold = false;

  Timer? _idleTimer;

  /// 上一次窄通道进度（跳转检测基准）。
  double _lastPositionMs = 0;

  /// 当前焦点行：与缩小态摘要同一真值、同一解析——窄通道优先，未同步过
  /// 回退发布态，两者都无效落到第 1 行。面板不自建行号语义。
  int get _focusIndex {
    final List<BasicLyricLine> lines = widget.controller.state.lyrics;
    final int narrow = widget.controller.lyricLineIndex.value;
    if (narrow >= 0 && narrow < lines.length) {
      return narrow;
    }
    final int published = widget.controller.state.lyricIndex;
    if (published >= 0 && published < lines.length) {
      return published;
    }
    return 0;
  }

  /// 当前歌词的有效行高：整份歌词里有任意一行带翻译即用完整行高，否则
  /// 收紧（回中换算与 itemExtent 必须同源）。
  double get _lineExtent =>
      widget.controller.state.lyrics.any(
        (BasicLyricLine line) => line.translation.trim().isNotEmpty,
      )
      ? _kLineExtent
      : _kLineExtentPlain;

  @override
  void initState() {
    super.initState();
    widget.controller.lyricLineIndex.addListener(_onActiveLineChanged);
    widget.controller.playbackPosition.addListener(_onPositionChanged);
    _lastPositionMs = widget.controller.playbackPosition.value.positionMs;
    // 面板挂载（展开）后把当前行平滑移到正中：收起态摘要只显示两行，
    // 展开时其余行淡入、当前行从摘要位置平移到面板中央。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _centerOn(_focusIndex);
      }
    });
  }

  @override
  void didUpdateWidget(_LyricPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.lyricLineIndex.removeListener(_onActiveLineChanged);
      widget.controller.lyricLineIndex.addListener(_onActiveLineChanged);
      oldWidget.controller.playbackPosition.removeListener(_onPositionChanged);
      widget.controller.playbackPosition.addListener(_onPositionChanged);
      _lastPositionMs = widget.controller.playbackPosition.value.positionMs;
    }
  }

  @override
  void dispose() {
    widget.controller.lyricLineIndex.removeListener(_onActiveLineChanged);
    widget.controller.playbackPosition.removeListener(_onPositionChanged);
    _idleTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// 外部 seek（进度条拖动/上下一首）：位置突变即解除保持锁并回中焦点行，
  /// 让展开态与缩小态摘要在跳转后始终指向同一句。正常播放 tick（100ms）
  /// 不会误判。
  void _onPositionChanged() {
    if (!mounted) {
      return;
    }
    final double positionMs =
        widget.controller.playbackPosition.value.positionMs;
    final double delta = (positionMs - _lastPositionMs).abs();
    _lastPositionMs = positionMs;
    if (delta <= _kSeekJumpMs) {
      return;
    }
    if (_userHold) {
      _idleTimer?.cancel();
      _userHold = false;
    }
    _centerOn(_focusIndex);
  }

  void _onActiveLineChanged() {
    if (!mounted) {
      return;
    }
    setState(() {}); // 高亮行刷新。
    if (!_userHold) {
      _centerOn(_focusIndex);
    }
  }

  /// 把第 [index] 行滚到视口正中：偏移量按行高直接换算（index * 行高 -
  /// (视口高 - 行高)/2，夹取到滚动边界），不依赖目标行的 GlobalKey——
  /// 懒加载视口里远处行可能未挂载，ensureVisible 拿不到 context 会静默
  /// 失败（跳转后歌词不跟随的主因）；偏移换算对未挂载行同样成立，
  /// 第 1 行/最后一行/单行歌词由夹取自然停边界。
  void _centerOn(int index) {
    if (!_scroll.hasClients) {
      return;
    }
    final double viewport = _scroll.position.viewportDimension;
    if (viewport <= 0) {
      return;
    }
    final double extent = _lineExtent;
    // 列表前面垫了 _kEdgePadLines 行空白，歌词行 i 的实际位置要加上垫行数。
    final double target =
        ((index + _kEdgePadLines) * extent - (viewport - extent) / 2).clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        );
    _scroll.animateTo(
      target,
      duration: _followDuration,
      curve: Curves.easeOutCubic,
    );
  }

  /// 用户交互（拖拽）后的 6 秒保持锁，超时回中当前行。外部 seek（位置
  /// 突变）会提前解除锁。
  void _hold() {
    _userHold = true;
    _idleTimer?.cancel();
    _idleTimer = Timer(_idleReturn, () {
      if (!mounted) {
        return;
      }
      setState(() => _userHold = false);
      _centerOn(_focusIndex);
    });
  }

  bool _onScrollNotification(ScrollNotification notification) {
    // 只认手指拖拽（dragDetails 非空）：程序化滚动不重置保持锁。
    if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      _hold();
    }
    return false;
  }

  /// 点行：seek 到该行起始位置并确保播放（暂停中先恢复），行本身立即居中。
  void _openLine(int index) {
    final List<BasicLyricLine> lines = widget.controller.state.lyrics;
    if (index < 0 || index >= lines.length) {
      return;
    }
    final BasicController controller = widget.controller;
    // 时长优先取播放进度的窄通道（native 实报），未同步过回退发布态。
    final ({double positionMs, double durationMs}) fresh =
        controller.playbackPosition.value;
    final double durationMs = fresh.durationMs > 0
        ? fresh.durationMs
        : controller.state.durationMs;
    if (durationMs > 0) {
      final double fraction = (lines[index].startMs / durationMs)
          .clamp(0.0, 1.0)
          .toDouble();
      // 目标写入共享通知器：缓冲期回报（0/旧位置）不结算，进度条保持
      // 目标值直到 native 追上，不再先跳回原位。
      widget.seekTarget.value = _SeekTarget(
        lines[index].startMs,
        durationMs,
        DateTime.now(),
      );
      unawaited(controller.seekToFraction(fraction));
      // 「跳转到对应位置播放」：暂停中先恢复播放。
      if (!controller.state.playing) {
        unawaited(controller.togglePlay());
      }
    }
    _centerOn(index);
  }

  @override
  Widget build(BuildContext context) {
    final List<BasicLyricLine> lines = widget.controller.state.lyrics;
    final LitePalette palette = widget.palette;
    // 挂载渐入：展开瞬间整块歌词淡入（收起方向直接还原为摘要）。
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      builder: (BuildContext context, double t, Widget? child) =>
          Opacity(opacity: t, child: child),
      child: Stack(
        children: <Widget>[
          NotificationListener<ScrollNotification>(
            onNotification: _onScrollNotification,
            child: ListView.builder(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(
                parent: LiteScrollPhysics(),
              ),
              itemExtent: _lineExtent,
              itemCount: lines.length + _kEdgePadLines * 2,
              itemBuilder: (BuildContext context, int index) {
                final int lineIndex = index - _kEdgePadLines;
                if (lineIndex < 0 || lineIndex >= lines.length) {
                  // 首尾垫行：只占行框高度，把边界行从渐变遮罩下让出来。
                  return const SizedBox.shrink();
                }
                final BasicLyricLine line = lines[lineIndex];
                final bool active = lineIndex == _focusIndex;
                return GestureDetector(
                  // deferToChild：只在文字渲染范围内命中，行内空白不触发跳转。
                  behavior: HitTestBehavior.deferToChild,
                  onTap: () => _openLine(lineIndex),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Text(
                        line.text,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: active ? palette.ink : palette.muted,
                          fontSize: active ? 18 : 15,
                          fontWeight: active
                              ? FontWeight.w600
                              : FontWeight.w400,
                          height: 1.25,
                        ),
                      ),
                      if (line.translation.trim().isNotEmpty) ...<Widget>[
                        const SizedBox(height: 3),
                        Text(
                          line.translation,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          // 焦点行的翻译与原文同强调（ink）：非焦点行保持弱化。
                          style: TextStyle(
                            color: active ? palette.ink : palette.muted,
                            fontSize: 12,
                            height: 1.2,
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
          // [lyrics] 顶/底渐隐遮罩：颜色与顶栏、底部控件背景一致（页面
          // 底色 paper），歌词行在滚动边界被切割时有柔和过渡；不拦截点击，
          // 点行手势照常穿透到列表。
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      palette.paper,
                      palette.paper.withValues(alpha: 0),
                    ],
                  ),
                ),
                child: const SizedBox(height: 64, width: double.infinity),
              ),
            ),
          ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: <Color>[
                      palette.paper,
                      palette.paper.withValues(alpha: 0),
                    ],
                  ),
                ),
                child: const SizedBox(height: 64, width: double.infinity),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// seek 目标记录：目标位置/时长/发起时刻。详情页内的 seek 入口（拖动条
/// 提交、点歌词行）写入共享通知器，展示层（[_SeekControl]）在 native 回报
/// 追上目标之前保持显示目标，缓冲期回报（0/旧位置）不参与结算。
class _SeekTarget {
  const _SeekTarget(this.positionMs, this.durationMs, this.at);

  final double positionMs;
  final double durationMs;
  final DateTime at;
}

class _SeekControl extends StatefulWidget {
  const _SeekControl({
    required this.controller,
    required this.state,
    required this.seekTarget,
  });

  final BasicController controller;
  final BasicViewState state;

  /// 详情页共享的 seek 目标（与歌词面板跳转同一份真值）。
  final ValueNotifier<_SeekTarget?> seekTarget;

  @override
  State<_SeekControl> createState() => _SeekControlState();
}

class _SeekControlState extends State<_SeekControl> {
  double? _drag;

  /// 最近一次有效位置比例：buffering/时长未知时进度条不再强制归 0，
  /// 保持原位（旧实现 `canSeek ? … : 0` 是跳回 0 的直接原因）。
  double _lastFraction = 0;

  /// 落点判定容差（ms）：回报位置落在目标 ± 容差内才算 native 已追上；
  /// 只设下限会让向后跳转时的 seek 前旧位置（远高于目标）误判结算，
  /// 进度先跳回原位再落到目标。目标有效期兜底超时，防 seek 失败后
  /// 目标值永久挂住。
  static const double _kCatchUpMs = 600;
  static const Duration _kPendingTimeout = Duration(seconds: 4);

  @override
  void didUpdateWidget(_SeekControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.state.playingTrack?.id != oldWidget.state.playingTrack?.id) {
      // 换曲：目标与历史位置都失效，回到新曲的真实回报。
      widget.seekTarget.value = null;
      _lastFraction = 0;
    }
  }

  /// 目标是否已失效：缓冲期一律不结算（此时回报的 0/旧位置不可信，参与
  /// 判定会让进度先跳回原位再落到目标）；缓冲结束后按「落点贴近目标
  /// （±600ms）/ 时长变更 / 超时」结算。
  bool _targetSettled(
    _SeekTarget target,
    double positionMs,
    double durationMs,
    bool buffering,
  ) {
    if (buffering) {
      return DateTime.now().difference(target.at) > _kPendingTimeout;
    }
    if (durationMs > 0 && (target.durationMs - durationMs).abs() > 800) {
      return true;
    }
    if (positionMs > 0 &&
        (positionMs - target.positionMs).abs() <= _kCatchUpMs) {
      return true;
    }
    return DateTime.now().difference(target.at) > _kPendingTimeout;
  }

  @override
  Widget build(BuildContext context) {
    final BasicViewState state = widget.state;
    final bool buffering = state.buffering;
    // [perf] 进度只听窄通道（playbackPosition）：播放 tick 不再重建整个详情页，
    // 拖动条自己每 100ms 刷新一次。窄通道尚未同步过时回退发布态（测试假控制器）。
    return ValueListenableBuilder<({double positionMs, double durationMs})>(
      valueListenable: widget.controller.playbackPosition,
      builder: (context, progress, _) {
        final bool fresh = progress.durationMs > 0;
        final double durationMs = fresh
            ? progress.durationMs
            : state.durationMs;
        final double positionMs = fresh
            ? progress.positionMs
            : state.positionMs;
        final bool canSeek = durationMs > 0 && !buffering;
        final double fraction = durationMs > 0
            ? (positionMs / durationMs).clamp(0.0, 1.0)
            : 0.0;
        if (canSeek) {
          _lastFraction = fraction;
        } else if (_drag != null) {
          // 拖动中条子被禁用（外部触发 buffering）：拖动值已失去意义。
          _drag = null;
        }
        // 展示值：拖动 > 未结算的 seek 目标 > 最近有效位置 > 实时回报。
        final _SeekTarget? target = widget.seekTarget.value;
        final bool settled =
            target != null &&
            _targetSettled(target, positionMs, durationMs, buffering);
        if (target != null && settled) {
          widget.seekTarget.value = null;
        }
        final bool pending = target != null && !settled && durationMs > 0;
        final double display = _drag != null
            ? _drag!
            : pending
            ? (target.positionMs / durationMs).clamp(0.0, 1.0)
            : canSeek
            ? fraction
            : _lastFraction;
        // 左侧时间标签跟随展示值（与进度条同一真值，不同步跳回 0:00）。
        final double displayMs = durationMs > 0
            ? display * durationMs
            : positionMs;
        return Column(
          children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: LitePalette.amber,
                inactiveTrackColor: LitePalette.of(context).line,
                thumbColor: LitePalette.of(context).ink,
                trackHeight: 2,
                trackShape: const RectangularSliderTrackShape(),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 3),
                overlayShape: SliderComponentShape.noOverlay,
                tickMarkShape: SliderTickMarkShape.noTickMark,
              ),
              child: SizedBox(
                height: 28,
                child: Slider(
                  value: display,
                  onChanged: canSeek
                      ? (value) => setState(() => _drag = value)
                      : null,
                  onChangeEnd: canSeek
                      ? (value) {
                          setState(() => _drag = null);
                          // 目标写入共享通知器：缓冲期回报不结算，进度条
                          // 一直保持目标值直到 native 追上。
                          widget.seekTarget.value = _SeekTarget(
                            value * durationMs,
                            durationMs,
                            DateTime.now(),
                          );
                          widget.controller.seekToFraction(value);
                        }
                      : null,
                  semanticFormatterCallback: (value) =>
                      _timeLabel(value * durationMs),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _timeLabel(displayMs),
                  style: TextStyle(
                    color: LitePalette.of(context).muted,
                    fontSize: 11,
                  ),
                ),
                Text(
                  _timeLabel(durationMs),
                  style: TextStyle(
                    color: LitePalette.of(context).muted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  static String _timeLabel(double milliseconds) {
    final int seconds = milliseconds.isFinite && milliseconds > 0
        ? milliseconds ~/ 1000
        : 0;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }
}

/// 循环模式弹窗：与队列页顶部模式签、实际播放顺序同一真值——读
/// [BasicViewState.queueMode] 高亮当前项，选择经 [BasicController.setQueueMode]
/// 落到 MusicPlayer.mode（navigate() 按它决定下一首），队列页签选中态随
/// 控制器通知自动同步。
Future<void> _chooseQueueMode(
  BuildContext context,
  BasicController controller,
) async {
  final String? selected = await showLiteDialog<String>(
    context: context,
    title: '循环模式',
    child: ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, _) {
        final String current = controller.state.queueMode;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (final MapEntry<String, String> entry
                in LiteQueuePage._modes.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: LiteChoiceBox(
                  label: entry.value,
                  selected: entry.key == current,
                  onTap: () => Navigator.pop(context, entry.key),
                ),
              ),
          ],
        );
      },
    ),
    actions: const <LiteDialogAction<String>>[
      LiteDialogAction<String>('取消', ''),
    ],
  );
  if (selected == null || selected.isEmpty) return;
  controller.setQueueMode(selected);
}

// [queue] 对应 Full `portrait_pages_queue.dart`。
class LiteQueuePage extends StatefulWidget {
  const LiteQueuePage({super.key, required this.controller});

  final BasicController controller;

  static const Map<String, String> _modes = {
    'off': '顺序播放',
    'all': '列表循环',
    'one': '单曲循环',
    'shuffle': '随机播放',
  };

  @override
  State<LiteQueuePage> createState() => _LiteQueuePageState();
}

class _LiteQueuePageState extends State<LiteQueuePage> {
  // [queue] 行高与 [LiteMediaRow] 的 minHeight 锁同（列表用 itemExtent 强制），
  // 保证「按行定位」的偏移换算精确。
  static const double _kRowExtent = 58;

  /// 打开队列页即定位到当前播放曲目（对应 Full 的「从当前行推算滚动位置、
  /// 当前行落在内容区顶部」）：留 80px 余量让上一行的尾巴可见；无当前项
  /// （-1）从顶部开始。播放中途切歌不跟随——只在打开时定位。
  late final ScrollController _scroll;

  // ---- [reorder] 长按拖拽重排（自实现：让位与落位全程跟手）----
  //
  // 不用 ReorderableListView：它的让位判定是「副本端缘越过相邻行中心」（约
  // 半行位移才开始让位），松手落位是「副本原地淡出 + 行瞬切」，都不跟手。
  // 这里改为：长按拾起后以**手指所在行**实时让位（零额外位移）；松手时
  // 副本从手指位置平滑滑回落点行，到位后再提交 moveQueueItem——提交后的
  // 布局位置与让位时的视觉位置完全一致（其它行零回弹），真身无缝接管。

  /// 被拖行 index；拖拽动画期间保持到提交（整行 Visibility 隐藏但 element
  /// 保留——LiteCover 不卸载、封面不重载；其它行让位不回弹）。
  int? _dragFrom;

  /// 让位落点行 = **副本行框**所在行（不是手指位置）：副本跟手指、洞跟
  /// 副本，两者永远对齐——松手时副本已在洞内，提交即落位、零位移。
  int? _gapIndex;

  /// 拖拽中的手指全局位置（自动滚动基准）。
  Offset? _dragPointer;

  /// 指针相对副本行框的纵向锚点 = SDK 的 dragStartPoint：由自定义
  /// [LongPressDraggable.dragAnchorStrategy] 在拖起瞬间记录（SDK 以「指针
  /// 按下点」调用它定位副本）。判定用同一锚点 → 与副本永远同位，不依赖
  /// update 事件的批次语义（首个 update 的 global/delta 语义随 SDK 批次
  /// 派发方式变化，不可作为锚定依据——实测按下后拖动时它携带的是当前
  /// 指针位置 + 累计 pending delta）。
  Offset? _dragAnchor;

  /// 真身行渲染快照：feedback 与落位显示「所见即所得」的一张纹理——
  /// 新建 LiteCover 即使缓存命中也要至少一帧占位块（解析是异步的），
  /// 那一帧就是拖起/落位时的封面闪烁；快照零加载。
  ui.Image? _dragSnapshot;

  /// 每行的 RepaintBoundary key（按歌曲身份稳定，供快照捕获）。
  final Map<String, GlobalKey> _rowBoundaryKeys = <String, GlobalKey>{};

  /// 拖到视口边缘时持续滚动（速度 ∝ 越界深度）。
  Timer? _autoScrollTimer;
  double _autoScrollSpeed = 0;

  /// 列表视口盒（行 index 换算 / 落点定位）。
  final GlobalKey _listKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    final int index = widget.controller.state.queueIndex;
    final double offset = index > 0 ? index * _kRowExtent - 80.0 : 0.0;
    _scroll = ScrollController(initialScrollOffset: offset > 0 ? offset : 0.0);
  }

  @override
  void dispose() {
    _autoScrollTimer?.cancel();
    _dragSnapshot?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _releaseSnapshot() {
    _dragSnapshot?.dispose();
    _dragSnapshot = null;
  }

  /// 捕获被拖行渲染快照（异步：下一帧起 feedback 用纹理显示）。
  void _captureSnapshot(String trackId) {
    final BuildContext? ctx = _rowBoundaryKeys[trackId]?.currentContext;
    final RenderRepaintBoundary? boundary =
        ctx?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null || !boundary.hasSize) {
      return;
    }
    final double dpr = MediaQuery.devicePixelRatioOf(context);
    boundary
        .toImage(pixelRatio: dpr)
        .then<void>((ui.Image image) {
          if (!mounted) {
            image.dispose();
            return;
          }
          setState(() {
            _releaseSnapshot();
            _dragSnapshot = image;
          });
        })
        .catchError((Object _) {});
  }

  /// 长按拾起：隐藏被拖行（Visibility 保留 element）并捕获快照。
  /// 锚点已由 dragAnchorStrategy 在本回调之前记录（SDK 先算锚定再回调）。
  void _beginDrag(int index, SirenSong track) {
    setState(() {
      _dragFrom = index;
      _gapIndex = index;
      _releaseSnapshot();
    });
    _captureSnapshot(track.id);
  }

  /// 拖拽中：副本行框所在行即时让位（零阈值），并在视口边缘持续滚动。
  void _dragUpdate(DragUpdateDetails details) {
    _dragPointer = details.globalPosition;
    final int index = _rowIndexAt(details.globalPosition);
    if (index != _gapIndex) {
      setState(() => _gapIndex = index);
    }
    _updateAutoScroll(details.globalPosition);
  }

  /// 松手：副本与「洞」已对齐（判定走副本行框），feedback 移除与真身
  /// 恢复在同帧同位置发生——直接提交，零位移零闪烁。
  void _finishDrag(Offset _) {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    if (_dragFrom == null) {
      return; // onDragEnd 与 onDraggableCanceled 双到时幂等。
    }
    final int? from = _dragFrom;
    final int? to = _gapIndex;
    if (from != null && to != null && from != to) {
      widget.controller.moveQueueItem(from, to);
    }
    setState(() {
      _dragFrom = null;
      _gapIndex = null;
      _dragAnchor = null;
      _releaseSnapshot();
    });
  }

  /// 副本行框中心所在的行 index（越界收拢到首尾行）。用中心而非上缘：
  /// 指针累计恰好整行时浮点边界不至于掉进相邻行。副本行框 top = 指针
  /// y − 锚点（锚点见 [_dragAnchor]，与 SDK 副本同款换算）。
  int _rowIndexAt(Offset pointer) {
    final RenderBox? box =
        _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || _dragFrom == null) {
      return _gapIndex ?? _dragFrom ?? 0;
    }
    // 副本 top（全局）→ 视口局部必须走完整逆变换（globalToLocal）：显示
    // 缩放 ≠100% 时，「两全局原点相减」得到的是**缩放单位**的距离，与
    // scroll.offset（局部单位）混算会把判定行系统性压低——设备 125% 缩放
    // 下中段拖动偏 1~2 行的来源。
    final double localTop = box
        .globalToLocal(Offset(0, pointer.dy - (_dragAnchor?.dy ?? 0.0)))
        .dy;
    final int count = widget.controller.state.queue.length;
    final int index =
        ((localTop + _kRowExtent / 2 + _scroll.offset) / _kRowExtent).floor();
    return index.clamp(0, count - 1);
  }

  /// 视口边缘自动滚动：进入上下 80px 缓冲带后按越界深度线性加速。
  void _updateAutoScroll(Offset global) {
    final RenderBox? box =
        _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      return;
    }
    final double localY = box.globalToLocal(global).dy;
    const double edge = 80;
    double speed = 0;
    if (localY < edge) {
      speed = -(edge - localY) * 4;
    } else if (localY > box.size.height - edge) {
      speed = (localY - (box.size.height - edge)) * 4;
    }
    if (speed == 0) {
      _autoScrollTimer?.cancel();
      _autoScrollTimer = null;
      return;
    }
    _autoScrollSpeed = speed;
    _autoScrollTimer ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      final double max = _scroll.position.maxScrollExtent;
      final double target = (_scroll.offset + _autoScrollSpeed * 0.016).clamp(
        0.0,
        math.max(0.0, max),
      );
      if (target != _scroll.offset) {
        _scroll.jumpTo(target);
        final Offset? pointer = _dragPointer;
        if (pointer != null) {
          // 滚动改变行与副本的相对位置：重算让位落点。
          final int index = _rowIndexAt(pointer);
          if (index != _gapIndex && mounted) {
            setState(() => _gapIndex = index);
          }
        }
      } else {
        _autoScrollTimer?.cancel();
        _autoScrollTimer = null;
      }
    });
  }

  /// 让位位移：落点在下方时，被拖行与落点之间的行上移一格；反之同理。
  double _rowShift(int index) {
    final int? dragging = _dragFrom;
    final int? gap = _gapIndex;
    if (dragging == null ||
        gap == null ||
        index == dragging ||
        dragging == gap) {
      return 0;
    }
    if (gap > dragging && index > dragging && index <= gap) {
      return -_kRowExtent;
    }
    if (gap < dragging && index >= gap && index < dragging) {
      return _kRowExtent;
    }
    return 0;
  }

  /// 拖拽浮起副本：真身渲染快照（所见即所得，零加载零闪烁）；
  /// 快照未就绪或捕获失败时回退到行组件（封面瞬显）。
  Widget _rowProxy(BuildContext context, SirenSong track, bool isCurrent) {
    final double width = MediaQuery.of(context).size.width;
    final ui.Image? snapshot = _dragSnapshot;
    final Widget body = snapshot != null
        ? RawImage(
            image: snapshot,
            width: width,
            height: _kRowExtent,
            fit: BoxFit.cover,
          )
        : LiteMediaRow(
            title: track.title,
            subtitle: liteSongSubtitle(track.artist, track.album),
            cover: track.cover,
            artCache: widget.controller.artCache,
            glyph: isCurrent ? LiteGlyph.play : LiteGlyph.music,
            leadingInset: 9,
            highlight: isCurrent,
            coverInstant: true,
            onOpen: () {},
          );
    return RepaintBoundary(
      child: Material(
        color: LitePalette.of(context).paper,
        elevation: 7,
        shadowColor: Colors.black26,
        child: SizedBox(width: width, height: _kRowExtent, child: body),
      ),
    );
  }

  /// 可拖拽的行：长按拾起（child 相对锚定 → 副本出生即在原位、跟手无跳变）。
  /// 被拖行在拖拽期间到落位提交前由 child 内的 Visibility 隐藏——**Visibility
  /// 必须恒定存在于树中、只切换 visible 参数**：把 Visibility 包到 Draggable
  /// 外面会在拖拽启动后的 rebuild 中改变子树类型，Draggable element 被重建、
  /// drag 当场中断。
  Widget _draggableRow(
    BuildContext context,
    int index,
    SirenSong track,
    bool isCurrent,
    Widget row,
  ) {
    return LongPressDraggable<SirenSong>(
      data: track,
      // [reorder] 锚定与判定同源：SDK 以「指针按下点」调用本策略计算副本
      // 的 dragStartPoint，这里顺手记录同一值供 [_rowIndexAt] 使用——判定
      // 行框与跟手副本永远同锚（不依赖 update 事件的批次语义）。
      dragAnchorStrategy:
          (Draggable<Object> draggable, BuildContext ctx, Offset position) {
            final RenderBox box = ctx.findRenderObject()! as RenderBox;
            final Offset anchor = box.globalToLocal(position);
            _dragAnchor = anchor;
            return anchor;
          },
      onDragStarted: () => _beginDrag(index, track),
      onDragUpdate: _dragUpdate,
      onDragEnd: (DraggableDetails details) => _finishDrag(details.offset),
      onDraggableCanceled: (Velocity velocity, Offset offset) =>
          _finishDrag(offset),
      feedback: _rowProxy(context, track, isCurrent),
      child: Visibility(
        visible: index != _dragFrom,
        maintainSize: true,
        maintainState: true,
        maintainAnimation: true,
        child: RepaintBoundary(
          key: _rowBoundaryKeys.putIfAbsent(track.id, () => GlobalKey()),
          child: row,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, child) {
      final BasicController controller = widget.controller;
      final BasicViewState state = controller.state;
      return Column(
        children: [
          LitePageHeading(
            title: '播放队列',
            index: 'QU',
            caption: 'QUEUE / ${state.queue.length.toString().padLeft(2, '0')}',
          ),
          LiteSegmentedTabs(
            items: <LiteTabItem>[
              for (final MapEntry<String, String> entry
                  in LiteQueuePage._modes.entries)
                LiteTabItem(entry.value, entry.key),
            ],
            selected: state.queueMode,
            onSelected: (Object value) =>
                controller.setQueueMode(value as String),
            onDoubleTap: (Object value) => liteScrollToTop(
              _scroll,
              target: 'queue',
              rows: state.queue.length,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: LiteTerminalButton(
                // [queue] 「清空」= 停止当前曲目并清空整条队列（不再保留
                // 正在播放的一首）；空队列时置灰。
                label: '清空',
                onPressed: state.queue.isNotEmpty
                    ? controller.clearQueue
                    : null,
              ),
            ),
          ),
          Expanded(
            child: state.queue.isEmpty
                ? ListView(
                    controller: _scroll,
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: LiteScrollPhysics(),
                    ),
                    children: const <Widget>[
                      SizedBox(
                        height: 240,
                        child: Center(child: Text('播放队列为空')),
                      ),
                    ],
                  )
                : ListView.builder(
                    key: _listKey,
                    controller: _scroll,
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: LiteScrollPhysics(),
                    ),
                    // [queue] 行高锁定：与 _kRowExtent 一致，定位换算精确；
                    // 不用 PageStorage——「每次打开定位到当前曲」优先于
                    // 恢复上次滚动位置。
                    itemExtent: _kRowExtent,
                    // [detail] 全屏详情无底部浮层，只留滚动收尾余量。
                    padding: const EdgeInsets.only(
                      bottom: liteDetailBottomInset,
                    ),
                    itemCount: state.queue.length,
                    itemBuilder: (context, index) {
                      final SirenSong track = state.queue[index];
                      final bool isCurrent = index == state.queueIndex;
                      final Widget row = LiteMediaRow(
                        key: ValueKey<String>('queue-row-${track.id}'),
                        title: track.title,
                        subtitle: liteSongSubtitle(track.artist, track.album),
                        cover: track.cover,
                        artCache: controller.artCache,
                        glyph: isCurrent ? LiteGlyph.play : LiteGlyph.music,
                        // [queue] 封面左侧加 9px 间距（高亮行凸起底色不贴边）。
                        leadingInset: 9,
                        // [queue] 正在播放的曲目高亮（整行底色 + 标题强调）。
                        highlight: isCurrent,
                        onOpen: () => controller.playQueueIndex(index),
                        trailing: InkWell(
                          onTap: isCurrent
                              ? null
                              : () => controller.removeFromQueue(index),
                          child: Padding(
                            padding: const EdgeInsets.all(9),
                            child: LiteIcon(
                              isCurrent ? LiteGlyph.play : LiteGlyph.close,
                              size: 17,
                              color: LitePalette.of(context).muted,
                            ),
                          ),
                        ),
                      );
                      // [reorder] 让位位移用 Transform 直读（无隐式动画
                      // 首帧）：AnimatedSlide 的隐式动画在提交帧会先渲染
                      // begin（旧偏移）再滑向 0 —— Duration.zero 也逃不掉
                      // 那一帧。让位瞬切跟手，落位提交帧同帧归零。
                      // 被拖行的隐藏在 _draggableRow 的 Visibility 内（结构
                      // 稳定），行 key 让封面 element 随歌曲身份跨行复用。
                      return Transform.translate(
                        key: ValueKey<String>('queue-${track.id}'),
                        offset: Offset(0, _rowShift(index)),
                        child: _draggableRow(
                          context,
                          index,
                          track,
                          isCurrent,
                          row,
                        ),
                      );
                    },
                  ),
          ),
        ],
      );
    },
  );
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({
    required this.glyph,
    required this.onTap,
    this.primary = false,
    this.loading = false,
  });

  final LiteGlyph glyph;
  final VoidCallback? onTap;
  final bool primary;

  /// 加载中/未知态：圆形内改画 ∞ 加载标识（与播放条主键同款），不可点。
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Container(
        width: primary ? 58 : 46,
        height: primary ? 58 : 46,
        margin: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: primary ? palette.ink : palette.line,
            width: primary ? 1.2 : .8,
          ),
          color: primary ? palette.surface : Colors.transparent,
        ),
        alignment: Alignment.center,
        child: loading
            ? RepaintBoundary(
                // 与播放条主键（43 槽位 / 线宽 4）同比例缩进 58 圆内。
                child: LiteInfinityLoader(
                  width: 38,
                  strokeWidth: 3.5,
                  color: palette.ink,
                ),
              )
            : LiteIcon(
                glyph,
                size: primary ? 27 : 21,
                color: onTap == null ? palette.muted : palette.ink,
              ),
      ),
    );
  }
}

/// 播放详情最底部五项工具入口：循环模式、评论、高级音频设置、播放队列、
/// 歌词。五项全部接线——歌词在详情页内展开/收起歌词面板（不另开页面）。
class _PlayerToolbar extends StatelessWidget {
  const _PlayerToolbar({
    required this.onOpenQueue,
    required this.queueMode,
    required this.streamInfo,
    this.onOpenLoopMode,
    this.onOpenComments,
    this.onOpenAudioSettings,
    this.onOpenLyrics,
  });

  final VoidCallback? onOpenQueue;
  final VoidCallback? onOpenLoopMode;

  /// 评论入口（已绑定当前曲目；无控制器时为 null，无手势）。
  final VoidCallback? onOpenComments;

  /// 高级音频设置入口。
  final VoidCallback? onOpenAudioSettings;

  /// [lyrics] 歌词展开/收起切换：无歌词或非当前曲时为 null（不响应）。
  final VoidCallback? onOpenLyrics;

  /// 当前播放模式（state.queueMode）：决定循环图标形状与语义标签。
  final String queueMode;

  /// 当前音频流信息（`LiteAudioLink.streamInfo`，2s 轮询链路真值）。
  /// null = 页面没拿到音频链路，底部品牌位回落 `RHINE`。
  final ValueListenable<String>? streamInfo;

  /// 循环模式 → 图标：随当前模式切换，与弹窗、队列页签同一真值。
  /// 图标取自 lucide_icons（包内自带 Lucide 字体，不依赖 MaterialIcons）。
  static const Map<String, IconData> _modeIcons = <String, IconData>{
    'off': LucideIcons.arrowRight,
    'all': LucideIcons.repeat,
    'one': LucideIcons.repeat1,
    'shuffle': LucideIcons.shuffle,
  };

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return Container(
      height: 72,
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.line, width: .7)),
      ),
      child: Column(
        children: <Widget>[
          Expanded(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _ToolbarEntry(
                    key: const ValueKey<String>('lite-toolbar-loop'),
                    icon: _modeIcons[queueMode] ?? LucideIcons.repeat,
                    label:
                        '循环模式：${LiteQueuePage._modes[queueMode] ?? queueMode}',
                    onTap: onOpenLoopMode,
                  ),
                ),
                Expanded(
                  child: _ToolbarEntry(
                    key: const ValueKey<String>('lite-toolbar-comment'),
                    icon: LucideIcons.messageSquare,
                    label: '打开评论页面',
                    onTap: onOpenComments,
                  ),
                ),
                Expanded(
                  child: _ToolbarEntry(
                    key: const ValueKey<String>('lite-toolbar-audio-settings'),
                    icon: LucideIcons.slidersHorizontal,
                    label: '打开高级音频设置',
                    onTap: onOpenAudioSettings,
                  ),
                ),
                Expanded(
                  child: _ToolbarEntry(
                    key: const ValueKey<String>('lite-toolbar-lyrics'),
                    icon: LucideIcons.alignLeft,
                    label: '歌词',
                    onTap: onOpenLyrics,
                  ),
                ),
                Expanded(
                  child: _ToolbarEntry(
                    key: const ValueKey<String>('lite-open-queue'),
                    icon: LucideIcons.listMusic,
                    label: '播放列表',
                    onTap: onOpenQueue,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            // 底部品牌位：有音频链路时显示当前流信息（2s 刷新），否则 RHINE。
            child: streamInfo == null
                ? const _StreamFooterText(label: 'RHINE')
                : ValueListenableBuilder<String>(
                    valueListenable: streamInfo!,
                    builder: (BuildContext context, String label, _) {
                      return _StreamFooterText(
                        label: label.isEmpty ? 'RHINE' : label,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// 底部品牌位文本：流信息/RHINE 共用同一琥珀小字样式，单行省略。
class _StreamFooterText extends StatelessWidget {
  const _StreamFooterText({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 10,
        color: LitePalette.amber,
        letterSpacing: .8,
      ),
    );
  }
}

/// 工具栏单项：图标居中，手势未接时同样以正常色呈现（仅无响应）。
/// 工具栏单项：图标居中，手势未接时同样以正常色呈现（仅无响应）。
/// [kEntryIconSize] 较常规图标大 10%。
class _ToolbarEntry extends StatelessWidget {
  const _ToolbarEntry({
    required this.icon,
    required this.label,
    this.onTap,
    super.key,
  });

  static const double kEntryIconSize = 22;

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        child: Center(
          child: Icon(icon, size: kEntryIconSize, color: palette.ink),
        ),
      ),
    );
  }
}

/// [cover] 长按封面时刻的快照：保存的目标（曲目 + 封面 URL + 上屏文件）。
/// 弹层存续期间切歌或换图都不影响这份目标。
class _CoverSnapshot {
  const _CoverSnapshot({
    required this.song,
    required this.cover,
    required this.path,
  });
  final SirenSong song;
  final String cover;
  final String? path;
}

/// [cover] 封面来源解析失败（带具体原因，供保存提示如实展示）。
class _CoverSourceError implements Exception {
  const _CoverSourceError(this.detail);
  final String detail;
  @override
  String toString() => detail;
}

/// [cover] 长按封面浮层：唯一内容是一颗磨砂「保存封面」胶囊，钉在封面
/// 下方（放不下时挪到上方）；胶囊以外整屏都是 barrier，点击即取消。
class _SaveCoverSheet extends StatelessWidget {
  const _SaveCoverSheet({required this.coverRect, required this.onSave});

  final Rect coverRect;
  final VoidCallback onSave;

  static const double _margin = 16;
  static const double _buttonHeight = 46;

  @override
  Widget build(BuildContext context) {
    final Size screen = MediaQuery.sizeOf(context);
    final double below = coverRect.bottom + _margin;
    // 默认钉在封面下方；贴近屏幕底部时挪到封面上方。
    final double top = below + _buttonHeight <= screen.height - _margin
        ? below
        : coverRect.top - _margin - _buttonHeight;
    // Material(transparency) 提供 DefaultTextStyle：showGeneralDialog 的
    // 内容没有 Material 祖先时，Text 会回落成「双下划线」默认样式。
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: <Widget>[
          Positioned(
            left: 0,
            right: 0,
            top: top.clamp(_margin, screen.height - _margin - _buttonHeight),
            child: Center(child: _pill(context)),
          ),
        ],
      ),
    );
  }

  Widget _pill(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    final bool dark = Theme.brightnessOf(context) == Brightness.dark;
    // 不用 BackdropFilter：blur 在 ClipRRect 裁剪边界会渗出一道亮接缝，
    // 与描边叠成「两条线」；小胶囊用半透明实底 + 描边即可。
    return GestureDetector(
      onTap: () {
        Navigator.of(context).pop();
        onSave();
      },
      child: Container(
        height: _buttonHeight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: (dark ? Colors.black : Colors.white).withValues(
            alpha: dark ? .62 : .78,
          ),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: palette.line.withValues(alpha: .8),
            width: .7,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            LiteIcon(LiteGlyph.download, size: 16, color: palette.ink),
            const SizedBox(width: 8),
            Text(
              '保存封面',
              style: TextStyle(
                color: palette.ink,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
