/// 页面身份：把「这一帧画哪一页」从 `if / else if` 链里抽成一个值。
///
/// 现在的判页条件散在 `BasicHudFrame.build` 里：相位、弹层名、是否横屏、
/// 是否歌手目录、是否有当前曲目……每个分支各自组合，任何人想回答「这一帧是哪页」
/// 都得把这些条件重推一遍。这里把它们收成一次解析，之后分派、缓存、测试都读同一份身份。
library;

import 'basic_models.dart';

/// 一帧能画到的页面种类。
///
/// 名字对应 Qt 的 `NativeHud` 页面/弹层，便于对照；新增页面在这里加一项，
/// 编译器会把所有需要处理它的分派点标出来。
enum BasicPageKind {
  /// 资料库（列表 / 归档），横竖屏共用同一份列表真值。
  library,

  /// 曲目详情卡。
  songDetail,

  /// 歌词页（横屏是面板，竖屏是整页）。
  lyrics,

  /// 检索弹层。
  search,

  /// 播放队列。
  queue,

  /// 评论弹层。
  comments,

  /// MV 弹层。
  mv,

  /// 登录弹层。
  login,

  /// 音乐平台弹层。
  provider,

  /// 发现页弹层。
  discover,

  /// 按竖屏排版重采样的弹层（我的音乐 / 加入歌单）。
  portraitOverlay,

  /// 设置窗（竖屏是 widget 层，横屏是命令流页）。
  settings,

  /// 插件管理 / 插件详情等 widget 层页面。
  plugin,

  /// 其余无内容弹层（只画遮罩与面板底）。
  emptyModal,
}

/// 页面身份：种类 + 决定「内容是否还是同一页」的维度。
///
/// 只收**影响页面内容**的维度：方向、列、弹层名、对象身份。播放进度、滚动位置、
/// 当前歌词行这些每帧都在变的量**不进身份**——它们是同一页的刷新，不是换页。
final class BasicPageId {
  const BasicPageId({
    required this.kind,
    required this.portrait,
    this.lane = 0,
    this.modal = '',
    this.subjectId = '',
  });

  final BasicPageKind kind;
  final bool portrait;

  /// 资料库列下标（横屏列 / 竖屏 lane），非资料库页为 0。
  final int lane;

  /// 弹层名原串（'' = 无弹层）。保留原串便于日志与既有动作串对照。
  final String modal;

  /// 页面主体对象的身份（曲目 id / 专辑 id / 平台 id），没有则为空串。
  final String subjectId;

  @override
  bool operator ==(Object other) =>
      other is BasicPageId &&
      other.kind == kind &&
      other.portrait == portrait &&
      other.lane == lane &&
      other.modal == modal &&
      other.subjectId == subjectId;

  @override
  int get hashCode => Object.hash(kind, portrait, lane, modal, subjectId);

  @override
  String toString() =>
      'BasicPageId(${kind.name}, ${portrait ? 'portrait' : 'landscape'}'
      '${lane == 0 ? '' : ', lane=$lane'}${modal.isEmpty ? '' : ', modal=$modal'}'
      '${subjectId.isEmpty ? '' : ', subject=$subjectId'})';
}

/// 解析这一帧的页面身份。
///
/// 判据与 `BasicHudFrame.build` 里的分支一一对应，逐条注释保留原来的理由：
/// - 弹层优先于相位：弹层在场时底下那一页只是背景。
/// - 「歌手目录」不是曲目详情（`openArtistDirectory` 会把第一首塞进 `state.song`）。
/// - 歌词页与详情卡同属 `songPage`，靠相位区分。
BasicPageId basicPageIdOf(
  BasicViewState state, {
  required bool portrait,
  required String modal,
}) {
  final String subject = state.song?.id ?? '';
  final int lane = state.selectedLane;

  BasicPageKind? overlay = switch (modal) {
    'search' => BasicPageKind.search,
    'queue' => BasicPageKind.queue,
    'comments' => BasicPageKind.comments,
    'mv' => BasicPageKind.mv,
    'login' => BasicPageKind.login,
    'provider' => BasicPageKind.provider,
    'discover' => BasicPageKind.discover,
    'playlist-picker' || 'saved' => BasicPageKind.portraitOverlay,
    'settings' => BasicPageKind.settings,
    'plugins' || 'plugin-detail' => BasicPageKind.plugin,
    _ => null,
  };
  if (modal.isNotEmpty && overlay == null) {
    overlay = BasicPageKind.emptyModal;
  }
  if (overlay != null) {
    return BasicPageId(
      kind: overlay,
      portrait: portrait,
      lane: lane,
      modal: modal,
      subjectId: subject,
    );
  }

  final bool artistDirectory = state.directory?.kind == 'artist';
  final bool songPage = state.song != null &&
      (state.phase == BasicPhase.lyrics ||
          (!artistDirectory && state.phase == BasicPhase.detail));
  if (songPage) {
    return BasicPageId(
      kind: state.phase == BasicPhase.lyrics ? BasicPageKind.lyrics : BasicPageKind.songDetail,
      portrait: portrait,
      lane: lane,
      subjectId: subject,
    );
  }
  return BasicPageId(
    kind: BasicPageKind.library,
    portrait: portrait,
    lane: lane,
    subjectId: state.album?.id ?? '',
  );
}
