import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/siren_controller.dart';
import 'package:rhine_music_database/data/settings/basic_settings_port.dart';
import 'package:rhine_music_database/lite/app/lite_theme.dart';
import 'package:rhine_music_database/lite/pages/lite_settings_page.dart';
import 'package:rhine_music_database/lite/widgets/lite_controls.dart';
import 'package:rhine_music_database/platform/lyricon.dart';

import '../lite_test_audio.dart';

void main() {
  testWidgets('long read-only setting values stay inside the portrait row', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(393, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: LitePalette.light.theme(Brightness.light),
        home: const Scaffold(
          body: LiteSettingRow(
            title: '功能',
            value:
                'account · alternativeSource · categories · comments · detail · '
                'discover · likedAlbums · likedSongs · login · lyrics · mv',
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
  });

  test('Lite UI scale is clamped and snapped to 25 percent steps', () async {
    final BasicController controller = BasicController(
      audio: SilentLiteTestAudio(),
    );
    addTearDown(controller.dispose);
    final MemoryBasicSettingsPort port = MemoryBasicSettingsPort();
    final LiteSettingsController settings = LiteSettingsController(
      port: port,
      controller: controller,
    );
    addTearDown(settings.dispose);
    await settings.load();

    expect(settings.uiScale, 1);
    expect(await settings.setUiScale(312), isTrue);
    expect(settings.uiScale, 3);
    expect(await settings.setUiScale(62), isTrue);
    expect(settings.uiScale, .5);
    expect(port.values['${basicSettingsPreferencePrefix}lite-ui-scale'], '50');
    final LiteSettingsController reloaded = LiteSettingsController(
      port: port,
      controller: controller,
    );
    addTearDown(reloaded.dispose);
    await reloaded.load();
    expect(reloaded.uiScale, .5);
  });

  test('Lyricon is opt-in and restored only from the exact on value', () async {
    const String key = 'panel/lyricon-enabled';
    final _RecordingLyriconPort lyricon = _RecordingLyriconPort();
    final BasicController controller = BasicController(
      audio: SilentLiteTestAudio(),
      lyriconPort: lyricon,
    );
    addTearDown(controller.dispose);
    final MemoryBasicSettingsPort port = MemoryBasicSettingsPort();
    final LiteSettingsController settings = LiteSettingsController(
      port: port,
      controller: controller,
    );
    addTearDown(settings.dispose);
    await settings.load();
    expect(settings.lyriconEnabled, isFalse);
    expect(port.values, isNot(contains(key)));
    expect(lyricon.enabledChanges, isEmpty);

    port.values[key] = 'true';
    await settings.load();
    expect(settings.lyriconEnabled, isFalse);
    expect(lyricon.enabledChanges, isEmpty);

    expect(await settings.setLyriconEnabled(true), isTrue);
    expect(settings.lyriconEnabled, isTrue);
    expect(port.values[key], 'on');
    expect(lyricon.enabledChanges, <bool>[true]);

    final _RecordingLyriconPort relaunchedLyricon = _RecordingLyriconPort();
    final BasicController relaunchedController = BasicController(
      audio: SilentLiteTestAudio(),
    );
    addTearDown(relaunchedController.dispose);
    expect(relaunchedController.lyriconAvailable, isFalse);
    relaunchedController.attachLyricon(relaunchedLyricon);
    expect(relaunchedController.lyriconAvailable, isTrue);
    final LiteSettingsController relaunched = LiteSettingsController(
      port: port,
      controller: relaunchedController,
    );
    addTearDown(relaunched.dispose);
    await relaunched.load();
    expect(relaunched.lyriconEnabled, isTrue);
    expect(relaunchedLyricon.enabledChanges, <bool>[true]);

    port.failWrites = true;
    expect(await relaunched.setLyriconEnabled(false), isFalse);
    expect(relaunched.lyriconEnabled, isTrue);
    expect(port.values[key], 'on');
    expect(relaunchedLyricon.enabledChanges, <bool>[true]);

    port.failWrites = false;
    expect(await relaunched.setLyriconEnabled(false), isTrue);
    expect(relaunched.lyriconEnabled, isFalse);
    expect(port.values[key], 'off');
    expect(relaunchedLyricon.enabledChanges, <bool>[true, false]);
  });

  test('Lyricon preference cannot be applied without a port', () async {
    const String key = 'panel/lyricon-enabled';
    final BasicController controller = BasicController(
      audio: SilentLiteTestAudio(),
    );
    addTearDown(controller.dispose);
    final MemoryBasicSettingsPort port = MemoryBasicSettingsPort(
      values: <String, String>{key: 'on'},
    );
    final LiteSettingsController settings = LiteSettingsController(
      port: port,
      controller: controller,
    );
    addTearDown(settings.dispose);
    await settings.load();
    expect(settings.lyriconEnabled, isFalse);
    expect(await settings.setLyriconEnabled(true), isFalse);
    expect(await settings.setLyriconEnabled(false), isFalse);
    expect(port.values[key], 'on');
  });

  testWidgets('available Lyricon switch discloses the shared data', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(393, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _RecordingLyriconPort lyricon = _RecordingLyriconPort();
    final BasicController controller = BasicController(
      audio: SilentLiteTestAudio(),
      lyriconPort: lyricon,
    );
    addTearDown(controller.dispose);
    final MemoryBasicSettingsPort port = MemoryBasicSettingsPort();
    final LiteSettingsController settings = LiteSettingsController(
      port: port,
      controller: controller,
    );
    addTearDown(settings.dispose);
    await settings.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiteSettingsPage(
            controller: controller,
            descriptor: null,
            settings: settings,
            onAccount: () {},
            onPlugins: () {},
            onAudioSettings: () {},
            modeControl: null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Finder row = find.byKey(
      const ValueKey<String>('lite-setting-lyricon'),
    );
    await tester.scrollUntilVisible(row, 150);
    await tester.pumpAndSettle();
    final Finder toggle = find.byType(Switch);
    expect(find.text('Lyricon 外部歌词'), findsOneWidget);
    expect(
      find.text('供 HyperLyric 显示；开启后向系统歌词模块发送在播歌曲及歌词。'),
      findsOneWidget,
    );
    expect(tester.widget<Switch>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isTrue);
    expect(port.values['panel/lyricon-enabled'], 'on');
    expect(lyricon.enabledChanges, <bool>[true]);
  });

  testWidgets('settings use terminal cards, value boxes and drawn icons', (
    tester,
  ) async {
    final BasicController controller = BasicController(
      audio: SilentLiteTestAudio(),
    );
    addTearDown(controller.dispose);
    final MemoryBasicSettingsPort port = MemoryBasicSettingsPort(
      values: <String, String>{
        '${basicSettingsPreferencePrefix}theme': 'dark',
        '${basicSettingsPreferencePrefix}quality': 'lossless',
        '${basicSettingsPreferencePrefix}lite-ui-scale': '100',
        'panel/lyricon-enabled': 'on',
      },
      package: const BasicSettingsPackageInfo(
        packageName: 'rhine.music.database',
        versionName: '0.799.825',
        versionCode: 799825,
        debuggable: false,
      ),
    );
    final LiteSettingsController settings = LiteSettingsController(
      port: port,
      controller: controller,
    );
    addTearDown(settings.dispose);
    await settings.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiteSettingsPage(
            controller: controller,
            descriptor: null,
            settings: settings,
            onPlugins: () {},
            onAccount: () {},
            onAudioSettings: () {},
            modeControl: null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LiteSurfaceCard), findsOneWidget);
    expect(find.byType(LiteSettingRow), findsNWidgets(6));
    expect(find.byType(Card), findsNothing);
    expect(find.byType(ListTile), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.text('Lyricon 外部歌词'), findsNothing);
    expect(find.byType(Icon), findsNothing);
    expect(find.text('ACCESS / 音乐平台'), findsOneWidget);
    expect(find.text('终端偏好'), findsOneWidget);
    expect(find.text('高级音频设置'), findsOneWidget);
    expect(find.text('0.799.825'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('lite-setting-update')),
        matching: find.byType(LiteIcon),
      ),
      findsNothing,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('lite-setting-ui-scale')).hitTestable(),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('150%'));
    await tester.pumpAndSettle();
    expect(settings.uiScale, 1.5);
    expect(port.values['${basicSettingsPreferencePrefix}lite-ui-scale'], '150');
  });

  testWidgets('theme toggle keeps row structure during save (busy 窗口不闪变)', (
    tester,
  ) async {
    final BasicController controller = BasicController(
      audio: SilentLiteTestAudio(),
    );
    addTearDown(controller.dispose);
    final _GatedSettingsPort port = _GatedSettingsPort();
    final LiteSettingsController settings = LiteSettingsController(
      port: port,
      controller: controller,
    );
    addTearDown(settings.dispose);
    await settings.load();
    expect(controller.dark, isFalse);

    await tester.pumpWidget(
      MaterialApp(
        theme: LitePalette.light.theme(Brightness.light),
        home: Scaffold(
          body: LiteSettingsPage(
            controller: controller,
            descriptor: null,
            settings: settings,
            onPlugins: () {},
            onAudioSettings: () {},
            onAccount: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('亮色'), findsOneWidget);

    // 挂住写盘：点击后停在 busy 窗口里做断言。
    final Completer<void> gate = Completer<void>();
    port.gate = gate;
    await tester.tap(find.text('界面配色').hitTestable());
    await tester.pump();

    // busy 窗口里行结构必须原样：onTap 仍在（尾件值盒子、标题色都不闪变）。
    // 旧实现 busy 时把 onTap 翻 null，LiteSettingRow 尾件从「值盒子+箭头」
    // 整个换成纯文本，列表闪烁位移。
    final InkWell row = tester.widget<InkWell>(
      find
          .ancestor(of: find.text('界面配色'), matching: find.byType(InkWell))
          .first,
    );
    expect(row.onTap, isNotNull, reason: 'busy 窗口不得拆行结构');

    gate.complete();
    await tester.pumpAndSettle();
    expect(controller.dark, isTrue);
    expect(find.text('暗色'), findsOneWidget);
  });
}

/// 写盘可挂起的内存端口：把保存卡在 busy 窗口里做断言。
class _GatedSettingsPort extends MemoryBasicSettingsPort {
  _GatedSettingsPort();

  Completer<void>? gate;

  @override
  Future<bool> write(String key, String value) async {
    final Completer<void>? held = gate;
    if (held != null) {
      await held.future;
    }
    return super.write(key, value);
  }
}

class _RecordingLyriconPort implements LyriconPort {
  final List<bool> enabledChanges = <bool>[];

  @override
  Future<void> setEnabled(bool enabled) async {
    enabledChanges.add(enabled);
  }

  @override
  Future<void> setSong(Map<String, Object?>? song) async {}

  @override
  Future<void> setPlayback({
    required bool playing,
    required int positionMs,
  }) async {}
}
