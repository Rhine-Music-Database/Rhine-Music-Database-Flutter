/// 横屏弹层页面的绘制注册表：`kind → builder`。
///
/// 这一步只收编「一次调用就画完」的七个薄页面（检索 / 队列 / 评论 / MV / 登录 /
/// 平台 / 发现）。另两类仍留在 `BasicHudFrame.build` 的 `switch` 里：
///
/// - `portraitOverlay`：我的音乐 / 发现页 / 加入歌单只有 393 网格排版，横屏要按舞台高
///   重采样，负载是二十多个独立参数，硬塞进本表会把 [BasicPagePaintScope] 撑成第二个
///   `build()`。
/// - `library` / `songDetail` / `lyrics` / `settings` / `plugin` / `emptyModal`：页面主体
///   已画过（或内容是 widget 层），命令流里没有追加内容，表里查不到即保持原来的空分支。
///
/// 分发本身不改命令流顺序：`build()` 在原来的位置做一次查表，未命中时行为与原
/// `switch` 的空分支一致。
library;

import '../domain/account/login_controller.dart' show LoginState;
import '../hud/portrait/portrait_pages_comments.dart';
import '../hud/portrait/portrait_pages_mv.dart';
import '../provider/provider_descriptor.dart';
import '../provider/provider_gateway.dart' show ProviderAccount, ProviderLoginMethod;
import 'basic_discover_mapper.dart';
import 'basic_hud_sink.dart';
import 'basic_page_id.dart';
import 'basic_view_context.dart';
import 'pages/comments_page.dart';
import 'pages/discover_page.dart';
import 'pages/login_page.dart';
import 'pages/mv_page.dart';
import 'pages/provider_page.dart';
import 'pages/queue_page.dart';
import 'pages/search_page.dart';

/// 一次页面绘制要用的上下文与负载。
///
/// 这些值原本是 `build()` 的局部变量（九十多个参数里被某一页用到的那几个）；
/// 收进作用域后，页面函数签名不用再跟着 `build()` 的参数列表变。
final class BasicPagePaintScope {
  BasicPagePaintScope({
    required this.context,
    required this.sink,
    required this.searchScroll,
    required this.queueOffset,
    required this.comments,
    required this.commentsScroll,
    required this.commentsContentBottom,
    required this.mv,
    required this.mvPositionMs,
    required this.loginState,
    required this.loginMethods,
    required this.loginProviderName,
    required this.loginScanHint,
    required this.loginDeviceNotice,
    required this.loginCooldownLabel,
    required this.providers,
    required this.providerAccounts,
    required this.discover,
    required this.discoverScroll,
    required this.discoverScrollDirectionOf,
    required this.onPrefetchImage,
  });

  final BasicViewContext context;
  final BasicHudSink sink;

  // —— 检索 ——
  final double searchScroll;

  // —— 队列 ——
  final int queueOffset;

  // —— 评论 ——
  final PortraitCommentsModel? comments;
  final double commentsScroll;

  /// 上一帧画出来的评论内容底（Qt 成员 `commentsContentBottom`）。
  ///
  /// 页面画完把本帧值写回这里，宿主再回存到自己的跨帧字段；不存会让越滚可滚
  /// 范围越小、滚轮抽搐。
  double commentsContentBottom;

  // —— MV ——
  final MvPanelModel? mv;
  final double mvPositionMs;

  // —— 登录 ——
  final LoginState? loginState;
  final List<ProviderLoginMethod> loginMethods;
  final String loginProviderName;
  final String loginScanHint;
  final String loginDeviceNotice;
  final String loginCooldownLabel;

  // —— 平台 ——
  final List<ProviderDescriptor> providers;
  final Map<String, ProviderAccount?> providerAccounts;

  // —— 发现 ——
  final BasicDiscoverSnapshot? discover;
  final double discoverScroll;

  /// 相邻行预热方向的延迟求值（-1/0/1）；0 = 不动，不报任何 key。
  ///
  /// 只在命中发现页时才调用：`prefetch.sample` 本身会记录采样，放在构造期算会让
  /// 别的页面每帧多采一次。
  final int Function() discoverScrollDirectionOf;

  /// 收集相邻行封面 key 的回调；null = 不预热。
  final void Function(String key)? onPrefetchImage;
}

typedef BasicPageBuilder = void Function(BasicPagePaintScope scope);

/// `kind → builder`。查不到 = 该页在命令流里没有追加内容（见文件头注释）。
const Map<BasicPageKind, BasicPageBuilder> basicPageBuilders =
    <BasicPageKind, BasicPageBuilder>{
  BasicPageKind.search: _buildSearch,
  BasicPageKind.queue: _buildQueue,
  BasicPageKind.comments: _buildComments,
  BasicPageKind.mv: _buildMv,
  BasicPageKind.login: _buildLogin,
  BasicPageKind.provider: _buildProvider,
  BasicPageKind.discover: _buildDiscover,
};

/// Qt `modal == "search"` 走通用弹层路径（`Qt/src/NativeHudModal.cpp:163-202`）：
/// 遮罩 + 贴右的面板 + 标题带，内容由 NativeHudSearch 在面板内画
/// （工具栏 / 分类 / 分组 / 表头 / 列表 / 页脚）。这里把同一套内容交给
/// search_panel，行数据复用竖屏检索页已移植的投影（见 `_portraitSearchRows`）。
void _buildSearch(BasicPagePaintScope scope) =>
    paintSearchPage(scope.context, scope.sink, scope.searchScroll);

/// 横屏播放队列面板（Qt `modal == "player"`）：宿主先画全舞台遮罩 + 836 面板底，
/// 面板内容由 queue_modal 产出（`NativeHudModal.cpp:163-186` 对 player 不走标题区）。
void _buildQueue(BasicPagePaintScope scope) =>
    paintQueuePage(scope.context, scope.sink, scope.queueOffset);

void _buildComments(BasicPagePaintScope scope) {
  final PortraitCommentsModel? comments = scope.comments;
  if (comments == null) {
    return;
  }
  scope.commentsContentBottom = paintCommentsPage(
    scope.context,
    scope.sink,
    comments,
    scope.commentsScroll,
    scope.commentsContentBottom,
  );
}

void _buildMv(BasicPagePaintScope scope) {
  final MvPanelModel? mv = scope.mv;
  if (mv == null) {
    return;
  }
  paintMvPage(scope.context, scope.sink, mv, scope.mvPositionMs);
}

void _buildLogin(BasicPagePaintScope scope) {
  final LoginState? loginState = scope.loginState;
  if (loginState == null) {
    return;
  }
  paintLoginPage(
    scope.context,
    scope.sink,
    loginState,
    scope.loginMethods,
    scope.loginProviderName,
    scope.loginScanHint,
    scope.loginDeviceNotice,
    scope.loginCooldownLabel,
  );
}

void _buildProvider(BasicPagePaintScope scope) =>
    paintProviderPage(scope.context, scope.sink, scope.providers, scope.providerAccounts);

/// 横屏发现页走 Qt 的桌面弹层：`discoverModalBounds` 外框里由 `DiscoverCard` 自己画
/// 面板、tabs、档案网格与页脚；按竖屏稿整屏拉伸会让页头与标题重叠。
void _buildDiscover(BasicPagePaintScope scope) => paintDiscoverPage(
      scope.context,
      scope.sink,
      scope.discover,
      scope.discoverScroll,
      scrollDirection: scope.discoverScrollDirectionOf(),
      onPrefetchImage: scope.onPrefetchImage,
    );
