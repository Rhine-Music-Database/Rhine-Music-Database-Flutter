import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rhine_music_database/basic/platform_playback.dart';
import 'package:rhine_music_database/core/mode/mode_store.dart';
import 'package:rhine_music_database/data/settings/basic_settings_port.dart';
import 'package:rhine_music_database/entry/platform_entry.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_dsp.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_models.dart';
import 'package:rhine_music_database/platform/media_session.dart';
import 'package:rhine_music_database/platform/capability_matrix.dart';
import 'package:rhine_music_database/platform/ohos_platform_services.dart';
import 'package:rhine_music_database/platform/linux_full_mode.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Store implements ModeStore {
  _Store(this.selection);

  ModeSelection selection;
  final List<RhineMode> writes = <RhineMode>[];

  @override
  Future<ModeSelection> read() async => selection;

  @override
  Future<void> write(RhineMode mode) async {
    writes.add(mode);
    selection = switch (mode) {
      RhineMode.full => ModeSelection.full,
      RhineMode.lite => ModeSelection.lite,
    };
  }
}

class _FullMode implements LinuxFullModePort {
  int launches = 0;

  @override
  Future<void> launch() async {
    launches += 1;
  }
}

class _RecordingStreamHandler extends MockStreamHandler {
  int listens = 0;
  int cancels = 0;
  MockStreamHandlerEventSink? _sink;

  @override
  void onListen(Object? arguments, MockStreamHandlerEventSink events) {
    listens += 1;
    _sink = events;
  }

  @override
  void onCancel(Object? arguments) {
    cancels += 1;
    _sink = null;
  }

  void emit(Object? value) => _sink?.success(value);
}

Widget _stub(String label) => MaterialApp(home: Text(label));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel platform = MethodChannel(ohosPlatformChannelName);
  const MethodChannel launch = MethodChannel('rhine.music/launch');
  late TestDefaultBinaryMessenger messenger;

  setUp(() {
    messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(platform, null);
    messenger.setMockMethodCallHandler(launch, null);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(platform, null);
    messenger.setMockMethodCallHandler(launch, null);
  });

  test('OHOS mode store round-trips the shared preference key', () async {
    messenger.setMockMethodCallHandler(launch, (MethodCall call) async {
      if (call.method == 'read') {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        return prefs.getString(SharedPreferencesModeStore.modePreferenceKey) ??
            'missing';
      }
      return null;
    });
    SharedPreferences.setMockInitialValues(<String, Object>{});
    const OhosModeStore store = OhosModeStore();

    expect(await store.read(), ModeSelection.missing);
    await store.write(RhineMode.full);
    expect(await store.read(), ModeSelection.full);
    await store.write(RhineMode.lite);
    expect(await store.read(), ModeSelection.lite);
  });

  test('OHOS mode store treats an unknown preference as invalid', () async {
    messenger.setMockMethodCallHandler(launch, (MethodCall call) async {
      if (call.method == 'read') {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        return prefs.getString(SharedPreferencesModeStore.modePreferenceKey) ??
            'missing';
      }
      return null;
    });
    SharedPreferences.setMockInitialValues(<String, Object>{
      SharedPreferencesModeStore.modePreferenceKey: 'other',
    });
    expect(await const OhosModeStore().read(), ModeSelection.invalid);
  });

  test('OHOS mode store imports Qt Lite handshake before restoring', () async {
    final List<String> methods = <String>[];
    messenger.setMockMethodCallHandler(launch, (MethodCall call) async {
      methods.add(call.method);
      if (call.method == 'read') {
        // Simulate ArkTS having imported filesDir/rhine-mode into Android's
        // FlutterSharedPreferences before shared_preferences reloads.
        SharedPreferences.setMockInitialValues(<String, Object>{
          SharedPreferencesModeStore.modePreferenceKey: 'lite',
        });
        return 'lite';
      }
      return null;
    });
    SharedPreferences.setMockInitialValues(<String, Object>{
      SharedPreferencesModeStore.modePreferenceKey: 'full',
    });
    SharedPreferences.resetStatic();
    expect(await const OhosModeStore().read(), ModeSelection.lite);
    expect(methods, <String>['read']);
  });

  test('OHOS host parses package info and forwards openUrl', () async {
    final List<MethodCall> calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(platform, (MethodCall call) async {
      calls.add(call);
      if (call.method == ohosPackageInfoMethod) {
        return <String, Object>{
          'packageName': 'rhine.music.database',
          'versionName': '0.4.0',
          'versionCode': 400,
          'debuggable': true,
        };
      }
      if (call.method == ohosOpenUrlMethod) return true;
      return null;
    });

    const OhosBasicSettingsHostPort host = OhosBasicSettingsHostPort();
    final BasicSettingsPackageInfo info = await host.packageInfo();
    expect(info.packageName, 'rhine.music.database');
    expect(info.versionName, '0.4.0');
    expect(info.versionCode, 400);
    expect(info.debuggable, isTrue);
    expect(await host.openUrl('https://example.com/rhine'), isTrue);
    expect(calls.map((MethodCall call) => call.method), <String>[
      ohosPackageInfoMethod,
      ohosOpenUrlMethod,
    ]);
  });

  test('OHOS host degrades missing or malformed platform replies', () async {
    messenger.setMockMethodCallHandler(platform, (MethodCall call) async {
      if (call.method == ohosPackageInfoMethod)
        return <Object?>['not', 'a', 'map'];
      throw PlatformException(code: 'disabled');
    });
    const OhosBasicSettingsHostPort host = OhosBasicSettingsHostPort();
    final BasicSettingsPackageInfo info = await host.packageInfo();
    expect(info.packageName, isEmpty);
    expect(info.versionCode, 0);
    expect(await host.openUrl('https://example.com/rhine'), isFalse);
  });

  test('OHOS media session port degrades missing native handlers', () async {
    messenger.setMockMethodCallHandler(
      const MethodChannel(mediaSessionMethodChannelName),
      (MethodCall call) async {
        throw PlatformException(code: 'missing', message: call.method);
      },
    );
    final OhosMediaSessionPort port = OhosMediaSessionPort();
    expect(await port.ensureStarted(), isFalse);
    await port.update(
      const MediaSessionState(
        playing: true,
        positionMs: 0,
        durationMs: 1000,
      ),
    );
    await port.stop();
    expect(await port.cacheDirectory(), isNull);
    await port.dispose();
    messenger.setMockMethodCallHandler(
      const MethodChannel(mediaSessionMethodChannelName),
      null,
    );
  });

  test('OHOS media session port forwards all update fields', () async {
    Map<Object?, Object?>? received;
    messenger.setMockMethodCallHandler(
      const MethodChannel(mediaSessionMethodChannelName),
      (MethodCall call) async {
        if (call.method == 'update') {
          received = call.arguments as Map<Object?, Object?>;
        }
        return null;
      },
    );
    final OhosMediaSessionPort port = OhosMediaSessionPort();
    await port.update(
      const MediaSessionState(
        playing: true,
        positionMs: 420,
        durationMs: 1000,
        title: 'title',
        artist: 'artist',
        album: 'album',
        coverPath: '/tmp/cover.png',
        volume: .5,
        loopStatus: 'Track',
        shuffle: true,
      ),
    );
    expect(received?['playing'], isTrue);
    expect(received?['title'], 'title');
    expect(received?['coverPath'], '/tmp/cover.png');
    expect(received?['volume'], .5);
    expect(received?['loopStatus'], 'Track');
    expect(received?['shuffle'], isTrue);
    messenger.setMockMethodCallHandler(
      const MethodChannel(mediaSessionMethodChannelName),
      null,
    );
  });

  test('OHOS plugin directory prefers the native host', () async {
    messenger.setMockMethodCallHandler(platform, (MethodCall call) async {
      expect(call.method, ohosPluginDirMethod);
      return '/data/storage/el2/base/haps/entry/files/plugins';
    });
    expect(
      await resolveOhosPluginDir(probe: false),
      '/data/storage/el2/base/haps/entry/files/plugins',
    );
  });

  test('OHOS Lite ports degrade unsupported DSP and UAC2 explicitly', () async {
    const OhosLiteDspPort dsp = OhosLiteDspPort();
    final status = await dsp.apply(
      buildLiteAudioPayload(const LiteAudioConfig(), audioSessionId: 1),
    );
    expect(status.skipped, isNotEmpty);

    const OhosLiteUac2Port uac2 = OhosLiteUac2Port();
    expect(await uac2.devices(), isEmpty);
    expect(await uac2.requestPermission('device'), isFalse);
    expect((await uac2.status()).connected, isFalse);
  });

  test('OHOS capability matrix matches the mobile boundary', () {
    final CapabilityMatrix matrix = CapabilityMatrix.forTarget(
      RhineTarget.ohos,
    );
    expect(matrix.officialPlayback, isFalse);
    expect(matrix.localMusic, isFalse);
    expect(matrix.applicationVolume, isFalse);
    expect(matrix.desktopWindowControls, isFalse);
    expect(matrix.desktopLyrics, isFalse);
    expect(CapabilityMatrix.forTarget(RhineTarget.linux).localMusic, isTrue);
  });

  test('OHOS Lite audio port clamps volume and publishes state', () async {
    final OhosLiteAudioPort port = OhosLiteAudioPort();
    final List<BasicAudioState> states = <BasicAudioState>[];
    port.addListener(states.add);

    await port.setVolume(double.nan);
    await port.setVolume(2);
    expect(port.state.volume, 1);
    await port.prepare('', generation: 3);
    expect(port.state.generation, 3);
    expect(port.state.buffering, isFalse);
    await port.stop();
    expect(port.state.completed, isTrue);
    await port.dispose();
    expect(states, isNotEmpty);
  });

  test('OHOS Lite audio adopts AVPlayer state events', () async {
    const EventChannel stateChannel = EventChannel(basicAudioStateChannel);
    final _RecordingStreamHandler stream = _RecordingStreamHandler();
    messenger.setMockStreamHandler(stateChannel, stream);
    const MethodChannel audio = MethodChannel(
      'rhine.music.database/lite_audio',
    );
    messenger.setMockMethodCallHandler(audio, (MethodCall call) async {
      return <String, Object?>{
        'playing': false,
        'buffering': false,
        'completed': false,
        'positionMs': 0,
        'durationMs': 0,
        'generation': 3,
        'error': '',
      };
    });
    final OhosLiteAudioPort port = OhosLiteAudioPort();
    await pumpEventQueue();
    expect(stream.listens, 1);
    await port.prepare('https://example.test/a.wav', generation: 3);
    stream.emit(<String, Object?>{
      'playing': true,
      'buffering': false,
      'completed': false,
      'positionMs': 1200,
      'durationMs': 225000,
      'generation': 3,
      'error': '',
      'volume': 1,
    });
    await pumpEventQueue();
    expect(port.state.playing, isTrue);
    expect(port.state.positionMs, 1200);
    expect(port.state.durationMs, 225000);
    await port.dispose();
    expect(stream.cancels, 1);
    messenger.setMockStreamHandler(stateChannel, null);
    messenger.setMockMethodCallHandler(audio, null);
  });

  testWidgets('OHOS hands FullMode to the native launcher', (
    WidgetTester tester,
  ) async {
    final _Store store = _Store(ModeSelection.missing);
    final _FullMode full = _FullMode();
    await tester.pumpWidget(
      OhosModeHost(
        store: store,
        liteBuilder: (_) => _stub('LITE'),
        fullModePort: full,
      ),
    );
    await tester.pump();
    expect(find.text('选择使用模式'), findsOneWidget);

    await tester.tap(find.byKey(const Key('entry-full')));
    await tester.pump();
    await tester.pump();
    expect(store.writes, <RhineMode>[RhineMode.full]);
    expect(full.launches, 1);
    expect(find.text('LITE'), findsNothing);
  });

  testWidgets('OHOS restores a stored Lite selection', (
    WidgetTester tester,
  ) async {
    final _Store store = _Store(ModeSelection.lite);
    await tester.pumpWidget(
      OhosModeHost(
        store: store,
        liteBuilder: (_) => _stub('LITE'),
        fullModePort: _FullMode(),
      ),
    );
    await tester.pumpAndSettle();
    expect(store.writes, <RhineMode>[RhineMode.lite]);
    expect(find.text('LITE'), findsOneWidget);
    expect(find.text('选择使用模式'), findsNothing);
  });

  testWidgets('PlatformEntryApp routes the OHOS target to OhosModeHost', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    try {
      await tester.pumpWidget(
        PlatformEntryApp(
          linuxStore: _Store(ModeSelection.lite),
          liteBuilder: (_) => _stub('OHOS LITE'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('OHOS LITE'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
