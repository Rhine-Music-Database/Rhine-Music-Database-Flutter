import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/platform_playback.dart';
import 'package:rhine_music_database/data/settings/basic_settings_port.dart';
import 'package:rhine_music_database/lite/audio/autoeq/lite_autoeq_catalog.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_dsp.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_link.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_models.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_ports.dart';
import 'package:rhine_music_database/lite/audio/pages/lite_audio_settings_page.dart';
import 'package:rhine_music_database/lite/audio/pages/lite_uac2_page.dart';
import 'package:rhine_music_database/lite/audio/widgets/lite_audio_controls.dart';
import 'package:rhine_music_database/lite/widgets/lite_controls.dart';

class _Audio implements BasicAudioPort, BasicAudioVolumePort {
  BasicAudioState _state = const BasicAudioState(playing: true);

  @override
  BasicAudioState get state => _state;

  @override
  void addListener(void Function(BasicAudioState) listener) {}

  @override
  void removeListener(void Function(BasicAudioState) listener) {}

  @override
  Future<void> prepare(String url, {required int generation}) async {}

  @override
  Future<void> play({required int generation}) async {
    _state = const BasicAudioState(playing: true);
  }

  @override
  Future<void> pause({required int generation}) async {
    _state = const BasicAudioState();
  }

  @override
  Future<void> seekTo(double positionMs, {required int generation}) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}

  @override
  Future<void> setVolume(double fraction) async {}
}

class _Dsp implements LiteAudioPort {
  LiteAudioEngine configured = LiteAudioEngine.androidManaged;
  int applyCount = 0;
  bool failUsb = false;

  @override
  Future<LiteEngineStatus> configureEngine(
    LiteAudioEngine engine, {
    String? deviceId,
  }) async {
    configured = engine;
    if (failUsb && engine == LiteAudioEngine.usbDac) {
      return LiteEngineStatus(
        engine: engine,
        error: 'USB 直传尚未激活，请先选择并授权 UAC2 设备',
      );
    }
    return LiteEngineStatus(
      engine: engine,
      active: true,
      deviceId: deviceId ?? '',
      sessionId: 1,
      lowLatency: engine == LiteAudioEngine.lowLatency,
    );
  }

  @override
  Future<int?> audioSessionId() async => 1;

  @override
  Future<LiteDspStatus> apply(LiteAudioPayload payload) async {
    applyCount++;
    return const LiteDspStatus(
      sessionId: 1,
      applied: <String>['图形均衡器'],
      skipped: <String>['卷积脉冲响应需要原生 DSP'],
    );
  }

  @override
  Future<void> release() async {}
}

class _Uac2 implements LiteUac2Port {
  List<LiteUac2Device> availableDevices = const <LiteUac2Device>[];
  LiteUac2Settings? settings;

  @override
  Future<List<LiteUac2Device>> devices() async => availableDevices;

  @override
  Future<bool> requestPermission(String deviceId) async => true;

  @override
  Future<LiteUac2Status> route(
    String deviceId,
    LiteUac2Settings settings,
  ) async {
    this.settings = settings;
    return LiteUac2Status(
      deviceId: deviceId,
      connected: true,
      active: true,
      state: LiteUac2State.streaming,
      routeLabel: '系统首选 USB 路由',
      volumeMode: LiteUac2VolumeMode.system,
      externalRoute: true,
    );
  }

  @override
  Future<LiteUac2Status> clearRoute() async => LiteUac2Status.disconnected;

  @override
  Future<bool> updateSettings(LiteUac2Settings settings) async {
    this.settings = settings;
    return true;
  }
}

LiteAudioLink _link({
  _Dsp? dsp,
  _Uac2? uac2,
  bool restorationModelAvailable = false,
}) {
  return LiteAudioLink(
    audio: _Audio(),
    storage: MemoryBasicSettingsPort(),
    dsp: dsp ?? _Dsp(),
    uac2: uac2 ?? _Uac2(),
    streamInfoPollingEnabled: false,
    restorationModelAvailable: restorationModelAvailable,
  );
}

Future<void> _tapTab(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).first);
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    360,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('audio page defaults to engine tab and keeps UAC2 entry', (
    WidgetTester tester,
  ) async {
    final LiteAudioLink link = _link();
    addTearDown(link.dispose);
    await link.load();
    await tester.runAsync(() async {
      await LiteAutoEqCatalog.instance.load();
      await LiteAutoEqCatalog.instance.brands();
    });
    await tester.pumpWidget(
      MaterialApp(home: LiteAudioSettingsPage(link: link)),
    );
    await tester.pumpAndSettle();
    expect(find.text('声学调音和音频链路'), findsOneWidget);
    expect(find.text('只在当前模式生效'), findsOneWidget);
    // 引擎区按结构断言：拆分后长句说明文字已移除，标题改成 '播放引擎'，
    // 三个引擎以 `lite-engine-<name>` 为 key（lite_audio_engine_section.dart:64-85）。
    expect(find.text('播放引擎'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('lite-engine-androidManaged')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('lite-engine-lowLatency')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('lite-engine-usbDac')),
      findsOneWidget,
    );
    // '自动启用 USB DAC' 已随拆分移到 UAC2 页（lite_uac2_page.dart:938 的
    // lite-uac2-auto-engage 行），不再出现在引擎 tab 上。
    expect(find.text('点击选择'), findsNothing);
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('lite-uac2-entry')),
    );
    expect(
      find.byKey(const ValueKey<String>('lite-uac2-entry')),
      findsOneWidget,
    );
  });

  testWidgets('audio restoration toggle is off and disabled without model', (
    WidgetTester tester,
  ) async {
    final LiteAudioLink link = _link(restorationModelAvailable: false);
    addTearDown(link.dispose);
    await link.load();
    await tester.pumpWidget(
      MaterialApp(home: LiteAudioSettingsPage(link: link)),
    );
    await tester.pumpAndSettle();
    final Finder toggle = find.byKey(
      const ValueKey<String>('lite-audio-restoration-toggle'),
    );
    await _scrollTo(tester, toggle);
    final LiteAudioToggleRow row = tester.widget<LiteAudioToggleRow>(toggle);
    expect(row.enabled, isFalse);
    expect(row.value, isFalse);
    expect(find.text('音频重构'), findsOneWidget);
    expect(find.text('高频重构'), findsOneWidget);
    expect(find.text('当前构建未包含音频重构模型，开关已锁定为关闭'), findsOneWidget);
    await tester.tap(toggle);
    await tester.pump(const Duration(milliseconds: 120));
    expect(link.config.audioRestoration.enabled, isFalse);
  });

  testWidgets('audio restoration toggle updates config when model exists', (
    WidgetTester tester,
  ) async {
    final LiteAudioLink link = _link(restorationModelAvailable: true);
    addTearDown(link.dispose);
    await link.load();
    await tester.pumpWidget(
      MaterialApp(home: LiteAudioSettingsPage(link: link)),
    );
    await tester.pumpAndSettle();
    final Finder toggle = find.byKey(
      const ValueKey<String>('lite-audio-restoration-toggle'),
    );
    await _scrollTo(tester, toggle);
    final LiteAudioToggleRow initial = tester.widget<LiteAudioToggleRow>(
      toggle,
    );
    expect(initial.enabled, isTrue);
    expect(initial.value, isFalse);
    await tester.tap(toggle);
    await tester.pump(const Duration(milliseconds: 120));
    expect(link.config.audioRestoration.enabled, isTrue);
  });

  testWidgets('failed USB warning stays on the USB engine row', (
    WidgetTester tester,
  ) async {
    final _Dsp dsp = _Dsp()..failUsb = true;
    final LiteAudioLink link = _link(dsp: dsp);
    addTearDown(link.dispose);
    await link.load();
    final Future<bool> update = link.update(
      link.config.copyWith(engine: LiteAudioEngine.usbDac),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(await update, isFalse);
    expect(link.config.engine, LiteAudioEngine.androidManaged);

    await tester.pumpWidget(
      MaterialApp(home: LiteAudioSettingsPage(link: link)),
    );
    await tester.pumpAndSettle();
    final Finder warning = find.text('USB 直传尚未激活，请先选择并授权 UAC2 设备');
    expect(warning, findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('lite-engine-usbDac')),
        matching: warning,
      ),
      findsOneWidget,
    );
    for (final LiteAudioEngine engine in <LiteAudioEngine>[
      LiteAudioEngine.androidManaged,
      LiteAudioEngine.lowLatency,
    ]) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey<String>('lite-engine-${engine.name}')),
          matching: warning,
        ),
        findsNothing,
      );
    }
  });

  testWidgets('EQ tab exposes graph, presets, preamp, tone and 10 bands', (
    WidgetTester tester,
  ) async {
    final LiteAudioLink link = _link();
    addTearDown(link.dispose);
    await link.load();
    await tester.pumpWidget(
      MaterialApp(home: LiteAudioSettingsPage(link: link)),
    );
    await tester.pumpAndSettle();
    await _tapTab(tester, 'EQ');
    expect(find.text('前置放大'), findsOneWidget);
    expect(find.text('启用均衡器'), findsOneWidget);
    expect(find.text('低音增强'), findsOneWidget);
    expect(find.byType(LiteAudioEqGraph), findsOneWidget);
    await tester.tap(find.text('低音增强'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(link.config.eq.enabled, isTrue);
    expect(link.config.graphicEq.first, 6);
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('lite-tone-low')),
    );
    expect(find.byKey(const ValueKey<String>('lite-tone-mid')), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('lite-tone-high')),
      findsOneWidget,
    );
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('lite-graphic-eq-9')),
    );
    expect(
      find.byKey(const ValueKey<String>('lite-graphic-eq-0')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('lite-graphic-eq-9')),
      findsOneWidget,
    );
  });

  testWidgets('dynamics exposes all compressor and limiter parameters', (
    WidgetTester tester,
  ) async {
    final LiteAudioLink link = _link();
    addTearDown(link.dispose);
    await link.load();
    await tester.pumpWidget(
      MaterialApp(home: LiteAudioSettingsPage(link: link)),
    );
    await tester.pumpAndSettle();
    await _tapTab(tester, 'Dynamics');
    expect(find.text('限制器'), findsOneWidget);
    expect(find.text('启用压缩器'), findsOneWidget);
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('lite-compressor-makeup')),
    );
    expect(find.text('补偿增益'), findsOneWidget);
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('lite-limiter-release')),
    );
    expect(find.text('阈值'), findsOneWidget);
    expect(find.text('输入增益'), findsOneWidget);
    expect(find.text('输出上限'), findsOneWidget);
    expect(find.text('释放时间'), findsWidgets);
  });

  testWidgets('AutoEQ search applies the exact native parametric profile', (
    WidgetTester tester,
  ) async {
    final LiteAudioLink link = _link();
    addTearDown(link.dispose);
    await link.load();
    await tester.pumpWidget(
      MaterialApp(home: LiteAudioSettingsPage(link: link)),
    );
    await tester.pumpAndSettle();
    await _tapTab(tester, 'EQ');
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('lite-autoeq-entry')),
    );
    await tester.tap(find.byKey(const ValueKey<String>('lite-autoeq-entry')));
    for (
      int attempt = 0;
      attempt < 20 &&
          find
              .byKey(const ValueKey<String>('lite-autoeq-search'))
              .evaluate()
              .isEmpty;
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.byKey(const ValueKey<String>('lite-autoeq-search')),
      findsOneWidget,
    );
    for (
      int attempt = 0;
      attempt < 20 &&
          !tester
              .widget<TextField>(
                find.byKey(const ValueKey<String>('lite-autoeq-search')),
              )
              .enabled!;
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('lite-autoeq-search')),
          )
          .enabled,
      isTrue,
    );
    await tester.showKeyboard(
      find.byKey(const ValueKey<String>('lite-autoeq-search')),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey<String>('lite-autoeq-search')),
      'Moondrop Blessing 3',
    );
    await tester.pump();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('lite-autoeq-search')),
          )
          .controller!
          .text,
      'Moondrop Blessing 3',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final Finder result = find.byKey(
      const ValueKey<String>('lite-autoeq-result-moondropblessing3'),
    );
    expect(result, findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.ensureVisible(result);
    await tester.pump(const Duration(milliseconds: 100));
    expect(result.hitTestable(), findsOneWidget);
    final Finder apply = find.byKey(
      const ValueKey<String>('lite-autoeq-apply-moondropblessing3'),
    );
    await tester.ensureVisible(apply);
    expect(apply.hitTestable(), findsOneWidget);
    await tester.tap(apply);
    await tester.pump();
    expect(tester.widget<LiteTerminalButton>(apply).onPressed, isNull);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('lite-autoeq-search')),
      findsNothing,
    );
    for (
      int attempt = 0;
      attempt < 20 && link.config.eq.autoEq == null;
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(link.config.eq.enabled, isTrue);
    expect(link.config.eq.autoEq?.id, 'moondropblessing3');
    expect(link.config.eq.preampDb, link.config.eq.autoEq!.preampDb);
    expect(link.config.graphicEq, List<double>.filled(10, 0));
    expect(find.text('Moondrop Blessing 3'), findsOneWidget);
  });

  testWidgets('FX tab exposes all nine parameters and convolver interface', (
    WidgetTester tester,
  ) async {
    final LiteAudioLink link = _link();
    addTearDown(link.dispose);
    await link.load();
    await tester.pumpWidget(
      MaterialApp(home: LiteAudioSettingsPage(link: link)),
    );
    await tester.pumpAndSettle();
    await _tapTab(tester, 'FX');
    expect(find.text('启用 FX'), findsOneWidget);
    for (final String title in <String>[
      // 拆分后文案收短：左右平衡→平衡、节拍倍率→速度、高频阻尼→阻尼、
      // 滤波频率→滤波、空间大小→空间、湿声混合→混合、立体声宽度→宽度
      // （lite_audio_fx_section.dart:84-188）。
      '平衡',
      '速度',
      '阻尼',
      '滤波',
      '延迟',
      '空间',
      '反馈',
      '宽度',
    ]) {
      await _scrollTo(tester, find.text(title));
      expect(find.text(title), findsOneWidget);
    }
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('lite-convolver-mix')),
    );
    expect(find.text('卷积脉冲响应'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('lite-convolver-path')),
      findsOneWidget,
    );
  });

  testWidgets('AutoEQ dialog fits a compact phone viewport', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final LiteAudioLink link = _link();
    addTearDown(link.dispose);
    await link.load();
    await tester.runAsync(() async {
      await LiteAutoEqCatalog.instance.load();
      await LiteAutoEqCatalog.instance.brands();
    });
    await tester.pumpWidget(
      MaterialApp(home: LiteAudioSettingsPage(link: link)),
    );
    await tester.pumpAndSettle();
    await _tapTab(tester, 'EQ');
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('lite-autoeq-entry')),
    );
    await tester.tap(find.byKey(const ValueKey<String>('lite-autoeq-entry')));
    for (
      int attempt = 0;
      attempt < 20 &&
          find
              .byKey(const ValueKey<String>('lite-autoeq-search'))
              .evaluate()
              .isEmpty;
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.byKey(const ValueKey<String>('lite-autoeq-search')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('volume tab explains gain, anti-clipping and manual fade', (
    WidgetTester tester,
  ) async {
    final LiteAudioLink link = _link();
    addTearDown(link.dispose);
    await link.load();
    await tester.pumpWidget(
      MaterialApp(home: LiteAudioSettingsPage(link: link)),
    );
    await tester.pumpAndSettle();
    await _tapTab(tester, 'Volume');
    // '补偿增益' 属于 Dynamics tab（`lite-compressor-makeup` 行），不在 Volume。
    expect(find.text('扩展'), findsOneWidget);
    expect(find.text('音量增强'), findsOneWidget);
    expect(find.text('防止削波'), findsOneWidget);
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('lite-fade-duration')),
    );
    expect(find.text('暂停时淡入淡出'), findsOneWidget);
  });

  testWidgets('UAC2 page covers device format experimental and advanced tabs', (
    WidgetTester tester,
  ) async {
    final LiteAudioLink link = _link();
    addTearDown(link.dispose);
    await link.load();
    await tester.pumpWidget(MaterialApp(home: LiteUac2Page(link: link)));
    await tester.pumpAndSettle();
    expect(find.text('USB 音频'), findsWidgets);
    expect(find.text('设备信息'), findsOneWidget);
    expect(find.text('未检测到 USB 音频输出'), findsOneWidget);

    await _tapTab(tester, '格式');
    expect(find.text('音频格式'), findsOneWidget);
    expect(find.text('最高质量'), findsOneWidget);
    expect(find.text('兼容模式'), findsOneWidget);
    expect(find.text('自定义'), findsOneWidget);
    expect(find.text('选择“自定义”策略后可编辑'), findsOneWidget);

    await tester.tap(find.text('自定义'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('lite-uac2-custom-format')),
    );
    await tester.pumpAndSettle();
    expect(find.text('自定义音频格式'), findsOneWidget);
    expect(find.text('DSD 格式'), findsNothing);
    expect(find.text('原生 DSD'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await _tapTab(tester, '实验');
    expect(find.text('实验性'), findsOneWidget);
    expect(find.text('DSD 输出模式'), findsOneWidget);
    expect(find.text('432 Hz 调音'), findsOneWidget);
    expect(find.text('DSD 格式'), findsNothing);

    await _tapTab(tester, '高级');
    expect(find.text('USB 输出策略'), findsOneWidget);
    expect(find.text('Bit-perfect 策略'), findsOneWidget);
    expect(find.text('旁路软件 DSP'), findsOneWidget);
    expect(find.text('自动启用 USB DAC'), findsOneWidget);
    expect(find.text('缓冲帧数'), findsNothing);
    expect(find.text('缓冲队列'), findsNothing);
    expect(find.text('连接超时'), findsNothing);
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('lite-uac2-developer')),
    );
    expect(find.text('开发者诊断'), findsOneWidget);
  });
}
