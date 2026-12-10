import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rhine_music_database/basic/basic_models.dart';
import 'package:rhine_music_database/basic/platform_playback.dart';
import 'package:rhine_music_database/basic/siren_controller.dart';
import 'package:rhine_music_database/lite/pages/lite_player_page.dart';
import 'package:rhine_music_database/lite/widgets/lite_media_row.dart';
import 'package:rhine_music_database/platform/gallery.dart';

const SirenSong _songA = SirenSong(
  id: 'track-a',
  title: '曲目甲',
  artist: '歌手',
  album: '',
  albumId: '',
  cover: '',
  sourceUrl: '',
  lyricUrl: '',
  durationMs: 90000,
);

const SirenSong _songB = SirenSong(
  id: 'track-b',
  title: '曲目乙',
  artist: '歌手',
  album: '',
  albumId: '',
  cover: '',
  sourceUrl: '',
  lyricUrl: '',
  durationMs: 90000,
);

class _Audio implements BasicAudioPort {
  @override
  BasicAudioState get state => const BasicAudioState();

  @override
  void addListener(void Function(BasicAudioState) listener) {}

  @override
  void removeListener(void Function(BasicAudioState) listener) {}

  @override
  Future<void> prepare(String url, {required int generation}) async {}

  @override
  Future<void> play({required int generation}) async {}

  @override
  Future<void> pause({required int generation}) async {}

  @override
  Future<void> seekTo(double positionMs, {required int generation}) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

/// 快照控制器：update() 语义等同真实 _publish 的通知（页面只依赖 state）。
class _Controller extends BasicController {
  _Controller() : super(audio: _Audio());

  BasicViewState snapshot = const BasicViewState();

  /// [lyrics] 点行跳转/播放的记录（快照控制器无真实播放链路）。
  final List<double> seeks = <double>[];
  int playToggles = 0;

  @override
  BasicViewState get state => snapshot;

  @override
  Future<void> seekToFraction(double fraction) async {
    seeks.add(fraction);
  }

  @override
  Future<void> togglePlay() async {
    playToggles++;
  }

  void update(BasicViewState value) {
    snapshot = value;
    // 窄通道与真实 _publish 同步（进度/歌词行），歌词跳转检测依赖它。
    playbackPosition.value = (
      positionMs: value.positionMs,
      durationMs: value.durationMs,
    );
    lyricLineIndex.value = value.lyricIndex;
    notifyListeners();
  }
}

BasicViewState _playing(SirenSong song) =>
    BasicViewState(playingTrack: song, playing: true, song: song);

Widget _page(
  _Controller controller,
  SirenSong song, {
  required bool follow,
  VoidCallback? onOpenQueue,
  void Function(SirenSong song)? onOpenComments,
  VoidCallback? onOpenAudioSettings,
  GalleryPort? gallery,
}) => MaterialApp(
  home: Scaffold(
    body: LiteSongPage(
      controller: controller,
      song: song,
      followPlaying: follow,
      onOpenQueue: onOpenQueue,
      onOpenComments: onOpenComments,
      onOpenAudioSettings: onOpenAudioSettings,
      gallery: gallery ?? const GalleryPort(),
    ),
  ),
);

// [cover] 保存封面的测试素材：PNG/JPEG 魔数各一份（_sniffMime 只看魔数）。
final Uint8List _pngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, //
]);
final Uint8List _jpgBytes = Uint8List.fromList(<int>[
  0xFF, 0xD8, 0xFF, 0xE0, 9, 8, 7, //
]);

SirenSong _songWithCover(String id, String title, String cover) => SirenSong(
  id: id,
  title: title,
  artist: '歌手',
  album: '',
  albumId: '',
  cover: cover,
  sourceUrl: '',
  lyricUrl: '',
  durationMs: 90000,
);

/// 保存封面的假通道记录（一次保存一条）。
class _SavedImage {
  Uint8List? bytes;
  String? name;
  String? mime;
}

/// 注入假相册通道并登记捕获（返回 GalleryPort）。ok=false 模拟 native
/// 「返回空」失败（真实 native 失败走 PlatformException，Dart 侧同一收敛）。
GalleryPort _fakeGallery(_SavedImage saved, {bool ok = true}) {
  const MethodChannel channel = MethodChannel('test.rhine/gallery');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (MethodCall call) async {
        final Map<Object?, Object?> args =
            call.arguments as Map<Object?, Object?>;
        saved.bytes = args['bytes'] as Uint8List?;
        saved.name = args['name'] as String?;
        saved.mime = args['mime'] as String?;
        return ok ? 'content://media/saved' : null;
      });
  return GalleryPort(channel: channel);
}

void main() {
  testWidgets('跟随模式（播放条进入）：切歌时详情整体换曲', (tester) async {
    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    controller.update(_playing(_songA));
    await tester.pumpWidget(_page(controller, _songA, follow: true));
    expect(find.text('曲目甲'), findsOneWidget);

    // 播放器切到下一首：跟随详情换成新曲。
    controller.update(_playing(_songB));
    await tester.pumpAndSettle();
    expect(find.text('曲目乙'), findsOneWidget);
    expect(find.text('曲目甲'), findsNothing);
  });

  testWidgets('固定模式（点条目进入）：切歌不换详情', (tester) async {
    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    controller.update(_playing(_songA));
    await tester.pumpWidget(_page(controller, _songA, follow: false));
    expect(find.text('曲目甲'), findsOneWidget);

    // 播放器切到下一首：点条目进来的详情保持原曲（原逻辑）。
    controller.update(_playing(_songB));
    await tester.pumpAndSettle();
    expect(find.text('曲目甲'), findsOneWidget);
    expect(find.text('曲目乙'), findsNothing);
  });

  testWidgets('播放详情使用双行歌词摘要并提供五项底部工具', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    int queueOpens = 0;
    controller.update(
      const BasicViewState(
        playingTrack: _songA,
        song: _songA,
        playing: true,
        lyricIndex: 0,
        lyrics: <BasicLyricLine>[
          BasicLyricLine(startMs: 0, text: '第一句'),
          BasicLyricLine(startMs: 1000, text: '第二句'),
        ],
      ),
    );
    await tester.pumpWidget(
      _page(controller, _songA, follow: true, onOpenQueue: () => queueOpens++),
    );

    // 右上角的扩散波占位圆点已在产品里注释掉（lite_player_page.dart:457-466，
    // 提交 "添加顶部间距并注释掉占位圆点组件"），这里不再断言它存在。
    expect(
      find.byKey(const ValueKey<String>('lite-lyric-primary')),
      findsOneWidget,
    );
    expect(find.text('第一句'), findsOneWidget);
    // 当前句没有翻译时，第二行显示下一句原文。
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('lite-lyric-secondary')),
          )
          .data,
      '第二句',
    );
    expect(
      find.byKey(const ValueKey<String>('lite-toolbar-loop')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('lite-toolbar-comment')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('lite-toolbar-audio-settings')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('lite-toolbar-lyrics')),
      findsOneWidget,
    );
    expect(find.text('RHINE'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('lite-open-queue')));
    expect(queueOpens, 1);
  });

  testWidgets('评论入口携带当前展示曲目', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    final List<SirenSong> opened = <SirenSong>[];
    controller.update(_playing(_songA));
    await tester.pumpWidget(
      _page(controller, _songA, follow: true, onOpenComments: opened.add),
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('lite-toolbar-comment')),
    );
    // 跟随模式解析后的当前曲（playingTrack）作为评论归属。
    expect(opened.single.id, 'track-a');
  });

  testWidgets('高级音频设置入口触发回调', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    int opens = 0;
    controller.update(_playing(_songA));
    await tester.pumpWidget(
      _page(
        controller,
        _songA,
        follow: true,
        onOpenAudioSettings: () => opens++,
      ),
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('lite-toolbar-audio-settings')),
    );
    expect(opens, 1);
  });

  testWidgets('循环模式弹窗选择后落到播放器真值', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    controller.update(_playing(_songA));
    await tester.pumpWidget(_page(controller, _songA, follow: true));

    await tester.tap(find.byKey(const ValueKey<String>('lite-toolbar-loop')));
    await tester.pumpAndSettle();
    // 弹窗列出四个模式（与队列页顶部模式签同一份映射），当前项高亮由
    // state.queueMode 决定（播放器默认 'all'）。
    expect(find.text('顺序播放'), findsOneWidget);
    expect(find.text('列表循环'), findsOneWidget);
    expect(find.text('单曲循环'), findsOneWidget);
    expect(find.text('随机播放'), findsOneWidget);

    await tester.tap(find.text('随机播放'));
    await tester.pumpAndSettle();
    // 弹窗关闭且选择落到 MusicPlayer.mode——队列页签与实际播放顺序
    // （navigate）都读这份真值，联动由控制器通知保证。
    expect(find.text('顺序播放'), findsNothing);
    expect(controller.queueMode, 'shuffle');

    // 图标随模式切换（模拟 _publish 后 state 更新；快照控制器语义）。
    // 图标取自 lucide_icons，断言用同一份映射锁定。
    const Map<String, IconData> modeIcons = <String, IconData>{
      'off': LucideIcons.arrowRight,
      'all': LucideIcons.repeat,
      'one': LucideIcons.repeat1,
      'shuffle': LucideIcons.shuffle,
    };
    for (final MapEntry<String, IconData> entry in modeIcons.entries) {
      controller.update(_playing(_songA).copyWith(queueMode: entry.key));
      await tester.pumpAndSettle();
      final Icon icon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const ValueKey<String>('lite-toolbar-loop')),
          matching: find.byType(Icon),
        ),
      );
      expect(
        icon.icon,
        entry.value,
        reason: 'queueMode=${entry.key} 应显示 ${entry.value} 图标',
      );
      // 工具栏图标逻辑尺寸较常规（20）大 10%。
      expect(icon.size, 22);
    }
  });

  testWidgets('当前句有翻译时第二行优先显示翻译', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    controller.update(
      const BasicViewState(
        playingTrack: _songA,
        song: _songA,
        lyricIndex: 0,
        lyrics: <BasicLyricLine>[
          BasicLyricLine(startMs: 0, text: '原文', translation: '中文翻译'),
        ],
      ),
    );
    await tester.pumpWidget(_page(controller, _songA, follow: true));

    expect(find.text('原文'), findsOneWidget);
    expect(find.text('中文翻译'), findsOneWidget);
  });

  testWidgets('展开态焦点行的翻译与原文同强调', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    controller.update(
      const BasicViewState(
        playingTrack: _songA,
        song: _songA,
        playing: true,
        lyricIndex: 0,
        lyrics: <BasicLyricLine>[
          BasicLyricLine(startMs: 0, text: '原文', translation: '中文翻译'),
          BasicLyricLine(startMs: 10000, text: '第二句', translation: '第二译'),
        ],
      ),
    );
    await tester.pumpWidget(_page(controller, _songA, follow: true));

    await tester.tap(find.byKey(const ValueKey<String>('lite-toolbar-lyrics')));
    await tester.pumpAndSettle();

    // 焦点行（第 1 行）的翻译颜色与原文一致（ink）；非焦点行翻译保持弱化。
    final Text active = tester.widget<Text>(find.text('中文翻译'));
    final Text primary = tester.widget<Text>(find.text('原文'));
    expect(active.style!.color, primary.style!.color);
    final Text idle = tester.widget<Text>(find.text('第二译'));
    expect(idle.style!.color, isNot(primary.style!.color));
  });

  testWidgets('无歌词时歌词按钮不响应点击', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    controller.update(_playing(_songA));
    await tester.pumpWidget(_page(controller, _songA, follow: true));

    await tester.tap(find.byKey(const ValueKey<String>('lite-toolbar-lyrics')));
    await tester.pumpAndSettle();
    // 不展开歌词面板，摘要维持「暂无歌词」占位。
    expect(find.byType(ListView), findsNothing);
    expect(find.text('暂无歌词'), findsOneWidget);
  });

  testWidgets('歌词展开显示全部行并叠加磨砂遮罩，再点收起还原', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    controller.update(
      const BasicViewState(
        playingTrack: _songA,
        song: _songA,
        playing: true,
        lyricIndex: 0,
        lyrics: <BasicLyricLine>[
          BasicLyricLine(startMs: 0, text: '第一句'),
          BasicLyricLine(startMs: 1000, text: '第二句'),
          BasicLyricLine(startMs: 2000, text: '第三句'),
        ],
      ),
    );
    await tester.pumpWidget(_page(controller, _songA, follow: true));

    // 收起态：摘要只有当前句 + 下一句。
    expect(find.byType(ListView), findsNothing);
    expect(find.text('第三句'), findsNothing);

    await tester.tap(find.byKey(const ValueKey<String>('lite-toolbar-lyrics')));
    await tester.pumpAndSettle();
    // 展开态：整份歌词可滚动，摘要外的行淡入可见；封面叠上磨砂遮罩。
    expect(find.byType(ListView), findsOneWidget);
    expect(find.text('第三句'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('lite-toolbar-lyrics')));
    await tester.pumpAndSettle();
    // 反向：面板撤掉、遮罩消失，回到双行摘要。
    expect(find.byType(ListView), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.text('第三句'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('lite-lyric-primary')),
      findsOneWidget,
    );
  });

  testWidgets('点击歌词行跳转到对应位置并恢复播放', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    // 暂停态：点行后应先 seek 再恢复播放。
    controller.update(
      const BasicViewState(
        playingTrack: _songA,
        song: _songA,
        playing: false,
        durationMs: 90000,
        lyricIndex: 0,
        lyrics: <BasicLyricLine>[
          BasicLyricLine(startMs: 0, text: '第一句'),
          BasicLyricLine(startMs: 10000, text: '第二句'),
          BasicLyricLine(startMs: 20000, text: '第三句'),
        ],
      ),
    );
    await tester.pumpWidget(_page(controller, _songA, follow: true));

    await tester.tap(find.byKey(const ValueKey<String>('lite-toolbar-lyrics')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第二句'));
    await tester.pumpAndSettle();

    expect(controller.seeks.single, closeTo(10000 / 90000, 1e-9));
    expect(controller.playToggles, 1);
  });

  testWidgets('单行歌词展开后停在第 1 行', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    controller.update(
      const BasicViewState(
        playingTrack: _songA,
        song: _songA,
        playing: true,
        lyricIndex: 0,
        lyrics: <BasicLyricLine>[BasicLyricLine(startMs: 0, text: '唯一一句')],
      ),
    );
    await tester.pumpWidget(_page(controller, _songA, follow: true));

    await tester.tap(find.byKey(const ValueKey<String>('lite-toolbar-lyrics')));
    await tester.pumpAndSettle();
    // 不具备滚动条件（单行）：面板展开到第 1 行且停在顶部（对称 padding
    // 下偏移 0 即第 1 行正中）。
    expect(find.byType(ListView), findsOneWidget);
    expect(find.text('唯一一句'), findsOneWidget);
    final ScrollController scroll = tester
        .widget<ListView>(find.byType(ListView))
        .controller!;
    expect(scroll.offset, 0);
  });

  testWidgets('歌词滚动后 6 秒无操作自动回到当前行', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    controller.update(
      BasicViewState(
        playingTrack: _songA,
        song: _songA,
        playing: true,
        lyricIndex: 0,
        // 面板盖住整屏（除底部工具栏）后视口很高，行数要足够超出视口
        // 才有滚动余量。
        lyrics: <BasicLyricLine>[
          for (int i = 0; i < 20; i++)
            BasicLyricLine(startMs: i * 10000, text: '第${i + 1}句'),
        ],
      ),
    );
    await tester.pumpWidget(_page(controller, _songA, follow: true));

    await tester.tap(find.byKey(const ValueKey<String>('lite-toolbar-lyrics')));
    await tester.pumpAndSettle();
    final ScrollController scroll = tester
        .widget<ListView>(find.byType(ListView))
        .controller!;

    // 用户拖离当前行（当前行是第 1 行，滚动偏移应停在更下方）。
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));

    // 6 秒无操作：保持锁超时，自动回中当前行（第 1 行 → 偏移 0）。
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
  });

  testWidgets('外部 seek：位置突变解除保持锁，展开态跟随焦点行', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    controller.update(
      BasicViewState(
        playingTrack: _songA,
        song: _songA,
        playing: true,
        lyricIndex: 0,
        lyrics: <BasicLyricLine>[
          for (int i = 0; i < 20; i++)
            BasicLyricLine(startMs: i * 10000, text: '第${i + 1}句'),
        ],
      ),
    );
    await tester.pumpWidget(_page(controller, _songA, follow: true));

    await tester.tap(find.byKey(const ValueKey<String>('lite-toolbar-lyrics')));
    await tester.pumpAndSettle();
    final ScrollController scroll = tester
        .widget<ListView>(find.byType(ListView))
        .controller!;

    // 用户先拖离当前行，保持锁生效中。
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));

    // 外部 seek：进度突变到第 4 行（startMs 30s）——保持锁被解除，
    // 展开态回中焦点行（与缩小态摘要显示的行一致）。
    controller.update(
      BasicViewState(
        playingTrack: _songA,
        song: _songA,
        playing: true,
        lyricIndex: 3,
        positionMs: 31000,
        durationMs: 200000,
        lyrics: <BasicLyricLine>[
          for (int i = 0; i < 20; i++)
            BasicLyricLine(startMs: i * 10000, text: '第${i + 1}句'),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final double viewport = scroll.position.viewportDimension;
    // 用例歌词无翻译 → 行高取紧凑值 40（不给翻译行留高度，间距减半）；
    // 列表首部垫 2 行空白，歌词行 3 的实际位置 = (3 + 2) * 40。
    final double expected = ((3 + 2) * 40 - (viewport - 40) / 2).clamp(
      0.0,
      scroll.position.maxScrollExtent,
    );
    expect(scroll.offset, expected);
  });

  testWidgets('小屏封面动态避让：标题与底部控件留在视口内', (tester) async {
    tester.view.physicalSize = const Size(400, 560);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    controller.update(
      BasicViewState(
        playingTrack: _songA,
        song: _songA,
        playing: true,
        lyricIndex: 0,
        lyrics: <BasicLyricLine>[
          for (int i = 0; i < 3; i++)
            BasicLyricLine(startMs: i * 10000, text: '第${i + 1}句'),
        ],
      ),
    );
    await tester.pumpWidget(_page(controller, _songA, follow: true));
    await tester.pumpAndSettle();

    // 封面避让后列内在高度不超视口：标题在顶部之内，工具栏底部不越界。
    expect(
      tester.getRect(find.text(_songA.title)).top,
      greaterThanOrEqualTo(0),
    );
    expect(
      tester
          .getRect(find.byKey(const ValueKey<String>('lite-open-queue')))
          .bottom,
      lessThanOrEqualTo(560),
    );
  });

  testWidgets('seek 提交后 buffering 报 0：进度条保持目标不跳回 0', (tester) async {
    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    controller.update(
      BasicViewState(
        playingTrack: _songA,
        song: _songA,
        playing: true,
        positionMs: 20000,
        durationMs: 200000,
      ),
    );
    await tester.pumpWidget(_page(controller, _songA, follow: true));
    await tester.pump();

    // 初始位置 20s / 200s = 0.1。
    expect(
      tester.widget<Slider>(find.byType(Slider)).value,
      closeTo(0.1, 1e-6),
    );

    // 拖动松手（onChangeEnd 提交 seek），拖到右端落到目标。
    await tester.drag(find.byType(Slider), const Offset(600, 0));
    await tester.pump();
    expect(controller.seeks, isNotEmpty);
    final double submitted = controller.seeks.last;
    final Slider afterDrag = tester.widget<Slider>(find.byType(Slider));
    expect(afterDrag.value, closeTo(submitted, 1e-6));

    // 跳转过程中 buffering 且 native 短暂回报 0：进度条保持目标值，不归 0。
    controller.update(
      BasicViewState(
        playingTrack: _songA,
        song: _songA,
        playing: true,
        buffering: true,
        positionMs: 0,
        durationMs: 200000,
      ),
    );
    await tester.pump();
    expect(
      tester.widget<Slider>(find.byType(Slider)).value,
      closeTo(submitted, 1e-6),
    );

    // native 落点贴近目标（±600ms 窗口）：切回真实回报。
    controller.update(
      BasicViewState(
        playingTrack: _songA,
        song: _songA,
        playing: true,
        positionMs: 199700,
        durationMs: 200000,
      ),
    );
    await tester.pump();
    expect(
      tester.widget<Slider>(find.byType(Slider)).value,
      closeTo(199700 / 200000, 1e-3),
    );

    // 向后跳转：拖到最左端（目标 ≈ 0），缓冲期 native 先回报旧位置（接近
    // 目标之上）——不结算，进度条保持目标，不先跳回旧位置。
    await tester.drag(find.byType(Slider), const Offset(-600, 0));
    await tester.pump();
    expect(controller.seeks.length, greaterThan(1));
    final double backward = controller.seeks.last;
    controller.update(
      BasicViewState(
        playingTrack: _songA,
        song: _songA,
        playing: true,
        buffering: true,
        positionMs: 199700,
        durationMs: 200000,
      ),
    );
    await tester.pump();
    expect(
      tester.widget<Slider>(find.byType(Slider)).value,
      closeTo(backward, 1e-6),
    );
  });

  testWidgets('长按封面弹出保存按钮，点击其他区域取消', (tester) async {
    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    final SirenSong song = _songWithCover(
      'cover-a',
      '封面甲',
      UriData.fromBytes(_pngBytes, mimeType: 'image/png').toString(),
    );
    controller.update(_playing(song));
    await tester.pumpWidget(_page(controller, song, follow: true));
    await tester.pumpAndSettle();
    expect(find.text('保存封面'), findsNothing);

    await tester.longPress(find.byType(LiteCover));
    await tester.pumpAndSettle();
    expect(find.text('保存封面'), findsOneWidget);

    // 点击按钮以外任意区域（barrier）：取消，不触发保存。
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('保存封面'), findsNothing);
  });

  testWidgets('点击保存封面：写入通道收到封面字节与展示名', (tester) async {
    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    final _SavedImage saved = _SavedImage();
    final SirenSong song = _songWithCover(
      'cover-a',
      '封面甲',
      UriData.fromBytes(_pngBytes, mimeType: 'image/png').toString(),
    );
    controller.update(_playing(song));
    await tester.pumpWidget(
      _page(controller, song, follow: true, gallery: _fakeGallery(saved)),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.byType(LiteCover));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存封面'));
    await tester.pumpAndSettle();

    expect(saved.bytes, _pngBytes);
    expect(saved.mime, 'image/png');
    expect(saved.name, '歌手 - 封面甲');
    // 保存后弹层已关闭。
    expect(find.text('保存封面'), findsNothing);
  });

  testWidgets('弹层存续期间切歌：立即取消浮层且不触发保存', (tester) async {
    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    final _SavedImage saved = _SavedImage();
    final SirenSong songA = _songWithCover(
      'cover-a',
      '封面甲',
      UriData.fromBytes(_pngBytes, mimeType: 'image/png').toString(),
    );
    final SirenSong songB = _songWithCover(
      'cover-b',
      '封面乙',
      UriData.fromBytes(_jpgBytes, mimeType: 'image/jpeg').toString(),
    );
    controller.update(_playing(songA));
    await tester.pumpWidget(
      _page(controller, songA, follow: true, gallery: _fakeGallery(saved)),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.byType(LiteCover));
    await tester.pumpAndSettle();
    expect(find.text('保存封面'), findsOneWidget);

    // 弹层开着时切歌：浮层立即自动取消，保存不触发。
    controller.update(_playing(songB));
    await tester.pumpAndSettle();
    expect(find.text('封面乙'), findsOneWidget);
    expect(find.text('保存封面'), findsNothing);
    expect(saved.bytes, isNull);
  });

  testWidgets('保存失败：提示携带具体原因（通道失败）', (tester) async {
    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    final _SavedImage saved = _SavedImage();
    final SirenSong song = _songWithCover(
      'cover-a',
      '封面甲',
      UriData.fromBytes(_pngBytes, mimeType: 'image/png').toString(),
    );
    controller.update(_playing(song));
    await tester.pumpWidget(
      // 假通道返回 false：通道失败，提示应带上原因。
      _page(
        controller,
        song,
        follow: true,
        gallery: _fakeGallery(saved, ok: false),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(LiteCover));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存封面'));
    await tester.pumpAndSettle();
    expect(find.textContaining('封面保存失败：写入未完成'), findsOneWidget);
  });

  testWidgets('封面地址无法识别：提示带上来源原因', (tester) async {
    final _Controller controller = _Controller();
    addTearDown(controller.dispose);
    final _SavedImage saved = _SavedImage();
    final SirenSong song = _songWithCover('cover-x', '封面丙', 'not-a-url');
    controller.update(_playing(song));
    await tester.pumpWidget(
      _page(controller, song, follow: true, gallery: _fakeGallery(saved)),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(LiteCover));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存封面'));
    await tester.pumpAndSettle();
    expect(find.textContaining('封面保存失败：无法识别的封面地址'), findsOneWidget);
    expect(saved.bytes, isNull);
  });
}
