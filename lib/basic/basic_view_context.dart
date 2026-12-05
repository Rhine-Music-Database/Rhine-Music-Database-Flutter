/// 页面构建用的上下文：把「这一帧是谁、多宽、什么主题、哪个平台」收成一个值，
/// 页面 builder 只接收它，不再各自背一长串参数。
///
/// 这是 `BasicHudFrame.build` 拆分的落点：先给已抽出的页面用，后续每搬一页就把
/// 它需要的字段加进来；对外的 `build(...)` 签名保持不变，调用点不受影响。
library;

import 'basic_hud_resources.dart';
import 'basic_models.dart';

final class BasicViewContext {
  const BasicViewContext({
    required this.state,
    required this.ports,
    required this.width,
    required this.height,
    required this.portrait,
    required this.providerId,
    required this.providerName,
    required this.isSirenProvider,
    required this.accountUid,
    required this.localPlatform,
    required this.localMusicEnabled,
    required this.commentsAvailable,
    required this.lyricsOffsetOpen,
    this.lyricsPrewarmedLines = -1,
  });

  final BasicViewState state;
  final BasicGlyphPorts ports;
  final double width;
  final double height;
  final bool portrait;

  /// 当前平台 id 与展示名（Qt `provider` / `providerName`）。
  final String providerId;
  final String providerName;

  /// 宿主快照里的「塞壬平台」布尔；页面判平台名时要与 [providerName] 合并判。
  final bool isSirenProvider;
  final String accountUid;
  final bool localPlatform;

  /// 宿主「本地音乐」开关（与 `BasicHudFrame.build(localMusicEnabled:)` 同源）。
  /// 与 [localPlatform] 不是一回事：后者是「当前平台就是本地平台」。
  final bool localMusicEnabled;

  final bool commentsAvailable;
  final bool lyricsOffsetOpen;

  /// 歌词预热进度（已折行数）；-1 = 不窗口化，整篇精排。
  ///
  /// 横屏交给 `LyricsPanelModel.prewarmedLines`，只影响歌词面板的排版窗口。
  final int lyricsPrewarmedLines;

  /// 暗色主题（= `state.dark`，Qt 的 `m_dark` 同源）。
  bool get dark => state.dark;
}
