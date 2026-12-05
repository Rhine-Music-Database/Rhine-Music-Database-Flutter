import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_app.dart';
import 'package:rhine_music_database/basic/basic_hud.dart';
import 'package:rhine_music_database/basic/basic_hud_resources.dart';
import 'package:rhine_music_database/basic/basic_models.dart';
import 'package:rhine_music_database/basic/basic_settings_portrait.dart';
import 'package:rhine_music_database/basic/basic_settings_store.dart';
import 'package:rhine_music_database/basic/platform_playback.dart';
import 'package:rhine_music_database/basic/siren_controller.dart';
import 'package:rhine_music_database/hud/modals/disc_warning_modal.dart';

/// 本文件钉住「检索结果行 → 打开曲目」这条异步路径与页面切换之间的竞态。
///
/// 现象（用户报的偶发）：在搜索结果页点一首歌之后，底栏有时仍停在「资料库」，
/// 没有跟着页面走。根因不在底栏本身——底栏的高亮是**每页绘制时写死**的
/// （`basic_hud.dart:1214/1493/1547/1576`），页面归属由 `_modal` 决定；
/// 所以「底栏停在资料库」等价于 `_modal` 被清空了。
///
/// 清空点在 `basic_app.dart:5215`：`openRemoteSong(index).then(...)` 成功后无条件
/// `_setModal('')`。而 `openRemoteSong`（`siren_controller.dart:2114`）中间有一次
/// `await gateway.playback(...)` 网络请求——等待期内用户完全可以离开再回到检索页，
/// 那时这条迟到回调仍会把**当前**页面收掉，看起来就是「底栏卡在资料库」。
///
/// 修复口径：迟到回调只允许收起**它自己打开时的那一层**（发起时 `_modal == 'search'`
/// 才收），不得改动用户后来切到的页面；同时正常路径必须照旧（检索页还开着时点行，
/// 打开成功就要收起检索页，否则界面停在检索页像「点了没反应」）。
void main() {
  group('检索行打开与页面切换的竞态', () {
    late _RaceController controller;
    late _FakeAudio audio;

    Future<void> pumpShell(WidgetTester tester) async {
      controller = _RaceController(audio: audio = _FakeAudio())
        // 不是 const：曲目要带 albumId，`music:album-info` 才算「有专辑可看」。
        ..stateOverride = BasicViewState(
          phase: BasicPhase.library,
          catalogLoaded: true,
          query: '塞壬',
          searchKind: 'song',
          searchRemote: true,
          searchTotal: 1,
          searchStatus: '找到 1 条结果',
          song: SirenSong(
            id: 's1',
            title: '第一首',
            artist: '塞壬唱片',
            album: '专辑一',
            albumId: 'album-1',
            cover: '',
            sourceUrl: '',
            lyricUrl: '',
            durationMs: 180000,
          ),
          searchRows: <Map<String, Object?>>[
            <String, Object?>{
              'kind': 'song',
              'title': '第一首',
              'id': 's1',
              'artist': '塞壬唱片',
              'durationMs': 180000,
            },
            <String, Object?>{
              'kind': 'playlist',
              'title': '歌单一',
              'id': 'p1',
              'trackCount': 2,
            },
          ],
        );
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        BasicApp(
          controller: controller,
          audio: audio,
          bundle: _StubGlyphBundle(),
          settingsPort: MemoryBasicSettingsPort(),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(BasicHudSurface), findsOneWidget);
    }

    /// 在「非 Android」平台语义下跑竖屏测试：QtSceneView 因此走可见说明分支。
    ///
    /// 恢复必须用 try/finally 而不是 addTearDown——框架的
    /// `debugAssertAllFoundationVarsUnset` 在测试体结束的同一帧就跑，
    /// 比 tearDown 早，留着未恢复会被判成「测试改了 debug 变量」。
    Future<void> portraitTest(
      WidgetTester tester,
      Future<void> Function() body,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await body();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }

    BasicHudSurface surface(WidgetTester tester) =>
        tester.widget<BasicHudSurface>(find.byType(BasicHudSurface));

    void fire(WidgetTester tester, String action) =>
        surface(tester).onAction(action);

    /// 设置项动作不走 `surface.onAction`（那条是 HUD 画布的动作分发），而是由竖屏
    /// 设置页自己回灌宿主，所以测试直接从页面 widget 身上取回调。
    void settingsAction(WidgetTester tester, String action) =>
        tester
            .widget<BasicPortraitSettingsPage>(
              find.byType(BasicPortraitSettingsPage),
            )
            .onAction(action);

    testWidgets(
      '网络等待期内用户重进检索页：迟到回调不许把检索页收掉',
      (WidgetTester tester) => portraitTest(tester, () async {
        await pumpShell(tester);

        // 1. 进检索页。
        fire(tester, 'search');
        await tester.pump();
        expect(surface(tester).modal, 'search');

        // 2. 点第一条结果：动作先落到 controller，播放地址还没回来。
        fire(tester, 'music:search-open:0');
        await tester.pump();
        expect(controller.opened, <int>[0], reason: '行点击必须真的去要播放地址');

        // 3. 等待期用户返回主页，随后又进了检索页（界面这一刻确实是检索页）。
        fire(tester, 'close-modal');
        await tester.pump();
        expect(surface(tester).modal, '');
        fire(tester, 'search');
        await tester.pump();
        expect(surface(tester).modal, 'search');

        // 4. 第一条的网络终于回来了。
        controller.playback.complete('');
        await tester.pump();
        await tester.pump();

        // 这条回调属于上一次打开：它无权改动用户当前的层。
        expect(
          surface(tester).modal,
          'search',
          reason: '迟到回调把刚打开的检索页收掉，用户看到的就是「底栏跳回资料库」',
        );
      }),
    );

    testWidgets(
      '检索页仍开着时打开成功：照旧收起检索页让详情上屏',
      (WidgetTester tester) => portraitTest(tester, () async {
        await pumpShell(tester);

        fire(tester, 'search');
        await tester.pump();
        fire(tester, 'music:search-open:0');
        await tester.pump();
        expect(surface(tester).modal, 'search');

        controller.playback.complete('');
        await tester.pump();
        await tester.pump();

        // 正常语义不能被修过头：检索页还开着时，打开成功就必须收起来。
        expect(surface(tester).modal, '');
      }),
    );

    testWidgets(
      '等待期内用户切到别的弹层：迟到回调不许关掉那个弹层',
      (WidgetTester tester) => portraitTest(tester, () async {
        await pumpShell(tester);

        fire(tester, 'search');
        await tester.pump();
        fire(tester, 'music:search-open:0');
        await tester.pump();

        fire(tester, 'settings');
        await tester.pump();
        expect(surface(tester).modal, 'settings');

        controller.playback.complete('');
        await tester.pump();
        await tester.pump();

        expect(
          surface(tester).modal,
          'settings',
          reason: '设置页不是这次打开动作打开的，迟到回调不该把它一起收掉',
        );
      }),
    );

    testWidgets(
      '歌单行的等待期同样受保护：迟到回调不许收掉重进的检索页',
      (WidgetTester tester) => portraitTest(tester, () async {
        await pumpShell(tester);

        fire(tester, 'search');
        await tester.pump();
        fire(tester, 'music:search-playlist:p1');
        await tester.pump();
        expect(controller.openedPlaylists, <String>['p1']);

        fire(tester, 'close-modal');
        await tester.pump();
        fire(tester, 'search');
        await tester.pump();
        expect(surface(tester).modal, 'search');

        controller.playlistOpen.complete('已打开：歌单一');
        await tester.pump();
        await tester.pump();

        expect(
          surface(tester).modal,
          'search',
          reason: 'enterRemotePlaylist 的迟到回调同样只许收起自己发起时那一层',
        );
      }),
    );

    testWidgets(
      '专辑信息的等待期同样受保护：迟到的回调不许抢占用户当前页面',
      (WidgetTester tester) => portraitTest(tester, () async {
        await pumpShell(tester);

        fire(tester, 'music:album-info');
        await tester.pump();

        fire(tester, 'settings');
        await tester.pump();
        expect(surface(tester).modal, 'settings');

        controller.albumInfo.complete();
        await tester.pump();
        await tester.pump();

        expect(
          surface(tester).modal,
          'settings',
          reason: 'openAlbumInfo 迟到返回时用户已经离开详情页，不该被换成专辑信息页',
        );
      }),
    );

    testWidgets(
      '唱片旋转的风险确认在正常路径上照旧弹出',
      (WidgetTester tester) => portraitTest(tester, () async {
        await pumpShell(tester);

        fire(tester, 'settings');
        await tester.pump();
        expect(surface(tester).modal, 'settings');

        settingsAction(tester, 'disc-rotation');
        await tester.pump();

        // 先钉住「这条链真的会请求风险窗」，否则下面那条竞态测试可能空转。
        expect(surface(tester).modal, DiscWarningModal.kind);
      }),
    );

    testWidgets(
      '设置写盘期间用户关掉设置：迟到的风险确认不许重新弹出来',
      (WidgetTester tester) => portraitTest(tester, () async {
        await pumpShell(tester);

        fire(tester, 'settings');
        await tester.pump();

        // 同一帧内：先发出设置动作（异步写盘），用户立刻关掉设置回到页面。
        settingsAction(tester, 'disc-rotation');
        fire(tester, 'close-modal');
        await tester.pump();
        await tester.pump();

        expect(
          surface(tester).modal,
          '',
          reason: '用户已经退出设置，迟到的风险确认不该把弹层重新拉起来',
        );
      }),
    );

    testWidgets(
      '等待期内切走：失败的提示也不许挂到用户现在的页面上',
      (WidgetTester tester) => portraitTest(tester, () async {
        await pumpShell(tester);

        fire(tester, 'search');
        await tester.pump();
        fire(tester, 'music:search-open:0');
        await tester.pump();

        fire(tester, 'settings');
        await tester.pump();
        expect(surface(tester).modal, 'settings');

        controller.playback.complete('播放地址获取失败');
        await tester.pump();
        await tester.pump();

        expect(find.text('播放地址获取失败'), findsNothing);
        expect(surface(tester).modal, 'settings');
      }),
    );

    testWidgets(
      '等待期内没切走：失败提示照旧显示（别把提示一起修没了）',
      (WidgetTester tester) => portraitTest(tester, () async {
        await pumpShell(tester);

        fire(tester, 'search');
        await tester.pump();
        fire(tester, 'music:search-open:0');
        await tester.pump();

        controller.playback.complete('播放地址获取失败');
        await tester.pump();
        await tester.pump();

        expect(find.text('播放地址获取失败'), findsOneWidget);
        // 失败不收层：用户还看得见检索页，可以再点一次。
        expect(surface(tester).modal, 'search');
      }),
    );
  });
}

/// 播放地址可控的 controller 替身：`openRemoteSong` 停在 [playback] 上，
/// 由测试决定「网络什么时候回来、回什么」。
class _RaceController extends BasicController {
  _RaceController({required _FakeAudio audio}) : super(audio: audio);

  final Completer<String> playback = Completer<String>();
  final List<int> opened = <int>[];

  final Completer<String> playlistOpen = Completer<String>();
  final List<String> openedPlaylists = <String>[];
  BasicViewState? stateOverride;

  final Completer<void> albumInfo = Completer<void>();
  bool albumInfoOpened = false;

  @override
  bool get albumInfoActive => albumInfoOpened;

  @override
  String get albumInfoStatus => albumInfoOpened ? '已打开：专辑一' : '';

  @override
  Future<void> openAlbumInfo({
    String albumId = '',
    String title = '',
    String artist = '',
    String cover = '',
  }) async {
    await albumInfo.future;
    albumInfoOpened = true;
    notifyListeners();
  }

  @override
  BasicViewState get state => stateOverride ?? super.state;

  @override
  Future<void> boot() async {}

  @override
  Future<String> openRemoteSong(int index) {
    opened.add(index);
    return playback.future;
  }

  @override
  Future<String> enterRemotePlaylist(
    BasicLocalPlaylist playlist, {
    String kind = 'playlist',
    String cover = '',
  }) {
    openedPlaylists.add(playlist.id);
    return playlistOpen.future.then((String notice) {
      // 真实 controller 成功时会把目录建好，宿主正是靠 `state.directory != null`
      // 判断「这次真的进了目录、该收起检索页」。
      stateOverride = stateOverride?.copyWith(directory: openedDirectory);
      return notice;
    });
  }

  /// 打开歌单后 controller 建出的目录（只用来让宿主走到收层那一步）。
  static const BasicDirectory openedDirectory = BasicDirectory(
    provider: 'siren',
    kind: 'playlist',
    id: 'p1',
    key: 'p1:0',
    title: '歌单一',
    artist: '',
    cover: '',
    description: '',
    trackCount: 0,
    songs: <SirenSong>[],
    ids: <String>[],
    cursor: 0,
    index: 0,
  );
}

/// 只记录、不碰平台的音频端口。
class _FakeAudio implements BasicAudioPort {
  final List<void Function(BasicAudioState)> _listeners =
      <void Function(BasicAudioState)>[];
  final BasicAudioState _state = BasicAudioState.idle;

  @override
  BasicAudioState get state => _state;

  @override
  void addListener(void Function(BasicAudioState) listener) =>
      _listeners.add(listener);

  @override
  void removeListener(void Function(BasicAudioState) listener) =>
      _listeners.remove(listener);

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

/// 字形表桩：字体文件一律缺失（与 basic_app_test / runtime_startup_test 同款）。
class _StubGlyphBundle extends AssetBundle {
  static const String _glyphTable =
      '{"light":{"units":1000,"ascent":1044,"descent":-282,"glyphs":{}}}';

  @override
  Future<ByteData> load(String key) async {
    throw FlutterError('测试资源包没有字体文件 $key');
  }

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    if (key == basicGlyphTableAsset) {
      return _glyphTable;
    }
    if (key == basicLetteringAsset) {
      return '{}';
    }
    throw FlutterError('测试资源包缺少 $key');
  }
}
