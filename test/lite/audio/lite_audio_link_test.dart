import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/platform_playback.dart';
import 'package:rhine_music_database/data/settings/basic_settings_port.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_dsp.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_link.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_models.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_ports.dart';

class _Audio
    implements
        BasicAudioPort,
        BasicAudioVolumePort,
        LiteDspStatusPort,
        LiteAudioOutputReloadPort {
  BasicAudioState _state = const BasicAudioState(
    playing: true,
    generation: 1,
    audioSessionId: 7,
  );
  final List<String> calls = <String>[];
  int reloadCalls = 0;
  int? lastReloadPreferredSampleRate;
  bool? lastReloadResumePlayback;
  bool failReload = false;
  final List<void Function(BasicAudioState)> _listeners =
      <void Function(BasicAudioState)>[];
  void Function(LiteDspStatus)? dspStatusListener;

  void emit(BasicAudioState state) {
    _state = state;
    for (final void Function(BasicAudioState) listener in _listeners) {
      listener(state);
    }
  }

  void emitDspStatus(LiteDspStatus status) {
    dspStatusListener?.call(status);
  }

  @override
  BasicAudioState get state => _state;

  @override
  void addListener(void Function(BasicAudioState) listener) =>
      _listeners.add(listener);

  @override
  void removeListener(void Function(BasicAudioState) listener) =>
      _listeners.remove(listener);

  @override
  void setDspStatusListener(void Function(LiteDspStatus)? listener) {
    dspStatusListener = listener;
  }

  @override
  Future<void> prepare(String url, {required int generation}) async {
    calls.add('prepare');
    emit(
      BasicAudioState(
        buffering: true,
        generation: generation,
        volume: _state.volume,
      ),
    );
  }

  @override
  Future<void> play({required int generation}) async {
    calls.add('play');
    emit(
      BasicAudioState(
        playing: true,
        generation: generation,
        volume: _state.volume,
      ),
    );
  }

  @override
  Future<void> pause({required int generation}) async {
    calls.add('pause');
    emit(BasicAudioState(generation: generation, volume: _state.volume));
  }

  @override
  Future<void> seekTo(double positionMs, {required int generation}) async {}

  @override
  Future<void> stop() async {
    calls.add('stop');
  }

  @override
  Future<void> dispose() async {
    calls.add('dispose');
  }

  @override
  Future<void> setVolume(double fraction) async {
    calls.add('volume:${fraction.toStringAsFixed(3)}');
    _state = _state.copyWith(volume: fraction);
  }

  @override
  Future<void> reloadForOutputChange({
    int? preferredSampleRate,
    bool resumePlayback = true,
  }) async {
    reloadCalls += 1;
    lastReloadPreferredSampleRate = preferredSampleRate;
    lastReloadResumePlayback = resumePlayback;
    calls.add('reload-output');
    if (failReload) throw StateError('reload failed');
    emit(
      BasicAudioState(
        playing: resumePlayback && _state.playing,
        generation: _state.generation,
        audioSessionId: _state.audioSessionId,
        volume: _state.volume,
        positionMs: _state.positionMs,
      ),
    );
  }
}

class _Dsp implements LiteAudioPort {
  _Dsp({this.events});

  final List<String>? events;
  LiteAudioPayload? payload;
  LiteAudioEngine? configuredEngine;
  String? configuredDeviceId;
  int? id = 7;
  int applyCount = 0;
  int releaseCount = 0;
  bool failUsb = false;
  Completer<void>? applyStarted;
  Completer<void>? applyGate;
  final List<LiteAudioPayload> payloads = <LiteAudioPayload>[];
  LiteDspStatus status = const LiteDspStatus(
    sessionId: 7,
    applied: <String>['均衡器'],
  );

  @override
  Future<LiteEngineStatus> configureEngine(
    LiteAudioEngine engine, {
    String? deviceId,
  }) async {
    events?.add('dsp.configure');
    configuredEngine = engine;
    configuredDeviceId = deviceId;
    if (failUsb && engine == LiteAudioEngine.usbDac) {
      return LiteEngineStatus(
        engine: engine,
        active: false,
        deviceId: deviceId ?? '',
        error: '未找到 USB 音频输出',
      );
    }
    return LiteEngineStatus(
      engine: engine,
      active: true,
      deviceId: deviceId ?? '',
      sessionId: id,
      lowLatency: engine == LiteAudioEngine.lowLatency,
    );
  }

  @override
  Future<int?> audioSessionId() async => id;

  @override
  Future<LiteDspStatus> apply(LiteAudioPayload payload) async {
    applyCount++;
    payloads.add(payload);
    applyStarted?.complete();
    applyStarted = null;
    final Completer<void>? gate = applyGate;
    applyGate = null;
    if (gate != null) await gate.future;
    this.payload = payload;
    return status;
  }

  @override
  Future<void> release() async {
    releaseCount++;
  }
}

class _DspWithOptions extends _Dsp implements LiteAudioOptionsPort {
  _DspWithOptions();

  LiteUac2Settings? options;

  @override
  Future<void> applyOptions(LiteUac2Settings settings) async {
    options = settings;
  }
}

class _Uac2 implements LiteUac2Port {
  _Uac2({this.events});

  final List<String>? events;
  LiteUac2Settings? settings;
  int routeCalls = 0;
  final List<String> routedDeviceIds = <String>[];
  int clearCalls = 0;
  bool rejectSettings = false;
  LiteUac2Status routeStatus = const LiteUac2Status(
    deviceId: 'dac',
    connected: true,
    active: true,
    state: LiteUac2State.streaming,
  );

  @override
  Future<List<LiteUac2Device>> devices() async {
    events?.add('uac2.devices');
    return const <LiteUac2Device>[];
  }

  @override
  Future<bool> requestPermission(String deviceId) async => true;

  @override
  Future<LiteUac2Status> route(
    String deviceId,
    LiteUac2Settings settings,
  ) async {
    routeCalls += 1;
    this.settings = settings;
    return routeStatus;
  }

  @override
  Future<LiteUac2Status> clearRoute() async {
    clearCalls += 1;
    return LiteUac2Status.disconnected;
  }

  @override
  Future<bool> updateSettings(LiteUac2Settings settings) async {
    this.settings = settings;
    return !rejectSettings;
  }
}

class _RichUac2 extends _Uac2
    implements LiteUac2EventPort, LiteUac2ControlPort {
  List<LiteUac2Device> available = const <LiteUac2Device>[];
  void Function(List<LiteUac2Device>)? _handler;
  bool playbackActive = false;
  bool exclusive = false;
  bool exclusiveResult = true;
  bool rejectPermission = false;
  bool rejectRoutes = false;

  void emitDevices(List<LiteUac2Device> devices) {
    available = devices;
    _handler?.call(devices);
  }

  @override
  Future<List<LiteUac2Device>> devices() async => available;

  @override
  Future<bool> requestPermission(String deviceId) async => !rejectPermission;

  @override
  Future<LiteUac2Status> route(
    String deviceId,
    LiteUac2Settings settings,
  ) async {
    routeCalls += 1;
    routedDeviceIds.add(deviceId);
    this.settings = settings;
    if (rejectRoutes) {
      return LiteUac2Status(
        deviceId: deviceId,
        error: 'USB DAC reconnect rejected',
        state: LiteUac2State.error,
      );
    }
    return routeStatus.copyWith(deviceId: deviceId);
  }

  @override
  void setDeviceChangeHandler(void Function(List<LiteUac2Device>)? handler) {
    _handler = handler;
  }

  @override
  Future<bool> setVolume(
    double volume, {
    bool hardwareOnly = false,
    bool sliderCurve = false,
  }) async => true;

  @override
  Future<double?> volume({bool hardwareOnly = false}) async => .5;

  @override
  Future<bool> setMuted(bool muted, {bool hardwareOnly = false}) async => true;

  @override
  Future<bool?> muted({bool hardwareOnly = false}) async => false;

  @override
  Future<bool> setPlaybackActive(bool active) async {
    playbackActive = active;
    return true;
  }

  @override
  Future<bool> setExclusiveMode(bool enabled) async {
    exclusive = enabled && exclusiveResult;
    return exclusiveResult;
  }
}

class _BlockingSettingsStorage extends MemoryBasicSettingsPort {
  final Completer<void> firstWriteStarted = Completer<void>();
  final Completer<void> releaseFirstWrite = Completer<void>();
  int writeCalls = 0;

  @override
  Future<bool> write(String key, String value) async {
    writeCalls += 1;
    if (writeCalls == 1) {
      firstWriteStarted.complete();
      await releaseFirstWrite.future;
    }
    return super.write(key, value);
  }
}

class _ThrowingSettingsStorage extends MemoryBasicSettingsPort {
  @override
  Future<bool> write(String key, String value) async {
    throw StateError('settings storage unavailable');
  }
}

class _BlockingRouteUac2 extends _Uac2 {
  final Completer<void> routeStarted = Completer<void>();
  final Completer<void> releaseRoute = Completer<void>();

  @override
  Future<LiteUac2Status> route(
    String deviceId,
    LiteUac2Settings settings,
  ) async {
    routeCalls += 1;
    this.settings = settings;
    routeStarted.complete();
    await releaseRoute.future;
    return routeStatus;
  }
}

class _ClearFailureUac2 extends _Uac2 {
  @override
  Future<LiteUac2Status> clearRoute() async {
    clearCalls += 1;
    return const LiteUac2Status(
      deviceId: 'dac',
      connected: true,
      active: true,
      state: LiteUac2State.error,
      error: '等待 Flick USB 会话停止',
      directUsbRegistered: true,
      usbInterfaceClaimed: true,
      externalRoute: true,
    );
  }
}

class _BlockingUpdateUac2 extends _RichUac2 {
  final Completer<void> updateStarted = Completer<void>();
  final Completer<void> releaseUpdate = Completer<void>();

  @override
  Future<bool> updateSettings(LiteUac2Settings settings) async {
    updateStarted.complete();
    await releaseUpdate.future;
    return super.updateSettings(settings);
  }
}

class _StatusUac2 extends _Uac2 implements LiteUac2StatusPort {
  @override
  Future<LiteUac2Status> status() async => LiteUac2Status(
    deviceId: 'dac',
    connected: true,
    active: true,
    state: LiteUac2State.streaming,
    currentFormat: const LiteUac2AudioFormat(
      sampleRate: 96000,
      bitDepth: 24,
      channels: 2,
    ),
  );
}

class _UnhealthyStatusUac2 extends _Uac2 implements LiteUac2StatusPort {
  bool unhealthy = false;

  @override
  Future<LiteUac2Status> status() async {
    if (!unhealthy) {
      return routeStatus;
    }
    return const LiteUac2Status(
      deviceId: 'dac',
      connected: true,
      active: false,
      state: LiteUac2State.error,
      error: 'Flick USB 直传失败',
      directUsbRegistered: true,
      usbInterfaceClaimed: true,
      externalRoute: true,
    );
  }
}

class _HeldRouteFailureUac2 extends _Uac2 {
  @override
  Future<LiteUac2Status> route(
    String deviceId,
    LiteUac2Settings settings,
  ) async {
    routeCalls += 1;
    this.settings = settings;
    return const LiteUac2Status(
      deviceId: 'dac',
      connected: true,
      active: false,
      state: LiteUac2State.error,
      error: 'Flick USB 直传失败',
      directUsbRegistered: true,
      usbInterfaceClaimed: true,
      externalRoute: true,
    );
  }
}

class _DelayedReleaseUac2 extends _Uac2 implements LiteUac2StatusPort {
  bool unhealthy = false;
  bool released = false;

  @override
  Future<LiteUac2Status> status() async {
    if (released) return LiteUac2Status.disconnected;
    if (unhealthy) {
      return const LiteUac2Status(
        deviceId: 'dac',
        connected: true,
        active: false,
        state: LiteUac2State.error,
        error: '等待 Flick USB 会话停止',
        directUsbRegistered: true,
        usbInterfaceClaimed: true,
        externalRoute: true,
      );
    }
    return routeStatus;
  }

  @override
  Future<LiteUac2Status> clearRoute() async {
    clearCalls += 1;
    if (unhealthy && !released) {
      return const LiteUac2Status(
        deviceId: 'dac',
        connected: true,
        active: true,
        state: LiteUac2State.error,
        error: '等待 Flick USB 会话停止',
        directUsbRegistered: true,
        usbInterfaceClaimed: true,
        externalRoute: true,
      );
    }
    return LiteUac2Status.disconnected;
  }
}

class _BlockingPermissionUac2 extends _RichUac2 {
  Completer<void>? permissionStarted;
  Completer<void>? permissionGate;

  @override
  Future<bool> requestPermission(String deviceId) async {
    permissionStarted?.complete();
    permissionStarted = null;
    final Completer<void>? gate = permissionGate;
    permissionGate = null;
    if (gate != null) await gate.future;
    return true;
  }
}

class _RetainedUac2 extends _RichUac2 implements LiteUac2StatusPort {
  _RetainedUac2() {
    available = const <LiteUac2Device>[
      LiteUac2Device(
        id: 'dac',
        productName: 'Retained DAC',
        active: true,
        hasPermission: true,
      ),
    ];
  }

  @override
  Future<LiteUac2Status> status() async => const LiteUac2Status(
    deviceId: 'dac',
    connected: true,
    active: true,
    state: LiteUac2State.connected,
    directUsbRegistered: true,
    usbInterfaceClaimed: true,
    externalRoute: true,
  );
}

class _BlockingClearUac2 extends _UnhealthyStatusUac2 {
  final Completer<void> clearStarted = Completer<void>();
  final Completer<void> releaseClear = Completer<void>();

  @override
  Future<LiteUac2Status> clearRoute() async {
    clearCalls += 1;
    clearStarted.complete();
    await releaseClear.future;
    return LiteUac2Status.disconnected;
  }
}

class _SequencedStatusUac2 extends _RichUac2 implements LiteUac2StatusPort {
  final Completer<void> firstStarted = Completer<void>();
  final Completer<void> releaseFirst = Completer<void>();
  int statusCalls = 0;

  @override
  Future<LiteUac2Status> status() async {
    statusCalls += 1;
    final int sampleRate = statusCalls == 1 ? 48000 : 96000;
    if (statusCalls == 1) {
      firstStarted.complete();
      await releaseFirst.future;
    }
    return LiteUac2Status(
      deviceId: 'dac',
      connected: true,
      active: true,
      state: LiteUac2State.streaming,
      currentFormat: LiteUac2AudioFormat(
        sampleRate: sampleRate,
        bitDepth: 24,
        channels: 2,
      ),
    );
  }
}

class _StreamInfoAudio extends _Audio implements LiteStreamInfoPort {
  _StreamInfoAudio({
    required this.engineSampleRateValue,
    required this.bitDepthValue,
    required this.bitrateValue,
    required this.channelsValue,
  });

  final int engineSampleRateValue;
  final int bitDepthValue;
  final int bitrateValue;
  final int channelsValue;

  @override
  int? engineSampleRate() => engineSampleRateValue;

  @override
  int? engineChannels() => channelsValue;

  @override
  int? engineBitDepth() => bitDepthValue;

  @override
  int? engineBitrate() => bitrateValue;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('uses persisted settings prefix by default', () {
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: _Uac2(),
    );
    addTearDown(link.dispose);
    expect(
      link.storageKey,
      '${basicSettingsPreferencePrefix}lite-audio-config',
    );
  });

  test('loads persisted config, configures engine and applies DSP', () async {
    final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort(
      values: <String, String>{
        'lite-audio-config':
            '{"engine":"lowLatency","extendedVolume":1.5,"antiClip":true}',
      },
    );
    final _Audio audio = _Audio();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: storage,
      dsp: dsp,
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();
    expect(link.config.engine, LiteAudioEngine.lowLatency);
    expect(dsp.configuredEngine, LiteAudioEngine.lowLatency);
    expect(dsp.payload?.enabled, isTrue);
    expect(dsp.payload?.audioSessionId, 7);
    expect(link.dspStatus.applied, contains('均衡器'));
    await link.update(link.config);
    expect(storage.values['lite-audio-config'], contains('lowLatency'));
  });

  test(
    'initializes the native engine before enumerating UAC2 devices',
    () async {
      final List<String> events = <String>[];
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: MemoryBasicSettingsPort(),
        dsp: _Dsp(events: events),
        uac2: _Uac2(events: events),
        storageKey: 'lite-audio-config',
      );
      addTearDown(link.dispose);
      await link.load();
      expect(
        events,
        containsAllInOrder(<String>['dsp.configure', 'uac2.devices']),
      );
    },
  );

  test(
    'bit-perfect strategy locks DSP only while UAC2 route is active',
    () async {
      final _DspWithOptions dsp = _DspWithOptions();
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: MemoryBasicSettingsPort(),
        dsp: dsp,
        uac2: _Uac2(),
        storageKey: 'lite-audio-config',
      );
      addTearDown(link.dispose);
      await link.load();
      await link.update(
        link.config.copyWith(
          eq: const LiteEqualizerConfig(enabled: true, preampDb: -6),
          uac2: link.config.uac2.copyWith(bitPerfect: true),
        ),
      );
      expect(dsp.options?.bitPerfect, isFalse);
      expect(dsp.payload?.eq['enabled'], isTrue);

      expect(await link.routeUac2('dac'), isTrue);
      expect(dsp.options?.bitPerfect, isTrue);

      expect(await link.routeUac2(''), isTrue);
      expect(dsp.options?.bitPerfect, isFalse);
      expect(dsp.payload?.eq['enabled'], isTrue);
    },
  );

  test(
    'does not call the DSP channel before an audio session exists',
    () async {
      final _Dsp dsp = _Dsp()..id = null;
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: MemoryBasicSettingsPort(),
        dsp: dsp,
        uac2: _Uac2(),
        storageKey: 'lite-audio-config',
      );
      addTearDown(link.dispose);
      await link.load();
      expect(dsp.applyCount, 0);
      expect(link.dspStatus.message, '等待音频会话');
    },
  );

  test(
    'rewrites legacy minimum-value config with schema v2 defaults',
    () async {
      final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort(
        values: <String, String>{
          'lite-audio-config':
              '{"compressor":{"enabled":false,"thresholdDb":0,'
              '"ratio":1,"attackMs":1,"releaseMs":20,"makeupGainDb":0},'
              '"limiter":{"enabled":false,"inputGainDb":0,"ceilingDb":-0.1,'
              '"releaseMs":20},"fx":{"enabled":false,"balance":0,"tempo":0.5,'
              '"damp":0,"filterHz":200,"delayMs":10,"size":0,"mix":0,'
              '"feedback":0,"width":0}}',
        },
      );
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: storage,
        dsp: _Dsp(),
        uac2: _Uac2(),
        storageKey: 'lite-audio-config',
      );
      addTearDown(link.dispose);
      await link.load();
      expect(link.config.compressor, const LiteCompressorConfig());
      expect(link.config.limiter, const LiteLimiterConfig());
      expect(link.config.fx, const LiteFxConfig());
      expect(
        storage.values['lite-audio-config'],
        contains('"schemaVersion":4'),
      );
      expect(
        storage.values['lite-audio-config'],
        contains('"thresholdDb":-18.0'),
      );
    },
  );

  test('recovers from malformed persisted JSON', () async {
    final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort(
      values: <String, String>{'lite-audio-config': '{not-json'},
    );
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: storage,
      dsp: _Dsp(),
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);

    await link.load();

    expect(link.loaded, isTrue);
    expect(link.config.toJson(), const LiteAudioConfig().toJson());
    expect(storage.values['lite-audio-config'], contains('"schemaVersion":4'));
  });

  test('recovers from structurally invalid persisted fields', () async {
    final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort(
      values: <String, String>{
        'lite-audio-config': '{"schemaVersion":4,"graphicEq":"broken"}',
      },
    );
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: storage,
      dsp: _Dsp(),
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);

    await link.load();

    expect(link.loaded, isTrue);
    expect(link.config.graphicEq, List<double>.filled(10, 0));
    expect(storage.values['lite-audio-config'], contains('"schemaVersion":4'));
  });

  test('forced restoration off when the build has no model', () async {
    final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort(
      values: <String, String>{
        'lite-audio-config':
            '{"schemaVersion":4,"audioRestoration":{"enabled":true}}',
      },
    );
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: storage,
      dsp: dsp,
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
      restorationModelAvailable: false,
    );
    addTearDown(link.dispose);

    await link.load();
    expect(link.restorationModelAvailable, isFalse);
    expect(link.config.audioRestoration.enabled, isFalse);
    expect(
      storage.values['lite-audio-config'],
      contains('"audioRestoration":{"enabled":false}'),
    );

    await link.update(
      link.config.copyWith(
        audioRestoration: const LiteAudioRestorationConfig(enabled: true),
      ),
    );
    expect(link.config.audioRestoration.enabled, isFalse);
    expect(dsp.payload?.audioRestorationEnabled, isFalse);
  });

  test('toggling audio restoration does not rebuild output geometry', () async {
    final _Audio audio = _Audio();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
      restorationModelAvailable: true,
    );
    addTearDown(link.dispose);
    await link.load();

    final bool ok = await link.update(
      link.config.copyWith(
        audioRestoration: const LiteAudioRestorationConfig(enabled: true),
      ),
    );
    expect(ok, isTrue);
    expect(link.config.audioRestoration.enabled, isTrue);
    expect(audio.reloadCalls, 0);
    expect(dsp.payload?.audioRestorationEnabled, isTrue);
  });

  test('continuous slider updates coalesce into one final commit', () async {
    final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: storage,
      dsp: dsp,
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();
    final int initialApplies = dsp.applyCount;
    final Future<bool> first = link.update(
      link.config.copyWith(extendedVolume: 1.2),
    );
    final Future<bool> second = link.update(
      link.config.copyWith(extendedVolume: 1.4),
    );
    final Future<bool> last = link.update(
      link.config.copyWith(extendedVolume: 1.6),
    );
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(await last, isTrue);
    expect(dsp.payload?.extendedVolumeMb, greaterThan(0));
    expect(dsp.applyCount - initialApplies, 1);
    expect(storage.values['lite-audio-config'], contains('1.6'));
  });

  test('flush drains an update that arrives during an active commit', () async {
    final _BlockingSettingsStorage storage = _BlockingSettingsStorage();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: storage,
      dsp: dsp,
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();

    final Future<bool> first = link.update(
      link.config.copyWith(extendedVolume: 1.2),
    );
    await storage.firstWriteStarted.future.timeout(const Duration(seconds: 1));
    final Future<bool> latest = link.update(
      link.config.copyWith(extendedVolume: 1.6),
    );
    final Future<bool> flushed = link.flush();

    storage.releaseFirstWrite.complete();
    expect(await first, isTrue);
    expect(await latest, isTrue);
    expect(await flushed, isTrue);
    expect(storage.values['lite-audio-config'], contains('1.6'));
    expect(dsp.payload?.extendedVolumeMb, volumeBoostMb(1.6));
  });

  test('a throwing commit settles the pending update as failed', () async {
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: _ThrowingSettingsStorage(),
      dsp: _Dsp(),
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);
    await link.load();

    final Future<bool> update = link.update(
      link.config.copyWith(extendedVolume: 1.4),
    );
    final Future<bool> flushed = link.flush();

    expect(await flushed.timeout(const Duration(seconds: 1)), isFalse);
    expect(await update.timeout(const Duration(seconds: 1)), isFalse);
  });

  test('USB engine selection requires an active UAC2 route', () async {
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();
    final bool changed = await link.update(
      link.config.copyWith(engine: LiteAudioEngine.usbDac),
    );
    expect(changed, isFalse);
    expect(link.config.engine, LiteAudioEngine.androidManaged);
    expect(link.engineStatus.error, contains('UAC2'));
  });

  test(
    'unsupported USB engine reverts without persisting invalid state',
    () async {
      final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort();
      final _Dsp dsp = _Dsp()..failUsb = true;
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: storage,
        dsp: dsp,
        uac2: _Uac2(),
        storageKey: 'lite-audio-config',
      );
      addTearDown(link.dispose);
      await link.load();
      final bool changed = await link.update(
        link.config.copyWith(engine: LiteAudioEngine.usbDac),
      );
      expect(changed, isFalse);
      expect(link.config.engine, LiteAudioEngine.androidManaged);
      expect(dsp.configuredEngine, LiteAudioEngine.androidManaged);
      expect(link.engineStatus.error, contains('UAC2'));
      expect(
        storage.values['lite-audio-config'] ?? '',
        isNot(contains('usbDac')),
      );
    },
  );

  test('startup falls back when persisted USB engine is unavailable', () async {
    final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort(
      values: <String, String>{
        'lite-audio-config': '{"schemaVersion":2,"engine":"usbDac"}',
      },
    );
    final _Dsp dsp = _Dsp()..failUsb = true;
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: storage,
      dsp: dsp,
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();
    expect(link.config.engine, LiteAudioEngine.androidManaged);
    expect(link.engineStatus.active, isTrue);
    expect(storage.values['lite-audio-config'], contains('androidManaged'));
  });

  test('manual pause and resume preserve the current app volume', () async {
    final _Audio audio = _Audio();
    audio.emit(const BasicAudioState(playing: true, generation: 1, volume: .4));
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
      fadeDurationMs: 20,
    );
    addTearDown(link.dispose);
    await link.load();
    audio.calls.clear();
    await link.manualPause();
    expect(audio.calls, contains('pause'));
    expect(audio.calls.first, 'volume:0.000');
    expect(audio.calls.last, 'volume:0.400');
    await link.manualResume();
    expect(audio.calls, contains('play'));
    expect(audio.state.volume, .4);
  });

  test('concurrent manual resume starts the transport once', () async {
    final _Audio audio = _Audio();
    audio.emit(const BasicAudioState(generation: 1, volume: .5));
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
      fadeDurationMs: 20,
    );
    addTearDown(link.dispose);
    await link.load();
    audio.calls.clear();

    await Future.wait(<Future<void>>[link.manualResume(), link.manualResume()]);

    expect(audio.calls.where((String call) => call == 'play'), hasLength(1));
    expect(audio.state.playing, isTrue);
    expect(audio.state.volume, .5);
  });

  test('manual pause queues behind an active resume fade', () async {
    final _Audio audio = _Audio();
    audio.emit(const BasicAudioState(generation: 1, volume: .7));
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
      fadeDurationMs: 40,
    );
    addTearDown(link.dispose);
    await link.load();
    audio.calls.clear();

    final Future<void> resume = link.manualResume();
    for (int attempt = 0; attempt < 20 && !audio.state.playing; attempt += 1) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(audio.state.playing, isTrue);
    final Future<void> pause = link.manualPause();
    await Future.wait(<Future<void>>[resume, pause]);

    expect(audio.calls.where((String call) => call == 'play'), hasLength(1));
    expect(audio.calls.where((String call) => call == 'pause'), hasLength(1));
    expect(audio.state.playing, isFalse);
    expect(audio.state.volume, .7);
  });

  test('manual pause does not run when audio already paused', () async {
    final _Audio audio = _Audio();
    audio.emit(const BasicAudioState(generation: 1, volume: .7));
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
      fadeDurationMs: 0,
    );
    addTearDown(link.dispose);
    await link.load();
    await link.manualPause();
    expect(audio.calls, isEmpty);
  });

  test('playback-engine DSP status reaches the link', () async {
    final _Audio audio = _Audio();
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: _Uac2(),
      streamInfoPollingEnabled: false,
    );
    await link.load();

    audio.emitDspStatus(
      const LiteDspStatus(sessionId: 7, applied: <String>['卷积脉冲响应']),
    );

    expect(link.dspStatus.applied, contains('卷积脉冲响应'));
    link.dispose();
    expect(audio.dspStatusListener, isNull);
  });

  test('a newly created audio session triggers a fresh DSP apply', () async {
    final _Audio audio = _Audio();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();
    final int before = dsp.applyCount;
    dsp.id = 9;
    audio.emit(
      const BasicAudioState(buffering: true, generation: 2, audioSessionId: 9),
    );
    await Future<void>.delayed(Duration.zero);
    expect(dsp.applyCount, before + 1);
    expect(dsp.payload?.audioSessionId, 9);
  });

  test(
    'session changes during an active apply drain to the latest session',
    () async {
      final _Audio audio = _Audio();
      final _Dsp dsp = _Dsp();
      final LiteAudioLink link = LiteAudioLink(
        audio: audio,
        storage: MemoryBasicSettingsPort(),
        dsp: dsp,
        uac2: _Uac2(),
        storageKey: 'lite-audio-config',
      );
      addTearDown(link.dispose);
      await link.load();

      final Completer<void> started = Completer<void>();
      final Completer<void> gate = Completer<void>();
      dsp
        ..applyStarted = started
        ..applyGate = gate;
      audio.emit(
        const BasicAudioState(
          buffering: true,
          generation: 2,
          audioSessionId: 8,
        ),
      );
      await started.future;
      audio.emit(
        const BasicAudioState(
          buffering: true,
          generation: 3,
          audioSessionId: 9,
        ),
      );
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(dsp.payload?.audioSessionId, 9);
      expect(dsp.payloads.last.audioSessionId, 9);
    },
  );

  test(
    'overlapping DSP requests apply the latest configuration last',
    () async {
      final _Dsp dsp = _Dsp();
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: MemoryBasicSettingsPort(),
        dsp: dsp,
        uac2: _Uac2(),
        storageKey: 'lite-audio-config',
      );
      addTearDown(link.dispose);
      await link.load();

      final Completer<void> started = Completer<void>();
      final Completer<void> gate = Completer<void>();
      dsp
        ..applyStarted = started
        ..applyGate = gate;
      final Future<void> first = link.applyDsp();
      await started.future;

      final Future<bool> update = link.update(
        link.config.copyWith(extendedVolume: 1.5),
      );
      final Future<void> latest = link.applyDsp();
      gate.complete();

      await first;
      await latest;
      expect(await update, isTrue);
      expect(dsp.payload?.extendedVolumeMb, volumeBoostMb(1.5));
      expect(dsp.payloads.last.extendedVolumeMb, volumeBoostMb(1.5));
    },
  );

  test('uac2 route auto-selects USB engine and persists it', () async {
    final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort();
    final _Uac2 uac2 = _Uac2();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: storage,
      dsp: dsp,
      uac2: uac2,
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();
    await link.routeUac2('dac');
    expect(link.uac2Status.active, isTrue);
    expect(link.config.engine, LiteAudioEngine.usbDac);
    expect(dsp.configuredEngine, LiteAudioEngine.usbDac);
    expect(dsp.configuredDeviceId, 'dac');
    expect(storage.values['lite-audio-config'], contains('usbDac'));
    await link.updateUac2(link.config.uac2.copyWith(bitPerfect: true));
    expect(uac2.settings?.bitPerfect, isTrue);
  });

  test('engine DAC selection finds and routes an authorized device', () async {
    final _Audio audio = _Audio();
    final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort(
      values: <String, String>{
        'lite-audio-config':
            '{"schemaVersion":4,"uac2":{"autoEngageUsbDac":false}}',
      },
    );
    final _RichUac2 uac2 = _RichUac2()
      ..available = const <LiteUac2Device>[
        LiteUac2Device(
          id: 'usb-dac',
          productName: 'Portable DAC',
          hasPermission: true,
        ),
      ];
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: storage,
      dsp: _Dsp(),
      uac2: uac2,
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);
    await link.load();
    uac2.routeCalls = 0;
    audio.reloadCalls = 0;

    expect(await link.selectEngine(LiteAudioEngine.usbDac), isTrue);

    expect(uac2.routeCalls, 1);
    expect(link.uac2Status.active, isTrue);
    expect(link.config.engine, LiteAudioEngine.usbDac);
    expect(audio.reloadCalls, 1);
  });

  test(
    'engine DAC selection can retry after USB permission is granted',
    () async {
      final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort(
        values: <String, String>{
          'lite-audio-config':
              '{"schemaVersion":4,"uac2":{"autoEngageUsbDac":false}}',
        },
      );
      final _RichUac2 uac2 = _RichUac2()
        ..available = const <LiteUac2Device>[
          LiteUac2Device(id: 'usb-dac', productName: 'Portable DAC'),
        ]
        ..rejectPermission = true;
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: storage,
        dsp: _Dsp(),
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      addTearDown(link.dispose);
      await link.load();

      expect(await link.selectEngine(LiteAudioEngine.usbDac), isFalse);
      expect(link.uac2Status.error, contains('权限'));

      uac2.rejectPermission = false;
      expect(await link.selectEngine(LiteAudioEngine.usbDac), isTrue);

      expect(link.uac2Status.active, isTrue);
      expect(link.config.engine, LiteAudioEngine.usbDac);
      expect(uac2.routeCalls, 1);
    },
  );

  test(
    'managed engine selection cancels a DAC request waiting for permission',
    () async {
      final Completer<void> permissionStarted = Completer<void>();
      final Completer<void> permissionGate = Completer<void>();
      final _BlockingPermissionUac2 uac2 = _BlockingPermissionUac2()
        ..permissionStarted = permissionStarted
        ..permissionGate = permissionGate
        ..available = const <LiteUac2Device>[
          LiteUac2Device(id: 'usb-dac', productName: 'Portable DAC'),
        ];
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: MemoryBasicSettingsPort(
          values: <String, String>{
            'lite-audio-config':
                '{"schemaVersion":4,"uac2":{"autoEngageUsbDac":false}}',
          },
        ),
        dsp: _Dsp(),
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      addTearDown(link.dispose);
      await link.load();

      final Future<bool> dacSelection = link.selectEngine(
        LiteAudioEngine.usbDac,
      );
      await permissionStarted.future;
      final Future<bool> managedSelection = link.selectEngine(
        LiteAudioEngine.lowLatency,
      );
      permissionGate.complete();

      expect(await dacSelection, isFalse);
      expect(await managedSelection, isTrue);
      expect(uac2.routeCalls, 0);
      expect(link.config.engine, LiteAudioEngine.lowLatency);
    },
  );

  test('real-time DSP changes do not reload the output engine', () async {
    final _Audio audio = _Audio();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);
    await link.load();
    final int applies = dsp.applyCount;

    expect(
      await link.update(
        link.config.copyWith(
          eq: link.config.eq.copyWith(
            enabled: true,
            preampDb: 2,
            tone: const LiteToneControl(lowDb: 1),
          ),
        ),
      ),
      isTrue,
    );

    expect(dsp.applyCount, greaterThan(applies));
    expect(audio.reloadCalls, 0);
    expect(audio.calls, isNot(contains('reload-output')));
  });

  test('switching the output engine reloads the active transport', () async {
    final _Audio audio = _Audio();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);
    await link.load();

    expect(await link.selectEngine(LiteAudioEngine.lowLatency), isTrue);

    expect(dsp.configuredEngine, LiteAudioEngine.lowLatency);
    expect(audio.reloadCalls, 1);
    expect(audio.calls, contains('reload-output'));
    expect(audio.calls, isNot(contains('stop')));
    expect(audio.state.playing, isTrue);
  });

  test(
    'DAC stream geometry changes reload without stopping playback',
    () async {
      final _Audio audio = _Audio();
      final _RichUac2 uac2 = _RichUac2();
      uac2.routeStatus = const LiteUac2Status(
        deviceId: 'dac-a',
        connected: true,
        active: true,
        state: LiteUac2State.streaming,
      );
      final LiteAudioLink link = LiteAudioLink(
        audio: audio,
        storage: MemoryBasicSettingsPort(),
        dsp: _Dsp(),
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      addTearDown(link.dispose);
      await link.load();
      expect(await link.routeUac2('dac-a'), isTrue);
      expect(audio.state.playing, isTrue);
      audio.reloadCalls = 0;

      expect(
        await link.updateUac2(
          link.config.uac2.copyWith(
            formatPreference: LiteUac2FormatPreference.custom,
            customSampleRate: 96000,
            customBitDepth: 24,
            customChannels: 2,
          ),
        ),
        isTrue,
      );

      expect(audio.reloadCalls, 1);
      expect(audio.calls, contains('reload-output'));
      expect(audio.calls, isNot(contains('stop')));
      expect(audio.lastReloadPreferredSampleRate, 96000);
      expect(audio.state.playing, isTrue);
    },
  );

  test(
    'a failed output reload does not persist the rejected geometry',
    () async {
      final _Audio audio = _Audio();
      final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort();
      final _RichUac2 uac2 = _RichUac2();
      uac2.routeStatus = const LiteUac2Status(
        deviceId: 'dac-a',
        connected: true,
        active: true,
        state: LiteUac2State.streaming,
      );
      final LiteAudioLink link = LiteAudioLink(
        audio: audio,
        storage: storage,
        dsp: _Dsp(),
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      addTearDown(link.dispose);
      await link.load();
      expect(await link.routeUac2('dac-a'), isTrue);
      audio.failReload = true;
      final String persisted = storage.values['lite-audio-config'] ?? '';

      expect(
        await link.updateUac2(
          link.config.uac2.copyWith(
            formatPreference: LiteUac2FormatPreference.custom,
            customSampleRate: 96000,
          ),
        ),
        isFalse,
      );

      expect(
        link.config.uac2.formatPreference,
        isNot(LiteUac2FormatPreference.custom),
      );
      expect(storage.values['lite-audio-config'] ?? '', persisted);
      expect(link.configError, contains('重载失败'));
    },
  );

  test('failed USB exclusive request rolls back bit-perfect', () async {
    final _RichUac2 uac2 = _RichUac2()..exclusiveResult = false;
    final _DspWithOptions dsp = _DspWithOptions();
    final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: storage,
      dsp: dsp,
      uac2: uac2,
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();
    expect(await link.routeUac2('dac'), isTrue);

    expect(
      await link.update(
        link.config.copyWith(uac2: link.config.uac2.copyWith(bitPerfect: true)),
      ),
      isFalse,
    );

    expect(link.config.uac2.bitPerfect, isFalse);
    expect(link.uac2Status.warning, contains('独占'));
    expect(dsp.options?.bitPerfect, isFalse);
    expect(uac2.exclusive, isFalse);
    expect(
      storage.values['lite-audio-config'] ?? '',
      isNot(contains('"bitPerfect":true')),
    );
  });

  test('rejected UAC2 settings roll back and expose an error', () async {
    final _RichUac2 uac2 = _RichUac2();
    uac2.routeStatus = const LiteUac2Status(
      deviceId: 'dac-a',
      connected: true,
      active: true,
      state: LiteUac2State.streaming,
    );
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: uac2,
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);
    await link.load();
    expect(await link.routeUac2('dac-a'), isTrue);
    final LiteUac2Settings stable = link.config.uac2;

    uac2.rejectSettings = true;
    final bool committed = await link.update(
      link.config.copyWith(
        uac2: stable.copyWith(
          formatPreference: LiteUac2FormatPreference.custom,
          customSampleRate: 384000,
          customBitDepth: 32,
          customChannels: 8,
        ),
      ),
    );

    expect(committed, isFalse);
    expect(link.config.uac2, stable);
    expect(link.configError, contains('UAC2'));
  });

  test('rejected native DSP settings do not persist as successful', () async {
    final _Dsp dsp = _Dsp();
    final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: storage,
      dsp: dsp,
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);
    await link.load();
    final LiteAudioConfig stable = link.config;
    final String? persisted = storage.values['lite-audio-config'];

    dsp.status = const LiteDspStatus(message: 'Flick DSP 应用失败');
    final bool changed = await link.update(
      stable.copyWith(eq: stable.eq.copyWith(preampDb: 3)),
    );

    expect(changed, isFalse);
    expect(link.config, stable);
    expect(link.configError, contains('Flick DSP 应用失败'));
    expect(storage.values['lite-audio-config'], persisted);
  });

  test('denied DAC switch preserves the existing direct route', () async {
    final _RichUac2 uac2 = _RichUac2();
    uac2.routeStatus = const LiteUac2Status(
      deviceId: 'dac-a',
      connected: true,
      active: true,
      state: LiteUac2State.streaming,
    );
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: uac2,
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);
    await link.load();
    expect(await link.routeUac2('dac-a'), isTrue);

    uac2.rejectPermission = true;
    expect(await link.routeUac2('dac-b'), isFalse);

    expect(link.uac2Status.deviceId, 'dac-a');
    expect(link.uac2Status.active, isTrue);
    expect(link.uac2Status.error, contains('dac-b'));
    expect(link.config.engine, LiteAudioEngine.usbDac);
    expect(uac2.clearCalls, 0);
  });

  test('failed DAC switch clears the old route and falls back', () async {
    final _RichUac2 uac2 = _RichUac2();
    uac2.routeStatus = const LiteUac2Status(
      deviceId: 'dac-a',
      connected: true,
      active: true,
      state: LiteUac2State.streaming,
    );
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: uac2,
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);
    await link.load();
    expect(await link.routeUac2('dac-a'), isTrue);

    uac2.rejectRoutes = true;
    expect(await link.routeUac2('dac-b'), isFalse);

    expect(uac2.clearCalls, 1);
    expect(link.uac2Status.routeHeld, isFalse);
    expect(link.uac2Status.error, contains('dac-b'));
    expect(link.config.engine, LiteAudioEngine.androidManaged);
    expect(dsp.configuredEngine, LiteAudioEngine.androidManaged);
  });

  test(
    'disposing during a blocked commit does not notify a disposed link',
    () async {
      final _BlockingUpdateUac2 uac2 = _BlockingUpdateUac2();
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: MemoryBasicSettingsPort(),
        dsp: _DspWithOptions(),
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      await link.load();
      expect(await link.routeUac2('dac'), isTrue);

      final Future<bool> update = link.update(
        link.config.copyWith(uac2: link.config.uac2.copyWith(rawStream: true)),
      );
      await uac2.updateStarted.future;
      link.dispose();
      uac2.releaseUpdate.complete();

      expect(await update, isFalse);
    },
  );

  test('UAC2 route refresh reads the actual native format', () async {
    final _StatusUac2 uac2 = _StatusUac2();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: uac2,
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();
    expect(await link.routeUac2('dac'), isTrue);
    expect(link.uac2Status.currentFormat, isNull);

    await link.refreshUac2RouteStatus();

    expect(link.uac2Status.currentFormat?.sampleRate, 96000);
    expect(link.uac2Status.currentFormat?.bitDepth, 24);
  });

  test('streamInfo keeps output and source parameters distinct', () async {
    final _StreamInfoAudio audio = _StreamInfoAudio(
      engineSampleRateValue: 48000,
      bitDepthValue: 16,
      bitrateValue: 900000,
      channelsValue: 2,
    );
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: _Uac2(),
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);
    await link.load();
    await link.refreshStreamInfo();

    expect(link.streamInfo.value, '输出 48kHz 2ch · 源 16-Bit 900kbps');

    audio.emit(
      const BasicAudioState(playing: false, generation: 1, positionMs: 30000),
    );
    await link.refreshStreamInfo();
    expect(link.streamInfo.value, isEmpty);
  });

  test('streamInfo serializes refreshes with latest state winning', () async {
    final _SequencedStatusUac2 uac2 = _SequencedStatusUac2();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: uac2,
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);
    await link.load();
    expect(await link.routeUac2('dac'), isTrue);

    final Future<void> first = link.refreshStreamInfo();
    await uac2.firstStarted.future;
    final Future<void> second = link.refreshStreamInfo();
    uac2.releaseFirst.complete();
    await Future.wait(<Future<void>>[first, second]);

    expect(uac2.statusCalls, 2);
    expect(link.uac2Status.currentFormat?.sampleRate, 96000);
    expect(link.streamInfo.value, '96kHz 24-Bit');
  });

  test('updateUac2 reports a failed active-route reapply', () async {
    final _RichUac2 uac2 = _RichUac2();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: uac2,
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();
    expect(await link.routeUac2('dac'), isTrue);

    uac2.rejectRoutes = true;
    expect(
      await link.updateUac2(link.config.uac2.copyWith(autoReconnect: false)),
      isFalse,
    );
  });

  test('selecting a managed engine releases an active UAC2 route', () async {
    final _Uac2 uac2 = _Uac2();
    final _Audio audio = _Audio();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: uac2,
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();
    await link.routeUac2('dac');
    expect(link.uac2Status.active, isTrue);

    expect(await link.selectEngine(LiteAudioEngine.lowLatency), isTrue);

    expect(link.uac2Status.active, isFalse);
    expect(link.config.engine, LiteAudioEngine.lowLatency);
    expect(link.config.uac2.autoEngageUsbDac, isFalse);
    expect(dsp.configuredEngine, LiteAudioEngine.lowLatency);
    expect(uac2.clearCalls, greaterThanOrEqualTo(1));
    expect(audio.reloadCalls, 2);
    expect(audio.lastReloadResumePlayback, isFalse);
    expect(audio.state.playing, isFalse);
  });

  test(
    'selecting the default engine releases DAC and rebuilds output',
    () async {
      final _Uac2 uac2 = _Uac2();
      final _Audio audio = _Audio();
      final LiteAudioLink link = LiteAudioLink(
        audio: audio,
        storage: MemoryBasicSettingsPort(),
        dsp: _Dsp(),
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      addTearDown(link.dispose);
      await link.load();
      await link.routeUac2('dac');
      expect(link.uac2Status.active, isTrue);
      audio.reloadCalls = 0;

      expect(await link.selectEngine(LiteAudioEngine.androidManaged), isTrue);

      expect(link.uac2Status.routeHeld, isFalse);
      expect(link.config.engine, LiteAudioEngine.androidManaged);
      expect(audio.reloadCalls, 1);
      expect(audio.lastReloadResumePlayback, isFalse);
      expect(audio.state.playing, isFalse);
    },
  );

  test('failed route clear does not select a managed engine', () async {
    final _ClearFailureUac2 uac2 = _ClearFailureUac2();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: uac2,
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);
    await link.load();
    expect(await link.routeUac2('dac'), isTrue);

    expect(await link.selectEngine(LiteAudioEngine.lowLatency), isFalse);
    expect(link.config.engine, LiteAudioEngine.usbDac);
    expect(link.uac2Status.active, isTrue);
    expect(link.uac2Status.error, contains('会话停止'));
  });

  test(
    'managed selection releases an unhealthy but claimed UAC2 route',
    () async {
      final _UnhealthyStatusUac2 uac2 = _UnhealthyStatusUac2();
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: MemoryBasicSettingsPort(),
        dsp: _Dsp(),
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      addTearDown(link.dispose);
      await link.load();
      expect(await link.routeUac2('dac'), isTrue);

      uac2.unhealthy = true;
      await link.refreshUac2RouteStatus();
      expect(link.uac2Status.active, isFalse);
      expect(link.uac2Status.routeHeld, isTrue);

      expect(await link.selectEngine(LiteAudioEngine.lowLatency), isTrue);
      expect(uac2.clearCalls, 1);
      expect(link.config.engine, LiteAudioEngine.lowLatency);
      expect(link.uac2Status.routeHeld, isFalse);
    },
  );

  test(
    'managed engine selection during UAC2 recovery keeps the requested engine',
    () async {
      final _BlockingClearUac2 uac2 = _BlockingClearUac2();
      final _Dsp dsp = _Dsp();
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: MemoryBasicSettingsPort(),
        dsp: dsp,
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      addTearDown(link.dispose);
      await link.load();
      expect(await link.routeUac2('dac'), isTrue);

      uac2.unhealthy = true;
      await link.refreshUac2RouteStatus();
      await uac2.clearStarted.future;
      final Future<bool> selection = link.selectEngine(
        LiteAudioEngine.lowLatency,
      );
      uac2.releaseClear.complete();

      expect(await selection, isTrue);
      expect(link.config.engine, LiteAudioEngine.lowLatency);
      expect(dsp.configuredEngine, LiteAudioEngine.lowLatency);
    },
  );

  test(
    'an unhealthy active route falls back and releases automatically',
    () async {
      final _UnhealthyStatusUac2 uac2 = _UnhealthyStatusUac2();
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: MemoryBasicSettingsPort(),
        dsp: _Dsp(),
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      addTearDown(link.dispose);
      await link.load();
      expect(await link.routeUac2('dac'), isTrue);

      uac2.unhealthy = true;
      await link.refreshUac2RouteStatus();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(uac2.clearCalls, 1);
      expect(link.uac2Status.routeHeld, isFalse);
      expect(link.config.engine, LiteAudioEngine.androidManaged);
      expect(link.engineStatus.active, isTrue);
    },
  );

  test(
    'a route released after a failed clear still falls back to managed output',
    () async {
      final _DelayedReleaseUac2 uac2 = _DelayedReleaseUac2();
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: MemoryBasicSettingsPort(),
        dsp: _Dsp(),
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      addTearDown(link.dispose);
      await link.load();
      expect(await link.routeUac2('dac'), isTrue);

      uac2.unhealthy = true;
      await link.refreshUac2RouteStatus();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(link.uac2Status.routeHeld, isTrue);
      expect(link.config.engine, LiteAudioEngine.usbDac);

      uac2.released = true;
      await link.refreshUac2RouteStatus();

      expect(link.uac2Status.routeHeld, isFalse);
      expect(link.config.engine, LiteAudioEngine.androidManaged);
      expect(link.engineStatus.active, isTrue);
    },
  );

  test(
    'a failed held UAC2 route releases the interface and falls back',
    () async {
      final _HeldRouteFailureUac2 uac2 = _HeldRouteFailureUac2();
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: MemoryBasicSettingsPort(),
        dsp: _Dsp(),
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      addTearDown(link.dispose);
      await link.load();

      expect(await link.routeUac2('dac'), isFalse);
      expect(uac2.clearCalls, 1);
      expect(link.uac2Status.routeHeld, isFalse);
      expect(link.config.engine, LiteAudioEngine.androidManaged);
      expect(link.engineStatus.active, isTrue);
    },
  );

  test('managed engine selection suppresses later UAC2 auto-engage', () async {
    final _RichUac2 uac2 = _RichUac2();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: uac2,
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();

    uac2.available = const <LiteUac2Device>[
      LiteUac2Device(
        id: 'usb-dac',
        productName: 'Portable DAC',
        sampleRates: <int>[48000],
        hasPermission: true,
      ),
    ];
    expect(await link.routeUac2('usb-dac'), isTrue);
    expect(await link.selectEngine(LiteAudioEngine.lowLatency), isTrue);
    final int routeCalls = uac2.routeCalls;

    await link.refreshUac2();
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(uac2.routeCalls, routeCalls);
    expect(link.uac2Status.active, isFalse);
    expect(link.config.engine, LiteAudioEngine.lowLatency);
  });

  test('clear route waits for an in-flight UAC2 route', () async {
    final _BlockingRouteUac2 uac2 = _BlockingRouteUac2();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: uac2,
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();

    final Future<bool> route = link.routeUac2('dac');
    await uac2.routeStarted.future;
    final Future<bool> clear = link.routeUac2('');
    expect(uac2.clearCalls, 0);
    uac2.releaseRoute.complete();

    expect(await route, isTrue);
    expect(await clear, isTrue);
    expect(uac2.clearCalls, 1);
    expect(link.uac2Status.active, isFalse);
    expect(link.config.engine, LiteAudioEngine.androidManaged);
  });

  test('UAC2 route rolls back when USB engine configuration fails', () async {
    final _Uac2 uac2 = _Uac2();
    final _Dsp dsp = _Dsp()..failUsb = true;
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: uac2,
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);
    await link.load();

    expect(await link.routeUac2('dac'), isFalse);
    expect(uac2.clearCalls, 1);
    expect(link.uac2Status.active, isFalse);
    expect(link.config.engine, LiteAudioEngine.androidManaged);
    expect(link.engineStatus.active, isTrue);
    expect(dsp.configuredEngine, LiteAudioEngine.androidManaged);
  });

  test('failed USB stop keeps the route and reports failure', () async {
    final _ClearFailureUac2 uac2 = _ClearFailureUac2();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: uac2,
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();
    expect(await link.routeUac2('dac'), isTrue);

    expect(await link.routeUac2(''), isFalse);
    expect(link.uac2Status.active, isTrue);
    expect(link.uac2Status.error, contains('会话停止'));
    expect(dsp.configuredEngine, LiteAudioEngine.usbDac);
  });

  test('clear route returns to system-managed output', () async {
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();
    await link.routeUac2('dac');
    await link.routeUac2('');
    expect(link.config.engine, LiteAudioEngine.androidManaged);
    expect(dsp.configuredEngine, LiteAudioEngine.androidManaged);
  });

  test('dispose releases DSP and audio once', () async {
    final _Audio audio = _Audio();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
    );
    await link.load();
    await link.disposeAudio();
    link.dispose();
    expect(dsp.releaseCount, 1);
    expect(audio.calls.where((String call) => call == 'dispose'), hasLength(1));
  });

  test('shutdown disposes the link and releases audio once', () async {
    final _Audio audio = _Audio();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: _Uac2(),
      storageKey: 'lite-audio-config',
    );
    await link.load();
    await link.shutdown();
    await link.shutdown();
    expect(dsp.releaseCount, 1);
    expect(audio.calls.where((String call) => call == 'dispose'), hasLength(1));
  });

  test('UAC2 hot-plug auto-engages direct USB and control state', () async {
    final _Dsp dsp = _Dsp();
    final _RichUac2 uac2 = _RichUac2();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: uac2,
      storageKey: 'lite-audio-config',
    );
    await link.load();
    uac2.emitDevices(const <LiteUac2Device>[
      LiteUac2Device(
        id: 'usb-dac',
        productName: 'Portable DAC',
        sampleRates: <int>[48000, 192000],
        bitDepths: <int>[24, 32],
      ),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(link.uac2Status.active, isTrue);
    expect(link.config.engine, LiteAudioEngine.usbDac);
    expect(uac2.playbackActive, isTrue);
    expect(uac2.exclusive, isFalse);
    expect(dsp.configuredEngine, LiteAudioEngine.usbDac);
    addTearDown(link.dispose);
  });

  test('UAC2 hot-plug prefers an already authorized DAC', () async {
    final _RichUac2 uac2 = _RichUac2();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: uac2,
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);
    await link.load();

    uac2.emitDevices(const <LiteUac2Device>[
      LiteUac2Device(id: 'unauthorized-dac'),
      LiteUac2Device(id: 'authorized-dac', hasPermission: true),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(uac2.routedDeviceIds, <String>['authorized-dac']);
    expect(link.uac2Status.deviceId, 'authorized-dac');
    expect(link.config.engine, LiteAudioEngine.usbDac);
  });

  test(
    'permission notification does not duplicate an explicit route',
    () async {
      final Completer<void> started = Completer<void>();
      final Completer<void> gate = Completer<void>();
      final _BlockingPermissionUac2 uac2 = _BlockingPermissionUac2()
        ..permissionStarted = started
        ..permissionGate = gate;
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: MemoryBasicSettingsPort(),
        dsp: _Dsp(),
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      addTearDown(link.dispose);
      await link.load();

      final Future<bool> route = link.routeUac2('dac');
      await started.future;
      uac2.emitDevices(const <LiteUac2Device>[
        LiteUac2Device(id: 'dac', hasPermission: true),
      ]);
      gate.complete();

      expect(await route, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(uac2.routeCalls, 1);
      expect(link.uac2Status.deviceId, 'dac');
    },
  );

  test('startup auto-engages an already authorized USB DAC', () async {
    final _Dsp dsp = _Dsp();
    final _RichUac2 uac2 = _RichUac2()
      ..available = const <LiteUac2Device>[
        LiteUac2Device(
          id: 'usb-dac',
          productName: 'Portable DAC',
          hasPermission: true,
        ),
      ];
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: uac2,
      storageKey: 'lite-audio-config',
    );
    addTearDown(link.dispose);
    await link.load();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(uac2.routeCalls, 1);
    expect(link.uac2Status.active, isTrue);
    expect(link.config.engine, LiteAudioEngine.usbDac);
    expect(dsp.configuredEngine, LiteAudioEngine.usbDac);
  });

  test('startup adopts a retained route when auto-engage is off', () async {
    final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort(
      values: <String, String>{
        'lite-audio-config': '{"schemaVersion":4,"engine":"usbDac","uac2":{"autoEngageUsbDac":false}}',
      },
    );
    final _RetainedUac2 uac2 = _RetainedUac2();
    final _Audio audio = _Audio();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: storage,
      dsp: dsp,
      uac2: uac2,
      storageKey: 'lite-audio-config',
      streamInfoPollingEnabled: false,
    );
    addTearDown(link.dispose);

    await link.load();

    expect(uac2.routeCalls, 0);
    expect(link.uac2Status.active, isTrue);
    expect(link.config.engine, LiteAudioEngine.usbDac);
    expect(dsp.configuredEngine, LiteAudioEngine.usbDac);
    expect(storage.values['lite-audio-config'], contains('"engine":"usbDac"'));
    expect(audio.reloadCalls, 1);
  });

  test(
    'startup adopts an active route before auto-engaging another DAC',
    () async {
      final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort(
        values: <String, String>{
          'lite-audio-config':
              '{"schemaVersion":4,"uac2":{"autoEngageUsbDac":true}}',
        },
      );
      final _RetainedUac2 uac2 = _RetainedUac2();
      final _Dsp dsp = _Dsp();
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: storage,
        dsp: dsp,
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      addTearDown(link.dispose);

      await link.load();

      expect(uac2.routeCalls, 0);
      expect(link.uac2Status.deviceId, 'dac');
      expect(link.config.engine, LiteAudioEngine.usbDac);
      expect(dsp.configuredEngine, LiteAudioEngine.usbDac);
    },
  );

  test('UAC2 hot-plug does not auto-route when disabled', () async {
    final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort(
      values: <String, String>{
        'lite-audio-config': '{"uac2":{"autoEngageUsbDac":false}}',
      },
    );
    final _RichUac2 uac2 = _RichUac2();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: storage,
      dsp: _Dsp(),
      uac2: uac2,
      storageKey: 'lite-audio-config',
    );
    await link.load();
    uac2.emitDevices(const <LiteUac2Device>[
      LiteUac2Device(id: 'usb-dac', productName: 'Portable DAC'),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(uac2.routeCalls, 0);
    expect(link.uac2Status.active, isFalse);
    addTearDown(link.dispose);
  });

  test('UAC2 auto-reconnect restores the same direct route', () async {
    final _RichUac2 uac2 = _RichUac2();
    final _Audio audio = _Audio();
    final LiteAudioLink link = LiteAudioLink(
      audio: audio,
      storage: MemoryBasicSettingsPort(),
      dsp: _Dsp(),
      uac2: uac2,
      storageKey: 'lite-audio-config',
    );
    await link.load();
    const LiteUac2Device device = LiteUac2Device(
      id: 'usb-dac',
      productName: 'Portable DAC',
      vendorId: 0x1234,
      productId: 0x5678,
      serial: 'SN-1',
    );
    uac2.emitDevices(const <LiteUac2Device>[device]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(link.uac2Status.active, isTrue);

    uac2.emitDevices(const <LiteUac2Device>[]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(link.uac2Status.active, isFalse);
    expect(link.uac2Status.warning, contains('等待重新枚举'));
    expect(link.config.engine, LiteAudioEngine.androidManaged);
    expect(link.engineStatus.active, isTrue);
    expect(audio.reloadCalls, 2);
    expect(audio.state.playing, isTrue);

    uac2.emitDevices(const <LiteUac2Device>[device]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(link.uac2Status.active, isTrue);
    expect(link.config.engine, LiteAudioEngine.usbDac);
    expect(uac2.playbackActive, isTrue);
    addTearDown(link.dispose);
  });

  test(
    'UAC2 auto-reconnect still works when auto-engage is disabled',
    () async {
      final MemoryBasicSettingsPort storage = MemoryBasicSettingsPort(
        values: <String, String>{
          'lite-audio-config': '{"schemaVersion":4,"uac2":{"autoEngageUsbDac":false,"autoReconnect":true}}',
        },
      );
      final _RichUac2 uac2 = _RichUac2();
      uac2.routeStatus = const LiteUac2Status(
        deviceId: 'usb-dac',
        connected: true,
        active: true,
        state: LiteUac2State.streaming,
      );
      final LiteAudioLink link = LiteAudioLink(
        audio: _Audio(),
        storage: storage,
        dsp: _Dsp(),
        uac2: uac2,
        storageKey: 'lite-audio-config',
        streamInfoPollingEnabled: false,
      );
      await link.load();
      const LiteUac2Device device = LiteUac2Device(
        id: 'usb-dac',
        productName: 'Portable DAC',
        vendorId: 0x1234,
        productId: 0x5678,
        serial: 'SN-1',
      );
      uac2.emitDevices(const <LiteUac2Device>[device]);
      expect(uac2.routeCalls, 0);
      expect(await link.routeUac2(device.id), isTrue);
      expect(link.config.engine, LiteAudioEngine.usbDac);

      uac2.emitDevices(const <LiteUac2Device>[]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(link.config.engine, LiteAudioEngine.androidManaged);

      uac2.emitDevices(const <LiteUac2Device>[device]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(uac2.routeCalls, 2);
      expect(link.uac2Status.active, isTrue);
      expect(link.config.engine, LiteAudioEngine.usbDac);
      addTearDown(link.dispose);
    },
  );

  test('failed UAC2 reconnect returns to managed output', () async {
    final _RichUac2 uac2 = _RichUac2();
    final _Dsp dsp = _Dsp();
    final LiteAudioLink link = LiteAudioLink(
      audio: _Audio(),
      storage: MemoryBasicSettingsPort(),
      dsp: dsp,
      uac2: uac2,
      storageKey: 'lite-audio-config',
    );
    await link.load();
    const LiteUac2Device device = LiteUac2Device(
      id: 'usb-dac',
      productName: 'Portable DAC',
      vendorId: 0x1234,
      productId: 0x5678,
      serial: 'SN-1',
    );
    uac2.emitDevices(const <LiteUac2Device>[device]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(link.uac2Status.active, isTrue);

    uac2.emitDevices(const <LiteUac2Device>[]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    uac2.rejectRoutes = true;
    uac2.emitDevices(const <LiteUac2Device>[device]);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(link.uac2Status.active, isFalse);
    expect(link.config.engine, LiteAudioEngine.androidManaged);
    expect(dsp.configuredEngine, LiteAudioEngine.androidManaged);
    addTearDown(link.dispose);
  });
}
