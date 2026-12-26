// [file] lite_shell.dart - 区块索引: [layout] [gesture] [keep] [boot] [nav]
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

import '../navigation/lite_navigation.dart';
import '../widgets/lite_controls.dart';
import '../widgets/lite_detail_dismiss.dart';
import '../widgets/lite_detail_flight.dart';
import '../widgets/lite_frosted.dart';
import '../debug/lite_perf.dart';
import 'lite_theme.dart';
import '../widgets/lite_cover_load_gate.dart';

// [layout] 品牌栏、主分页和页脚；规格参考 Full 竖屏布局。
class LiteShell extends StatefulWidget {
  const LiteShell({
    super.key,
    required this.navigation,
    required this.pages,
    this.playerBar,
    this.playerBarVisible,
    this.announcement,
    this.retry,
    this.onBottomTabSelected,
    this.onSwipePageSelected,
  });

  final LiteNavigation navigation;
  final List<LitePage> pages;
  final Widget? playerBar;

  /// 播放条当前是否真的占着高度（队列非空）。导航条用它决定要不要跟播放条
  /// 连成一面：连面时导航不画顶边、着色从播放条的末端延续。
  final ValueListenable<bool>? playerBarVisible;

  final String? announcement;
  final VoidCallback? retry;
  final ValueChanged<LiteTab>? onBottomTabSelected;
  final ValueChanged<LiteTab>? onSwipePageSelected;

  @override
  State<LiteShell> createState() => _LiteShellState();
}

class _LiteShellState extends State<LiteShell> {
  final PageStorageBucket _pageStorage = PageStorageBucket();
  late final PageController _pages;
  // [sync] navigation 是目标页，_currentPage 是已提交的 PageView 页。
  int _currentPage = 0;
  int? _pendingNavigationPage;

  /// [boot] 允许真正初始化（跑 page.builder）的页面 id。切换动画期间
  /// 保持旧值，落地后才切到目标页——未初始化的页面在飞行途中只画空壳，
  /// 首建的数据加载/整页构建不会吃掉动画帧（页面加载在切换后再开始）。
  final ValueNotifier<String> _livePage = ValueNotifier<String>('');

  /// 未接入播放条可见性时的兜底：导航始终按"独立一块板"画。
  static final ValueListenable<bool> _neverBarVisible = ValueNotifier<bool>(
    false,
  );

  @override
  void initState() {
    super.initState();
    widget.navigation.updatePages(widget.pages);
    _currentPage = widget.navigation.index;
    _livePage.value = widget.pages[_currentPage].id;
    _pages = PageController(initialPage: _currentPage);
    widget.navigation.addListener(_navigationChanged);
  }

  @override
  void didUpdateWidget(LiteShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.navigation != widget.navigation) {
      oldWidget.navigation.removeListener(_navigationChanged);
      widget.navigation.addListener(_navigationChanged);
    }
    widget.navigation.updatePages(widget.pages);
    if (_currentPage != widget.navigation.index) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _navigationChanged();
      });
    }
  }

  void _navigationChanged() {
    final int target = widget.navigation.index;
    if (kDebugMode) {
      LitePerfMonitor.count('nav_change');
      LitePerfMonitor.event('nav_change', <String, Object?>{
        'target': widget.pages[target].id,
        'current': _currentPage,
      });
    }
    if (_currentPage != target && _pages.hasClients) {
      final int distance = (target - _currentPage).abs();
      _currentPage = target;
      _pendingNavigationPage = target;
      // [motion] 底栏驱动的换页走真实滑动动画（与手势滑动同一条轨道）：
      // 跨页跳转从中间页上飞过——中间页入视口才懒构建、封面被
      // LiteCoverLoadGate 门控（active 只认目标页）不加载；时长随页距
      // 放大并封顶，跨页同样有连续滑动观感。动画被用户抢手势/连点打断
      // 时 Future 立即完成，悬挂的 pending 在 whenComplete 清掉；到位时
      // 的 onPageChanged(target) 也会认领。
      unawaited(
        _pages
            .animateToPage(
              target,
              duration: Duration(
                milliseconds: 280 + 80 * (distance - 1).clamp(0, 3),
              ),
              curve: Curves.fastOutSlowIn,
            )
            .whenComplete(() {
              if (_pendingNavigationPage != target) return;
              _pendingNavigationPage = null;
              // [boot] 动画到位（或被抢手势后恰好停在目标页）才放行目标页
              // 初始化；被抢走落点的情况交给 onPageChanged 认领。
              if (!mounted) return;
              final double? page = _pages.hasClients ? _pages.page : null;
              if (page?.round() == target) {
                _livePage.value = widget.pages[target].id;
              }
            }),
      );
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.navigation.removeListener(_navigationChanged);
    _pages.dispose();
    _livePage.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final LiteNavigation navigation = widget.navigation;
    final LitePalette palette = LitePalette.of(context);
    final List<Widget> details = navigation.details;
    final Widget? detail = navigation.detail;
    final bool keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final double safeBottom = MediaQuery.paddingOf(context).bottom;
    // [flight] 展开式入场（播放条入口）走独立的浮顶层：壳层布局**完全不动**
    // （顶栏/公告块/播放条/底栏原位保留、列表不重排），flight 浮在整个安全
    // 区顶层，用不透明表面从连面块向上把它们逐渐盖住——盖满后表面就是详情
    // 页的底；关闭详情时 flight 卸载、布局原样恢复。非 flight 详情照旧全屏
    // 化（顶栏移除、播放条/底栏隐藏，见 barsHidden）。
    final bool flightOpen = detail is LiteDetailFlight;
    // [slide] 行入口曲目详情从底部推入。播放条/底栏保持挂载且不 Offstage，
    // 让推入和推回时露出的底层界面是完整的；推回时放行 ticker，避免露出
    // 播放条时停在一帧冻结画面上。详情落定后仍停 ticker（页面不透明）。
    final bool slideOpen = detail is LiteDetailSlide;
    return PopScope<Object?>(
      canPop: detail == null,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) navigation.back();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: Theme.brightnessOf(context) == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Scaffold(
          // [frost] 播放条和底部导航是盖在页面内容之上的磨砂浮层（要有"底下的
          // 像素"才模糊得起来）；品牌顶栏不浮层，按普通块级放在内容上面。
          // [detail] 详情页全屏化：顶栏/公告块与播放条/底栏都让位，详情独占
          // 整个安全区（页面自带页头与返回；系统返回键由 PopScope 接管）。
          body: SafeArea(
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Column(
                  children: [
                    // [detail] 品牌栏在所有页面都**留在布局里**（含详情页）。
                    // 以前 `detail != null` 就整块抽掉，布局会跳一下；现在详情
                    // 层挪到 body 顶层铺满安全区（见下），把品牌栏盖住而不是
                    // 顶掉——打开时看不见它，下拉退出时随整页下移逐渐露出来。
                    const _Brand(),
                    if (widget.announcement case final String announcement)
                      Container(
                        margin: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: palette.surface,
                          border: Border.all(color: palette.line, width: .7),
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                announcement,
                                style: TextStyle(
                                  color: palette.muted,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                            if (widget.retry != null)
                              InkWell(
                                onTap: widget.retry,
                                child: Text(
                                  '重试',
                                  style: TextStyle(
                                    color: palette.ink,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: ClipRect(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            PageStorage(
                              bucket: _pageStorage,
                              child: PageView.builder(
                                controller: _pages,
                                itemCount: widget.pages.length,
                                // [gesture] 内容跟手吸附；仅总序列首尾提供阻尼。
                                physics: const LiteScrollPhysics(
                                  parent: PageScrollPhysics(),
                                ),
                                itemBuilder: (context, index) {
                                  final LitePage page = widget.pages[index];
                                  return LiteCoverLoadGate(
                                    key: ValueKey<String>(
                                      'cover-gate:${page.id}',
                                    ),
                                    active: index == _currentPage,
                                    child: _KeepPage(
                                      key: PageStorageKey<String>(page.id),
                                      revision: page.revision,
                                      child: LitePullToRefresh(
                                        name: page.id,
                                        onRefresh: page.onRefresh,
                                        // [boot] 首建推迟到成为当前页之后；
                                        // _PageBoot 在 _KeepPage 缓存内部自己
                                        // 跟随 _livePage，绕开 KeepPage 的
                                        // 子树缓存（revision 不变不换子树）。
                                        child: _PageBoot(
                                          pageId: page.id,
                                          live: _livePage,
                                          revision: page.revision,
                                          builder: page.builder,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                                onPageChanged: (index) {
                                  final LitePage page = widget.pages[index];
                                  final bool programmatic =
                                      _pendingNavigationPage != null;
                                  if (kDebugMode) {
                                    LitePerfMonitor.event('page_changed', {
                                      'id': page.id,
                                      'programmatic': programmatic,
                                    });
                                  }
                                  if (programmatic) {
                                    if (_pendingNavigationPage == index) {
                                      _pendingNavigationPage = null;
                                      // [boot] 动画到位：目标页此刻才开始初始化。
                                      _livePage.value = page.id;
                                    }
                                    return;
                                  }
                                  // [sync] 先认领物理页，再通知导航，避免监听回声再次跳页。
                                  _currentPage = index;
                                  // [boot] 手势滑动越中线：新当前页放行初始化。
                                  _livePage.value = page.id;
                                  if (navigation.currentId != page.id) {
                                    widget.onSwipePageSelected?.call(
                                      page.group,
                                    );
                                    navigation.go(page.id);
                                  }
                                },
                              ),
                            ),
                            // [cover] 详情页不过封面门控：它是用户点了才进来的单张大图，
                            // 再等 500ms 空闲才发请求就是"打开后还得等一下"。
                            // [detail] 详情层由 body 的顶层浮层渲染（见下，
                            // 与 flight 同一层）：它要**盖住品牌栏**，而不是
                            // 被排在品牌栏下面。
                            // [frost] 播放条浮在页面之上（详情全屏时不盖详情），底部让出导航条的高度。
                            // [boot] 详情/键盘期间用 Offstage 隐藏而不是拆子树：播放条的
                            // 显示状态机（默认 ∞ → 状态纠正）不因重挂被反复重置——否则
                            // 退出详情后播放中的条子会停在默认 ∞（narrow notify 下播放
                            // 中控制器不广播，等不到纠正发布）。TickerMode 同步停掉
                            // 隐藏期间的动画 tickers。
                            // [flight] flight 入场期间条子/导航保持布局（不 Offstage），
                            // 被顶层表面逐渐盖住；TickerMode 照旧停 tickers。退场
                            // （closing）时表面逐渐露出的条子重新可见，放行 tickers
                            // 让 ∞/键位在露出的瞬间是活的而不是冻结帧。
                            if (widget.playerBar != null)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: liteBottomNavInset,
                                child: TickerMode(
                                  enabled:
                                      (detail == null ||
                                          navigation.flightClosing ||
                                          (slideOpen &&
                                              navigation.slideClosing)) &&
                                      !keyboardVisible,
                                  child: Offstage(
                                    offstage:
                                        keyboardVisible ||
                                        (detail != null &&
                                            !flightOpen &&
                                            !slideOpen),
                                    child: widget.playerBar!,
                                  ),
                                ),
                              ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: Offstage(
                                offstage:
                                    keyboardVisible ||
                                    (detail != null &&
                                        !flightOpen &&
                                        !slideOpen),
                                child: ValueListenableBuilder<bool>(
                                  valueListenable:
                                      widget.playerBarVisible ??
                                      _neverBarVisible,
                                  builder:
                                      (
                                        BuildContext context,
                                        bool barVisible,
                                        _,
                                      ) {
                                        // [frost] 播放条贴在导航上方时两面连成一面：导航不画
                                        // 顶边，着色从播放条末端（.52）继续往下加深。
                                        final bool seamless =
                                            barVisible &&
                                            widget.playerBar != null;
                                        return LiteFrostedPanel(
                                          topEdge: !seamless,
                                          tintTop: seamless ? .52 : .3,
                                          tintBottom: seamless ? .62 : .52,
                                          child: _BottomNavigation(
                                            current: navigation.group,
                                            onSelect: (LiteTab tab) {
                                              if (kDebugMode) {
                                                LitePerfMonitor.event(
                                                  'bottom_tab',
                                                  {'tab': tab.name},
                                                );
                                              }
                                              widget.onBottomTabSelected?.call(
                                                tab,
                                              );
                                              navigation.selectTab(tab);
                                            },
                                          ),
                                        );
                                      },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                // [stack] 详情栈里的每一层都保持挂载，只有栈顶可见/可交互。
                // 播放详情上叠加队列页时，如果把播放详情卸载，返回队列后会
                // 创建一套新的 LiteDetailFlight 状态，从 0 重新播放入场动画。
                // Offstage + TickerMode 保留下层 element 的落定状态，同时
                // 不绘制、不接收输入、不继续占用动画 ticker。
                for (int index = 0; index < details.length; index += 1)
                  Positioned.fill(
                    key: ValueKey<String>('detail-layer-$index'),
                    child: TickerMode(
                      enabled: index == details.length - 1,
                      child: Offstage(
                        offstage: index != details.length - 1,
                        child: RepaintBoundary(
                          child:
                              details[index] is LiteDetailFlight ||
                                  details[index] is LiteDetailDismiss
                              ? details[index]
                              : ColoredBox(
                                  key: ValueKey<String>('detail-paper-$index'),
                                  color: palette.paper,
                                  child: details[index],
                                ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
            ),
            // HarmonyOS 的透明系统栏仍保留底部手势安全区；SafeArea 已让
            // 导航内容与点击区避让，但底栏磨砂背景需要在同一位置延续到屏幕
            // 底边，否则会露出 Scaffold 底色，看起来像多出来的一条空白。
            // 垫片不接收输入、不参与安全区几何扣减；详情/键盘隐藏底栏时同步隐藏。
            if (safeBottom > 0 &&
                !keyboardVisible &&
                (detail == null || flightOpen || slideOpen))
              ValueListenableBuilder<bool>(
                valueListenable: widget.playerBarVisible ?? _neverBarVisible,
                builder: (context, barVisible, _) {
                  final bool seamless =
                      barVisible && widget.playerBar != null;
                  final double bottomTint = seamless ? .62 : .52;
                  return Positioned(
                    key: const ValueKey<String>('lite-bottom-safe-padding'),
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: safeBottom,
                    child: IgnorePointer(
                      child: LiteFrostedPanel(
                        topEdge: false,
                        tintTop: bottomTint,
                        tintBottom: bottomTint,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// [boot] 页面初始化闸门：页面只在成为「当前页」（[_livePage] 指向它）后
/// 才真正跑 [builder]。
///
/// 背景：底栏跨页跳转的滑动动画里，未初始化的页面会在飞行途中被构建，
/// 首建的数据加载/整页构建把动画帧吃光（观感：动画被丢弃）。把 builder
/// 推迟到切换完成（动画落地 / 滑动越中线的下一帧），飞行途中只画空壳；
/// 构建一次后永久缓存（配合 [_KeepPage] 的 keep-alive，重访不重建）。
///
/// 放在 [_KeepPage] 缓存子树内部的原因：_KeepPage 对 revision 不变的子树
/// 不做替换，live 变化必须由闸门自己监听（ValueListenable）来响应。
class _PageBoot extends StatefulWidget {
  const _PageBoot({
    required this.pageId,
    required this.live,
    required this.revision,
    required this.builder,
  });

  final String pageId;
  final ValueListenable<String> live;

  /// 与 [_KeepPage.revision] 同源：变化即丢弃缓存内容，live 命中时当场重建。
  final Object? revision;
  final WidgetBuilder builder;

  @override
  State<_PageBoot> createState() => _PageBootState();
}

class _PageBootState extends State<_PageBoot> {
  Widget? _content;

  @override
  void initState() {
    super.initState();
    widget.live.addListener(_onLiveChanged);
  }

  @override
  void didUpdateWidget(covariant _PageBoot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.live != widget.live) {
      oldWidget.live.removeListener(_onLiveChanged);
      widget.live.addListener(_onLiveChanged);
    }
    if (oldWidget.revision != widget.revision) {
      // [boot] revision 刷新（如登录态/目录签名变化）：丢弃缓存，
      // live 命中时下一帧重建，未激活页回到空壳等待放行。
      _content = null;
    }
  }

  @override
  void dispose() {
    widget.live.removeListener(_onLiveChanged);
    super.dispose();
  }

  void _onLiveChanged() {
    if (_content != null || widget.live.value != widget.pageId) return;
    // 用本元素 context 组装页面（InheritedWidget 查询推迟到挂载时求值）。
    _content = widget.builder(context);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (_content == null) {
      if (widget.live.value == widget.pageId) {
        // 出生即当前页（首屏 / revision 刷新）：当场初始化。
        _content = widget.builder(context);
      } else {
        return const SizedBox.expand();
      }
    }
    return _content!;
  }
}

class _KeepPage extends StatefulWidget {
  const _KeepPage({
    required super.key,
    required this.child,
    required this.revision,
  });

  final Widget child;
  final Object? revision;

  @override
  State<_KeepPage> createState() => _KeepPageState();
}

class _KeepPageState extends State<_KeepPage>
    with AutomaticKeepAliveClientMixin<_KeepPage> {
  late Widget _child;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _child = widget.child;
  }

  @override
  void didUpdateWidget(covariant _KeepPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) _child = widget.child;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return _child;
  }
}

class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(23, 14, 23, 0),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'RHINE LAB',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'MUSIC ARCHIVE / 音乐资料库',
                      style: TextStyle(fontSize: 8),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'AUDIO TERMINAL / RL-004',
                  style: TextStyle(fontSize: 8, color: palette.muted),
                ),
              ),
            ],
          ),
          Divider(height: 15, thickness: .6, color: palette.line),
        ],
      ),
    );
  }
}

class _BottomNavigation extends StatelessWidget {
  const _BottomNavigation({required this.current, required this.onSelect});

  final LiteTab current;
  final ValueChanged<LiteTab> onSelect;

  @override
  Widget build(BuildContext context) {
    // [frost] 顶边框和受光边由 LiteFrostedPanel 提供，这里只剩格子本身。
    return Row(
      children: [
        for (final LiteTab tab in LiteTab.values)
          Expanded(
            child: _NavCell(
              tab: tab,
              selected: current == tab,
              onTap: () => onSelect(tab),
            ),
          ),
      ],
    );
  }
}

class _NavCell extends StatelessWidget {
  const _NavCell({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  final LiteTab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    final String label = switch (tab) {
      LiteTab.archive => '资料库',
      LiteTab.search => '搜索',
      LiteTab.discover => '发现',
      LiteTab.settings => '设置',
    };
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 43,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (selected)
                const Positioned(
                  top: 0,
                  left: 12,
                  right: 12,
                  child: SizedBox(
                    height: 2,
                    child: ColoredBox(color: LitePalette.amber),
                  ),
                ),
              if (tab.index != 0)
                Positioned(
                  left: 0,
                  top: 10,
                  bottom: 10,
                  child: SizedBox(
                    width: .6,
                    child: ColoredBox(color: palette.line),
                  ),
                ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: selected ? palette.ink : palette.muted,
                    ),
                  ),
                  Text(
                    tab.name.toUpperCase(),
                    maxLines: 1,
                    style: TextStyle(fontSize: 7, color: palette.muted),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
