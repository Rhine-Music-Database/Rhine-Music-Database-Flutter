import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_art_cache.dart';
import 'package:rhine_music_database/basic/basic_models.dart';
import 'package:rhine_music_database/lite/app/lite_shell.dart';
import 'package:rhine_music_database/lite/app/lite_theme.dart';
import 'package:rhine_music_database/lite/navigation/lite_navigation.dart';
import 'package:rhine_music_database/lite/widgets/lite_controls.dart';
import 'package:rhine_music_database/lite/widgets/lite_detail_dismiss.dart';
import 'package:rhine_music_database/lite/widgets/lite_detail_flight.dart';
import 'package:rhine_music_database/lite/widgets/lite_frosted.dart';
import 'package:rhine_music_database/lite/widgets/lite_media_row.dart';

const _content = ValueKey<String>('page-content');
const _bar = ValueKey<String>('player');

void main() {
  test('bottom tab selection always chooses the first page in its group', () {
    final navigation = LiteNavigation('discover-first')
      ..updatePages(<LitePage>[
        LitePage('archive', LiteTab.archive, (_) => const Text('档案')),
        LitePage('search', LiteTab.search, (_) => const Text('搜索')),
        LitePage('discover-first', LiteTab.discover, (_) => const Text('发现一')),
        LitePage('discover-last', LiteTab.discover, (_) => const Text('发现二')),
        LitePage('settings', LiteTab.settings, (_) => const Text('设置')),
      ]);
    addTearDown(navigation.dispose);

    navigation.go('discover-last');
    navigation.selectTab(LiteTab.discover);
    expect(navigation.currentId, 'discover-first');
  });

  // [dedupe] 连点同一入口（同一 key）不重复压栈：叠两层同款详情时，返回一次
  // 只揭掉一层——用户看到的就是「返回没反应、顶栏一直不回来」。
  test('repeated openDetail with the same key does not stack', () {
    final navigation = LiteNavigation('archive')
      ..updatePages(<LitePage>[
        LitePage('archive', LiteTab.archive, (_) => const Text('档案')),
      ]);
    addTearDown(navigation.dispose);

    const Widget detail = SizedBox(
      key: ValueKey<String>('detail:song:x'),
      width: 10,
      height: 10,
    );
    navigation.openDetail(detail);
    navigation.openDetail(
      const SizedBox(
        key: ValueKey<String>('detail:song:x'),
        width: 10,
        height: 10,
      ),
    );
    // 只压了一层：一次返回就摘干净。
    expect(navigation.back(), isTrue);
    expect(navigation.detail, isNull);

    // 不同 key / 无 key 的详情照旧可以层层压栈（详情里再开详情是合法用法）。
    navigation.openDetail(
      const SizedBox(key: ValueKey<String>('detail:song:x')),
    );
    navigation.openDetail(
      const SizedBox(key: ValueKey<String>('detail:song:y')),
    );
    expect(navigation.back(), isTrue);
    expect(navigation.detail, isNotNull);
  });

  testWidgets(
    'bottom tab jump updates navigation immediately and ignores stale page events',
    (tester) async {
      final navigation = LiteNavigation('search');
      addTearDown(navigation.dispose);
      await tester.pumpWidget(_app(navigation));

      await tester.tap(find.text('发现'));
      await tester.pump();
      expect(navigation.currentId, 'discover');

      await tester.tap(find.text('搜索'));
      await tester.pump();
      await tester.tap(find.text('设置'));
      await tester.pump();
      expect(navigation.currentId, 'settings');
    },
  );

  testWidgets('brand, bottom tabs and detail stay inside the portrait insets', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 560);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 26, bottom: 24);
    addTearDown(tester.view.reset);
    final navigation = LiteNavigation('archive');
    addTearDown(navigation.dispose);
    await tester.pumpWidget(_app(navigation));

    final brand = find.text('RHINE LAB');
    expect(tester.getTopLeft(brand).dy, greaterThan(26));
    expect(find.text('MUSIC ARCHIVE / 音乐资料库'), findsOneWidget);
    expect(find.text('AUDIO TERMINAL / RL-004'), findsOneWidget);
    final tabXs = [
      for (final label in ['资料库', '搜索', '发现', '设置'])
        tester.getCenter(find.text(label)).dx,
    ];
    expect(tabXs, orderedEquals([...tabXs]..sort()));
    expect(tester.getBottomLeft(find.text('ARCHIVE')).dy, lessThan(560 - 24));
    final Rect safePad = tester.getRect(
      find.byKey(const ValueKey<String>('lite-bottom-safe-padding')),
    );
    expect(safePad.left, 0);
    expect(safePad.right, 393);
    expect(safePad.bottom, 560);
    expect(safePad.height, 24);

    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(navigation.group, LiteTab.settings);
    navigation.openDetail(const SizedBox.expand(key: _content));
    await tester.pumpAndSettle();
    // [detail] 品牌栏留在布局里、被详情**盖住**（不是被抽掉）：播放条入口的
    // flight 浮层本来就画在品牌栏下面，行入口的详情也该是同一形态；而且
    // 下拉退出时详情整页下移，被盖住的部分（品牌栏、列表）会逐渐露出来，
    // 打开/关闭都不会有「顶栏没了又多回来」的布局跳变。
    expect(find.text('RHINE LAB'), findsOneWidget);
    expect(find.text('MUSIC ARCHIVE / 音乐资料库'), findsOneWidget);
    expect(find.byKey(_bar), findsNothing);
    // [boot] 详情期间播放条/底栏是 Offstage 隐藏（保持挂载）：默认 finder
    // 跳过 offstage（行为同移除），skipOffstage 证明仍存活、状态不重置。
    expect(find.byKey(_bar, skipOffstage: false), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('lite-bottom-safe-padding')),
      findsNothing,
    );
    expect(find.text('ARCHIVE'), findsNothing);
    expect(find.text('ARCHIVE', skipOffstage: false), findsOneWidget);
    final Rect detail = tester.getRect(find.byKey(_content));
    // 详情在顶层铺满整个安全区（上沿贴状态栏、下沿贴手势条），品牌栏落在
    // 它的覆盖范围内。
    expect(detail.top, 26);
    expect(detail.bottom, 560 - 24);
    final Rect brandRect = tester.getRect(find.text('RHINE LAB'));
    expect(brandRect.top, greaterThan(detail.top));
    expect(brandRect.bottom, lessThan(detail.bottom));
    expect(find.byType(GlowingOverscrollIndicator), findsNothing);
    expect(find.byType(StretchingOverscrollIndicator), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(navigation.detail, isNull);
    expect(navigation.currentId, 'settings');
    // 详情关闭后顶栏、播放条与底部导航全部恢复。
    expect(find.text('RHINE LAB'), findsOneWidget);
    expect(find.byKey(_bar), findsOneWidget);
    expect(find.text('ARCHIVE'), findsOneWidget);
  });

  testWidgets('keyboard hides the footer and sideways swipe moves one page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 620);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final navigation = LiteNavigation('search');
    addTearDown(navigation.dispose);
    await tester.pumpWidget(_app(navigation));

    await tester.tap(find.byType(TextField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    expect(find.byKey(_bar), findsNothing);
    expect(find.byKey(_bar, skipOffstage: false), findsOneWidget);
    expect(find.text('发现'), findsNothing);

    await tester.dragFrom(const Offset(350, 230), const Offset(-330, 0));
    await tester.pumpAndSettle();
    expect(navigation.currentId, 'discover');
    expect(find.byKey(_bar), findsNothing);

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.byKey(_bar), findsOneWidget);
    await tester.dragFrom(const Offset(350, 230), const Offset(-330, 0));
    await tester.pumpAndSettle();
    expect(navigation.currentId, 'settings');
  });

  testWidgets('navigation updates the shell without rebuilding cached pages', (
    tester,
  ) async {
    final navigation = LiteNavigation('archive');
    addTearDown(navigation.dispose);
    final Map<String, int> builds = <String, int>{};
    LitePage page(String id, LiteTab group, String label) =>
        LitePage(id, group, (_) {
          builds.update(id, (value) => value + 1, ifAbsent: () => 1);
          return Text(label);
        }, revision: id);
    await tester.pumpWidget(
      MaterialApp(
        home: LiteShell(
          navigation: navigation,
          pages: <LitePage>[
            page('archive', LiteTab.archive, '档案列表'),
            page('search', LiteTab.search, '搜索内容'),
            page('discover', LiteTab.discover, '发现内容'),
            page('settings', LiteTab.settings, '设置内容'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final int archiveBuilds = builds['archive']!;

    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('资料库'));
    await tester.pumpAndSettle();

    expect(builds['archive'], archiveBuilds);
  });

  testWidgets('a page revision refreshes cached content', (tester) async {
    final navigation = LiteNavigation('archive');
    addTearDown(navigation.dispose);

    Widget shell(String label, Object revision) => MaterialApp(
      home: LiteShell(
        navigation: navigation,
        pages: <LitePage>[
          LitePage(
            'archive',
            LiteTab.archive,
            (_) => Text(label),
            revision: revision,
          ),
        ],
      ),
    );

    await tester.pumpWidget(shell('旧内容', 1));
    expect(find.text('旧内容'), findsOneWidget);

    await tester.pumpWidget(shell('新内容', 2));
    await tester.pumpAndSettle();
    expect(find.text('旧内容'), findsNothing);
    expect(find.text('新内容'), findsOneWidget);
  });

  testWidgets('flight detail back defers removal until the reverse finishes', (
    tester,
  ) async {
    final navigation = LiteNavigation('archive');
    addTearDown(navigation.dispose);
    await tester.pumpWidget(_app(navigation));

    // [flight] 打开一个展开式详情（子树无落点钥匙 → 落点回退到面板，可跑完整流程）。
    navigation.openDetail(
      LiteDetailFlight(
        source: const LiteFlightSource(
          panel: Rect.fromLTWH(0, 500, 393, 40),
          cover: Rect.fromLTWH(20, 508, 38, 38),
          title: Rect.fromLTWH(70, 510, 120, 16),
          artist: Rect.fromLTWH(70, 528, 90, 10),
          song: SirenSong(
            id: 'nav-flight',
            title: '标题',
            artist: '艺术家',
            album: '',
            albumId: '',
            cover: '',
            sourceUrl: '',
            lyricUrl: '',
            durationMs: 60000,
          ),
        ),
        flightKeys: LiteSongFlightKeys(),
        // 真实调用方（lite_app）的接线：关闭纪元来自导航，倒放结束回调摘层。
        closeEpoch: navigation.flightCloseEpoch,
        onClosed: navigation.finishFlightClose,
        child: const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();
    expect(navigation.detail, isNotNull);
    expect(navigation.flightClosing, isFalse);
    // flight 浮层画在品牌栏**下方**：展开式详情打开时 RHINE LAB 照旧在，
    // 行入口的普通详情也保持同一形态（不再把顶栏抽掉）。
    expect(find.text('RHINE LAB'), findsOneWidget);

    // back() 命中 flight 详情：不摘层，转交倒放退场（关闭纪元递增）。
    navigation.back();
    expect(navigation.detail, isNotNull);
    expect(navigation.flightClosing, isTrue);

    // 倒放结束：flight 回调 finishFlightClose 真正摘层。
    await tester.pumpAndSettle();
    expect(navigation.detail, isNull);
    expect(navigation.flightClosing, isFalse);
    // 摘层后壳层恢复普通形态。
    expect(find.text('RHINE LAB'), findsOneWidget);
  });

  testWidgets('flight covers the page without hiding the source bars', (
    tester,
  ) async {
    final navigation = LiteNavigation('archive');
    addTearDown(navigation.dispose);
    await tester.pumpWidget(_app(navigation));
    await tester.pumpAndSettle();

    navigation.openDetail(
      LiteDetailFlight(
        source: const LiteFlightSource(
          panel: Rect.fromLTWH(0, 500, 393, 40),
          cover: Rect.fromLTWH(20, 508, 38, 38),
          title: Rect.fromLTWH(70, 510, 120, 16),
          artist: Rect.fromLTWH(70, 528, 90, 10),
          song: SirenSong(
            id: 'nav-flight-overlay',
            title: '标题',
            artist: '艺术家',
            album: '',
            albumId: '',
            cover: '',
            sourceUrl: '',
            lyricUrl: '',
            durationMs: 60000,
          ),
        ),
        flightKeys: LiteSongFlightKeys(),
        closeEpoch: navigation.flightCloseEpoch,
        onClosed: navigation.finishFlightClose,
        child: const SizedBox.expand(),
      ),
    );
    await tester.pump();

    // flight 自己负责透明表面的覆盖，壳层不能再给外层套一张不透明纸底。
    expect(find.byKey(const ValueKey<String>('detail-paper-0')), findsNothing);
    expect(find.text('档案列表'), findsOneWidget);
    expect(find.byKey(_bar), findsOneWidget);
    expect(find.text('ARCHIVE'), findsOneWidget);
    // 底栏和播放条本身不做额外透明度动画；淡出的是覆盖表面的 200ms
    // 渐实，底层元素在表面完全盖住前一直保留。
    expect(
      find.byKey(const ValueKey<String>('player-bar-flight-fade')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('bottom-nav-flight-fade')),
      findsNothing,
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester
          .widget<Opacity>(find.byKey(const ValueKey<String>('flight-surface')))
          .opacity,
      inExclusiveRange(0.1, 0.9),
    );
    expect(find.byKey(_bar), findsOneWidget);
    expect(find.text('ARCHIVE'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester
          .widget<Opacity>(find.byKey(const ValueKey<String>('flight-surface')))
          .opacity,
      1,
    );
    expect(find.byKey(_bar), findsOneWidget);
    expect(find.text('ARCHIVE'), findsOneWidget);
  });

  testWidgets('a detail pushed over flight keeps the settled flight mounted', (
    tester,
  ) async {
    final navigation = LiteNavigation('archive');
    addTearDown(navigation.dispose);
    await tester.pumpWidget(_app(navigation));

    navigation.openDetail(
      LiteDetailFlight(
        source: const LiteFlightSource(
          panel: Rect.fromLTWH(0, 500, 393, 40),
          cover: Rect.fromLTWH(20, 508, 38, 38),
          title: Rect.fromLTWH(70, 510, 120, 16),
          artist: Rect.fromLTWH(70, 528, 90, 10),
          song: SirenSong(
            id: 'nav-flight-queue',
            title: '标题',
            artist: '艺术家',
            album: '',
            albumId: '',
            cover: '',
            sourceUrl: '',
            lyricUrl: '',
            durationMs: 60000,
          ),
        ),
        flightKeys: LiteSongFlightKeys(),
        closeEpoch: navigation.flightCloseEpoch,
        onClosed: navigation.finishFlightClose,
        child: const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Opacity>(find.byKey(const ValueKey<String>('flight-surface')))
          .opacity,
      1,
    );

    // 播放详情上打开队列：下层 flight 只被 Offstage，不卸载。
    navigation.openDetail(const SizedBox.expand(key: _content));
    await tester.pumpAndSettle();
    expect(find.byKey(_content), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('flight-surface'), skipOffstage: false),
      findsOneWidget,
    );

    // 关闭队列的第一帧，落定的 flight 必须直接恢复为满覆盖表面。若下层被
    // 卸载后重建，新 flight 第一帧还没有实测矩形，`flight-surface` 会消失，
    // 随后从 0 再播一次入场动画。
    navigation.back();
    await tester.pump();
    expect(
      tester
          .widget<Opacity>(find.byKey(const ValueKey<String>('flight-surface')))
          .opacity,
      1,
    );
    await tester.pumpAndSettle();
    expect(navigation.detail, isA<LiteDetailFlight>());
  });

  testWidgets('slide detail back defers removal until the reverse finishes', (
    tester,
  ) async {
    final navigation = LiteNavigation('archive');
    addTearDown(navigation.dispose);
    await tester.pumpWidget(_app(navigation));

    navigation.openDetail(
      LiteDetailSlide(
        closeEpoch: navigation.slideCloseEpoch,
        onClosed: navigation.finishSlideClose,
        child: const SizedBox.expand(key: _content),
      ),
    );
    await tester.pumpAndSettle();
    expect(navigation.detail, isNotNull);
    expect(navigation.slideClosing, isFalse);
    // 推入/推回期间播放条保持可见，让露出的底层界面完整。
    expect(find.byKey(_bar), findsOneWidget);

    navigation.back();
    await tester.pump();
    expect(navigation.detail, isNotNull);
    expect(navigation.slideClosing, isTrue);
    expect(find.byKey(_bar), findsOneWidget);

    await tester.pumpAndSettle();
    expect(navigation.detail, isNull);
    expect(navigation.slideClosing, isFalse);
  });

  testWidgets('cover loading starts after a newly active page becomes idle', (
    tester,
  ) async {
    final LiteNavigation navigation = LiteNavigation('archive');
    addTearDown(navigation.dispose);
    final _CountingCache cache = _CountingCache();
    await tester.pumpWidget(
      MaterialApp(
        home: LiteShell(
          navigation: navigation,
          pages: <LitePage>[
            LitePage('archive', LiteTab.archive, (_) => const Text('档案')),
            LitePage(
              'search',
              LiteTab.search,
              (_) => Center(
                child: LiteCover(
                  cover: 'https://example.test/cover.jpg',
                  artCache: cache,
                  glyph: LiteGlyph.album,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    navigation.selectTab(LiteTab.search);
    await tester.pump();

    for (int i = 0; i < 31; i += 1) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(cache.requests, 0);
    // [motion] 换页动画（~280ms）里目标页随视口渐入才被构建，门控激活比
    // 瞬跳晚一帧；多泵几帧覆盖位移——空闲计时照样在激活后 500ms 放行。
    for (int i = 0; i < 3; i += 1) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(cache.requests, 1);
  });
}

Widget _app(LiteNavigation navigation) => MaterialApp(
  scrollBehavior: const LiteScrollBehavior(),
  home: LiteShell(
    navigation: navigation,
    playerBar: const SizedBox(height: litePlayerBarInset, key: _bar),
    pages: [
      LitePage('archive', LiteTab.archive, (_) => const Text('档案列表')),
      LitePage(
        'search',
        LiteTab.search,
        (_) => const Column(
          children: [
            TextField(),
            Expanded(child: SizedBox.expand()),
          ],
        ),
      ),
      LitePage('discover', LiteTab.discover, (_) => const Text('发现内容')),
      LitePage('settings', LiteTab.settings, (_) => const Text('设置内容')),
    ],
  ),
);

class _CountingCache extends BasicArtCache {
  _CountingCache()
    : super(directory: () async => null, workerFactory: () async => null);

  int requests = 0;

  @override
  Future<String?> localPath(
    String url, {
    BasicArtRequestPriority priority = BasicArtRequestPriority.visible,
    bool original = false,
  }) {
    requests++;
    return Future<String?>.value();
  }
}
