import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/lite/audio/flick/lite_flick_dsp_port.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_dsp.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_models.dart';
import 'package:rhine_music_database/lite/flick_bridge/audio/equalizer.dart'
    as rust_eq;
import 'package:rhine_music_database/lite/flick_bridge/audio/engine.dart'
    as rust_engine;

void main() {
  test('all Lite engines keep Android direct USB enabled', () {
    for (final LiteAudioEngine engine in LiteAudioEngine.values) {
      final FlickEngineConfiguration configuration =
          flickEngineConfigurationFor(engine);
      expect(
        configuration.highResMode,
        isFalse,
        reason: '${engine.name} must not disable direct USB',
      );
    }
    expect(
      flickEngineConfigurationFor(LiteAudioEngine.usbDac).audioApi,
      rust_engine.AudioApiPreference.aAudio,
    );
    expect(
      flickEngineConfigurationFor(LiteAudioEngine.androidManaged).audioApi,
      rust_engine.AudioApiPreference.auto,
    );
    expect(
      flickEngineConfigurationFor(LiteAudioEngine.lowLatency).audioApi,
      rust_engine.AudioApiPreference.aAudio,
    );
  });

  test('DAP bit-perfect follows the UAC2 bit-perfect preference', () {
    expect(
      flickOutputConfigurationFor(const LiteUac2Settings(bitPerfect: false))
          .dapBitPerfect,
      isFalse,
    );
    final FlickOutputConfiguration enabled = flickOutputConfigurationFor(
      const LiteUac2Settings(bitPerfect: true, rawStream: false),
    );
    expect(enabled.dapBitPerfect, isTrue);
    expect(enabled.pipelinePassthrough, isTrue);
  });

  test('cold playback before settings load is not a DSP failure', () async {
    final _FakeDspBackend backend = _FakeDspBackend()..audioInitialized = true;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );

    final LiteDspStatus staged = await port.applyStaged();
    final LiteDspStatus replayed = await port.reapplyAfterEngineStart();

    expect(staged.message, isEmpty);
    expect(staged.skipped, contains('等待音频设置加载'));
    expect(replayed.message, isEmpty);
    expect(replayed.skipped, contains('等待音频设置加载'));
  });

  test(
    'Flick DSP stages before engine start and applies the full chain',
    () async {
      final _FakeDspBackend backend = _FakeDspBackend();
      final LiteFlickDspPort port = LiteFlickDspPort(
        backend: backend,
        performanceLogging: false,
      );
      final LiteAudioConfig config = LiteAudioConfig(
        engine: LiteAudioEngine.usbDac,
        eq: const LiteEqualizerConfig(
          enabled: true,
          preampDb: 2,
          tone: LiteToneControl(lowDb: 3, midDb: -2, highDb: 1),
        ),
        graphicEq: const <double>[-3, 2, 0, 0, 4, -1, 0, 1, 0, -2],
        compressor: const LiteCompressorConfig(
          enabled: true,
          thresholdDb: -24,
          ratio: 4,
          attackMs: 8,
          releaseMs: 180,
          makeupGainDb: 3,
        ),
        limiter: const LiteLimiterConfig(
          enabled: true,
          inputGainDb: 1,
          ceilingDb: -.3,
          releaseMs: 60,
        ),
        fx: const LiteFxConfig(
          enabled: true,
          balance: .2,
          tempo: .8,
          damp: .4,
          filterHz: 7200,
          delayMs: 320,
          size: .7,
          mix: .4,
          feedback: .5,
          width: 1.4,
        ),
        convolver: const LiteConvolverConfig(
          enabled: true,
          path: '/music/room.wav',
          displayName: 'room.wav',
          mix: .65,
        ),
        extendedVolume: 1.5,
        antlClip: true,
      );
      final LiteAudioPayload payload = buildLiteAudioPayload(
        config,
        audioSessionId: 9,
      );

      final LiteEngineStatus engine = await port.configureEngine(
        LiteAudioEngine.usbDac,
        deviceId: 'usb-1',
      );
      expect(engine.active, isTrue);
      expect(backend.configuredEngine, LiteAudioEngine.usbDac);

      backend.audioInitialized = false;
      final LiteDspStatus staged = await port.apply(payload);
      expect(staged.applied, isEmpty);
      expect(staged.skipped, contains('等待 Flick 引擎启动后应用'));

      backend.audioInitialized = true;
      final LiteDspStatus applied = await port.applyStaged();
      expect(applied.sessionId, 9);
      expect(
        applied.applied,
        containsAll(<String>[
          '均衡器',
          '压缩器',
          '限制器',
          '空间与时间 FX',
          '卷积脉冲响应',
          '扩展音量',
        ]),
      );
      expect(backend.eqEnabled, isTrue);
      expect(backend.preampDb, 2);
      expect(backend.eqBands.length, 9);
      expect(backend.compressorEnabled, isTrue);
      expect(backend.thresholdDb, -24);
      expect(backend.limiterEnabled, isTrue);
      expect(backend.limiterCeilingDb, -.3);
      expect(backend.fxEnabled, isTrue);
      expect(backend.fxWidth, 1.4);
      expect(backend.loadedIr, '/music/room.wav');
      expect(backend.convolverEnabled, isTrue);
      expect(backend.convolverMix, .65);
      expect(backend.extendedGainDb, closeTo(3.52, .01));

      await port.release();
      expect(backend.resetCalls, 1);
    },
  );

  test('disabled DSP disables every native stage', () async {
    final _FakeDspBackend backend = _FakeDspBackend()..audioInitialized = true;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );
    final LiteDspStatus status = await port.apply(
      buildLiteAudioPayload(const LiteAudioConfig(), audioSessionId: 1),
    );
    expect(status.applied, isEmpty);
    expect(status.skipped, isEmpty);
    expect(backend.eqEnabled, isFalse);
    expect(backend.compressorEnabled, isFalse);
    expect(backend.limiterEnabled, isFalse);
    expect(backend.fxEnabled, isFalse);
    expect(backend.convolverEnabled, isFalse);
    expect(backend.loadedIr, isNull);
    expect(backend.extendedGainDb, 0);
    expect(backend.audioRestorationEnabled, isFalse);
  });

  test('convolver-only configuration applies the selected IR', () async {
    final _FakeDspBackend backend = _FakeDspBackend()..audioInitialized = true;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );
    final LiteDspStatus status = await port.apply(
      buildLiteAudioPayload(
        const LiteAudioConfig(
          convolver: LiteConvolverConfig(
            enabled: true,
            path: '/tmp/room.wav',
            displayName: 'Room',
            mix: .4,
          ),
        ),
        audioSessionId: 1,
      ),
    );

    expect(status.applied, contains('卷积脉冲响应'));
    expect(backend.loadedIr, '/tmp/room.wav');
    expect(backend.convolverEnabled, isTrue);
    expect(backend.convolverMix, .4);
  });

  test('unchanged convolver path is not decoded on every DSP update', () async {
    final _FakeDspBackend backend = _FakeDspBackend()..audioInitialized = true;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );
    LiteAudioPayload payload(double preampDb) => buildLiteAudioPayload(
      LiteAudioConfig(
        eq: LiteEqualizerConfig(enabled: true, preampDb: preampDb),
        convolver: const LiteConvolverConfig(
          enabled: true,
          path: '/tmp/room.wav',
          displayName: 'Room',
        ),
      ),
      audioSessionId: 1,
    );

    await port.apply(payload(-1));
    await port.apply(payload(-2));

    expect(backend.loadIrCalls, 1);
  });

  test('engine restart reloads the same convolver path', () async {
    final _FakeDspBackend backend = _FakeDspBackend()..audioInitialized = true;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );
    final LiteAudioPayload payload = buildLiteAudioPayload(
      const LiteAudioConfig(
        convolver: LiteConvolverConfig(
          enabled: true,
          path: '/tmp/room.wav',
          displayName: 'Room',
        ),
      ),
      audioSessionId: 1,
    );

    await port.apply(payload);
    await port.reapplyAfterEngineStart();

    expect(backend.loadIrCalls, 2);
    expect(backend.convolverEnabled, isTrue);
  });

  test('DSP payload applications cannot interleave native setters', () async {
    final _FakeDspBackend backend = _FakeDspBackend()..audioInitialized = true;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );
    final Completer<void> started = Completer<void>();
    final Completer<void> gate = Completer<void>();
    backend
      ..eqStarted = started
      ..eqGate = gate;

    final Future<LiteDspStatus> first = port.apply(
      buildLiteAudioPayload(
        const LiteAudioConfig(
          eq: LiteEqualizerConfig(enabled: true, preampDb: -1),
        ),
        audioSessionId: 1,
      ),
    );
    await started.future;
    final Future<LiteDspStatus> second = port.apply(
      buildLiteAudioPayload(
        const LiteAudioConfig(
          eq: LiteEqualizerConfig(enabled: true, preampDb: -2),
        ),
        audioSessionId: 1,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(backend.eqCalls, 1);

    gate.complete();
    await first;
    await second;
    expect(backend.eqCalls, 2);
    expect(backend.preampDb, -2);
  });

  test('release waits for an in-flight engine initialization', () async {
    final _FakeDspBackend backend = _FakeDspBackend()..audioInitialized = true;
    final Completer<void> started = Completer<void>();
    final Completer<void> gate = Completer<void>();
    backend
      ..ensureStarted = started
      ..ensureGate = gate;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );

    final Future<LiteEngineStatus> configure = port.configureEngine(
      LiteAudioEngine.lowLatency,
    );
    await started.future;
    final Future<void> release = port.release();
    gate.complete();

    final LiteEngineStatus status = await configure;
    expect(status.active, isFalse);
    expect(status.error, contains('释放'));
    await release;
    expect(backend.configuredEngine, isNull);
    expect(backend.resetCalls, 1);
  });

  test('graphic EQ keeps the ten configured frequency positions', () async {
    final _FakeDspBackend backend = _FakeDspBackend()..audioInitialized = true;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );
    const List<double> graphicEq = <double>[1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
    await port.apply(
      buildLiteAudioPayload(
        const LiteAudioConfig(
          eq: LiteEqualizerConfig(
            enabled: true,
            tone: LiteToneControl(lowDb: 3, midDb: -2, highDb: 1),
          ),
          graphicEq: graphicEq,
        ),
        audioSessionId: 1,
      ),
    );

    expect(backend.eqBands.first.freqHz, 80);
    expect(backend.eqBands.first.gainDb, 3);
    final List<rust_eq.EqBandSpec> graphicBands = backend.eqBands
        .skip(1)
        .take(10)
        .toList(growable: false);
    expect(
      graphicBands.map((rust_eq.EqBandSpec band) => band.freqHz),
      LiteAudioConfig.defaultGraphicFrequenciesHz,
    );
    expect(
      graphicBands.map((rust_eq.EqBandSpec band) => band.gainDb),
      graphicEq,
    );
    expect(backend.eqBands.last.freqHz, 12000);
    expect(backend.eqBands.last.gainDb, 1);
  });

  test('bit-perfect options bypass software DSP', () async {
    final _FakeDspBackend backend = _FakeDspBackend()..audioInitialized = true;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );
    await port.applyOptions(const LiteUac2Settings(bitPerfect: true));
    final LiteDspStatus status = await port.apply(
      buildLiteAudioPayload(
        const LiteAudioConfig(
          eq: LiteEqualizerConfig(enabled: true, preampDb: 6),
          compressor: LiteCompressorConfig(enabled: true),
          fx: LiteFxConfig(enabled: true),
          audioRestoration: LiteAudioRestorationConfig(enabled: true),
        ),
        audioSessionId: 1,
      ),
    );
    expect(status.applied, isEmpty);
    expect(status.skipped.single, contains('Bit-perfect'));
    expect(backend.eqEnabled, isFalse);
    expect(backend.compressorEnabled, isFalse);
    expect(backend.fxEnabled, isFalse);
    expect(backend.audioRestorationEnabled, isFalse);
  });

  test(
    'bit-perfect option persists before engine start and reaches first payload',
    () async {
      final _FakeDspBackend backend = _FakeDspBackend()
        ..audioInitialized = false;
      final LiteFlickDspPort port = LiteFlickDspPort(
        backend: backend,
        performanceLogging: false,
      );
      await port.applyOptions(const LiteUac2Settings(bitPerfect: true));
      expect(backend.appliedOptions, isNotEmpty);
      expect(backend.appliedOptions.last.bitPerfect, isTrue);

      backend.audioInitialized = true;
      final LiteDspStatus status = await port.apply(
        buildLiteAudioPayload(
          const LiteAudioConfig(
            eq: LiteEqualizerConfig(enabled: true, preampDb: 6),
            audioRestoration: LiteAudioRestorationConfig(enabled: true),
          ),
          audioSessionId: 1,
        ),
      );
      expect(backend.appliedOptions.last.bitPerfect, isTrue);
      expect(backend.eqEnabled, isFalse);
      expect(backend.audioRestorationEnabled, isFalse);
      expect(status.skipped.single, contains('Bit-perfect'));
    },
  );

  test(
    'raw stream bypass persists before payload and replays on first play',
    () async {
      final _FakeDspBackend backend = _FakeDspBackend()
        ..audioInitialized = false;
      final LiteFlickDspPort port = LiteFlickDspPort(
        backend: backend,
        performanceLogging: false,
      );
      await port.applyOptions(const LiteUac2Settings(rawStream: true));
      expect(backend.appliedOptions.last.rawStream, isTrue);

      backend.audioInitialized = true;
      final LiteDspStatus staged = await port.applyStaged();
      expect(staged.skipped, contains('等待音频设置加载'));
      expect(backend.appliedOptions.last.rawStream, isTrue);
      expect(backend.audioRestorationEnabled, isFalse);

      final LiteDspStatus status = await port.apply(
        buildLiteAudioPayload(
          const LiteAudioConfig(
            eq: LiteEqualizerConfig(enabled: true, preampDb: 4),
            audioRestoration: LiteAudioRestorationConfig(enabled: true),
          ),
          audioSessionId: 1,
        ),
      );
      expect(backend.appliedOptions.last.rawStream, isTrue);
      expect(backend.eqEnabled, isFalse);
      expect(backend.audioRestorationEnabled, isFalse);
      expect(status.skipped.single, contains('原始流'));
    },
  );

  test('unverified passthrough keeps the existing DSP chain', () async {
    final _FakeDspBackend backend = _FakeDspBackend()
      ..audioInitialized = true
      ..passthroughAllowedValue = false
      ..eqEnabled = true;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );
    await port.applyOptions(const LiteUac2Settings(bitPerfect: true));
    final LiteDspStatus status = await port.apply(
      buildLiteAudioPayload(
        const LiteAudioConfig(
          eq: LiteEqualizerConfig(enabled: true, preampDb: -3),
        ),
        audioSessionId: 1,
      ),
    );

    expect(status.skipped, contains(contains('未获验证')));
    expect(status.retained, isTrue);
    expect(status.active, isTrue);
    expect(backend.eqEnabled, isTrue);
    expect(backend.eqCalls, 0);
  });

  test(
    'unknown passthrough verification keeps the existing DSP chain',
    () async {
      final _FakeDspBackend backend = _FakeDspBackend()
        ..audioInitialized = true
        ..passthroughAllowedValue = null
        ..eqEnabled = true;
      final LiteFlickDspPort port = LiteFlickDspPort(
        backend: backend,
        performanceLogging: false,
      );
      await port.applyOptions(const LiteUac2Settings(rawStream: true));
      final LiteDspStatus status = await port.apply(
        buildLiteAudioPayload(
          const LiteAudioConfig(
            eq: LiteEqualizerConfig(enabled: true, preampDb: -3),
          ),
          audioSessionId: 1,
        ),
      );

      expect(status.skipped, contains(contains('无法读取')));
      expect(status.retained, isTrue);
      expect(backend.eqEnabled, isTrue);
      expect(backend.eqCalls, 0);
    },
  );

  test('engine restart reapplies DSP when passthrough is unverified', () async {
    final _FakeDspBackend backend = _FakeDspBackend()
      ..audioInitialized = true
      ..passthroughAllowedValue = false;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );
    await port.applyOptions(const LiteUac2Settings(bitPerfect: true));
    await port.apply(
      buildLiteAudioPayload(
        const LiteAudioConfig(compressor: LiteCompressorConfig(enabled: true)),
        audioSessionId: 1,
      ),
    );

    final LiteDspStatus status = await port.reapplyAfterEngineStart();

    expect(status.retained, isFalse);
    expect(status.skipped, contains(contains('新引擎已回退到软件 DSP')));
    expect(status.applied, contains('压缩器'));
    expect(backend.compressorEnabled, isTrue);
    expect(backend.appliedOptions.last.bitPerfect, isFalse);
    expect(backend.appliedOptions.last.rawStream, isFalse);
  });

  test('AutoEQ parametric bands replace the manual curve exactly', () async {
    final _FakeDspBackend backend = _FakeDspBackend()..audioInitialized = true;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );
    final LiteAudioPayload payload = buildLiteAudioPayload(
      const LiteAudioConfig(
        eq: LiteEqualizerConfig(
          enabled: true,
          preampDb: -6,
          autoEq: LiteAutoEqProfile(
            id: 'autoeq_demo',
            brand: 'Demo',
            model: 'Headphone',
            measurementType: 'over-ear',
            source: 'AutoEQ',
            preampDb: -6,
            bands: <LiteParametricEqBand>[
              LiteParametricEqBand(
                frequencyHz: 105,
                gainDb: -2,
                q: .7,
                type: LiteEqBandType.lowShelf,
              ),
              LiteParametricEqBand(frequencyHz: 3200, gainDb: 3, q: 1.2),
              LiteParametricEqBand(
                frequencyHz: 10000,
                gainDb: -4,
                q: .7,
                type: LiteEqBandType.highShelf,
              ),
            ],
          ),
        ),
        graphicEq: <double>[6, 6, 6, 6, 6, 6, 6, 6, 6, 6],
      ),
      audioSessionId: 1,
    );
    await port.apply(payload);
    expect(backend.eqBands, hasLength(3));
    expect(backend.eqBands.first.bandType, rust_eq.EqBandType.lowShelf);
    expect(backend.eqBands.first.freqHz, 105);
    expect(backend.eqBands[1].bandType, rust_eq.EqBandType.peaking);
    expect(backend.eqBands.last.bandType, rust_eq.EqBandType.highShelf);
  });

  test(
    'EQ mapping includes shelves, tone and every non-neutral graphic band',
    () {
      final List<rust_eq.EqBandSpec> bands = buildFlickEqBands(
        enabled: true,
        tone: const LiteToneControl(lowDb: 3, midDb: -2, highDb: 1),
        graphicEq: const <double>[-3, 2, 0, 0, 4, -1, 0, 1, 0, -2],
        frequencies: LiteAudioConfig.defaultGraphicFrequenciesHz,
      );
      expect(bands.first.bandType, rust_eq.EqBandType.lowShelf);
      expect(bands.first.freqHz, 80);
      expect(bands.last.bandType, rust_eq.EqBandType.highShelf);
      expect(bands.last.freqHz, 12000);
      expect(
        bands
            .where(
              (rust_eq.EqBandSpec band) =>
                  band.bandType == rust_eq.EqBandType.peaking,
            )
            .length,
        7,
      );
    },
  );

  test('audio restoration reaches the native DSP and is reported', () async {
    final _FakeDspBackend backend = _FakeDspBackend()..audioInitialized = true;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );
    final LiteDspStatus status = await port.apply(
      buildLiteAudioPayload(
        const LiteAudioConfig(
          audioRestoration: LiteAudioRestorationConfig(enabled: true),
        ),
        audioSessionId: 1,
      ),
    );
    expect(backend.audioRestorationEnabled, isTrue);
    expect(status.applied, contains('音频重构'));
  });

  test('audio restoration reports route or model unavailability', () async {
    final _FakeDspBackend backend = _FakeDspBackend()
      ..audioInitialized = true
      ..audioRestorationResult = false;
    final LiteFlickDspPort port = LiteFlickDspPort(
      backend: backend,
      performanceLogging: false,
    );
    final LiteDspStatus status = await port.apply(
      buildLiteAudioPayload(
        const LiteAudioConfig(
          audioRestoration: LiteAudioRestorationConfig(enabled: true),
        ),
        audioSessionId: 1,
      ),
    );
    expect(backend.audioRestorationEnabled, isTrue);
    expect(status.skipped, contains('音频重构仅在 DAC 独占且输出不低于 48 kHz/24-bit 时生效'));
  });
}

class _FakeDspBackend implements LiteFlickDspBackend {
  @override
  bool audioInitialized = false;
  bool? passthroughAllowedValue = true;
  LiteAudioEngine? configuredEngine;
  bool? eqEnabled;
  double? preampDb;
  List<rust_eq.EqBandSpec> eqBands = const <rust_eq.EqBandSpec>[];
  int eqCalls = 0;
  Completer<void>? eqStarted;
  Completer<void>? eqGate;
  bool? compressorEnabled;
  double? thresholdDb;
  bool? limiterEnabled;
  double? limiterCeilingDb;
  bool? fxEnabled;
  double? fxWidth;
  String? loadedIr;
  int loadIrCalls = 0;
  bool? convolverEnabled;
  double? convolverMix;
  double? extendedGainDb;
  bool? audioRestorationEnabled;
  bool audioRestorationResult = true;
  final List<LiteUac2Settings> appliedOptions = <LiteUac2Settings>[];
  int resetCalls = 0;
  Completer<void>? ensureStarted;
  Completer<void>? ensureGate;

  @override
  Future<void> ensureInitialized() async {
    ensureStarted?.complete();
    ensureStarted = null;
    final Completer<void>? gate = ensureGate;
    ensureGate = null;
    if (gate != null) await gate.future;
  }

  @override
  String get activeEngine => audioInitialized ? 'rust' : 'uninitialized';

  @override
  void configureEngine(LiteAudioEngine engine) {
    configuredEngine = engine;
  }

  @override
  Future<void> setEqualizer({
    required bool enabled,
    required double preampDb,
    required List<rust_eq.EqBandSpec> specs,
  }) async {
    eqCalls += 1;
    eqStarted?.complete();
    eqStarted = null;
    final Completer<void>? gate = eqGate;
    eqGate = null;
    if (gate != null) await gate.future;
    eqEnabled = enabled;
    this.preampDb = preampDb;
    eqBands = specs;
  }

  @override
  Future<void> setCompressor({
    required bool enabled,
    required double thresholdDb,
    required double ratio,
    required double attackMs,
    required double releaseMs,
    required double makeupGainDb,
  }) async {
    compressorEnabled = enabled;
    this.thresholdDb = thresholdDb;
  }

  @override
  Future<void> setLimiter({
    required bool enabled,
    required double inputGainDb,
    required double ceilingDb,
    required double releaseMs,
  }) async {
    limiterEnabled = enabled;
    limiterCeilingDb = ceilingDb;
  }

  @override
  Future<void> setFx({
    required bool enabled,
    required double balance,
    required double tempo,
    required double damp,
    required double filterHz,
    required double delayMs,
    required double size,
    required double mix,
    required double feedback,
    required double width,
  }) async {
    fxEnabled = enabled;
    fxWidth = width;
  }

  @override
  Future<void> setConvolver({
    required bool enabled,
    required double mix,
  }) async {
    convolverEnabled = enabled;
    convolverMix = mix;
  }

  @override
  Future<void> loadIr(String path) async {
    loadIrCalls += 1;
    loadedIr = path;
  }

  @override
  Future<void> clearIr() async {}

  @override
  Future<void> setExtendedGain(double gainDb) async {
    extendedGainDb = gainDb;
  }

  @override
  Future<bool> setAudioRestoration({required bool enabled}) async {
    audioRestorationEnabled = enabled;
    return enabled && audioRestorationResult;
  }

  @override
  Future<void> applyOptions(LiteUac2Settings settings) async {
    appliedOptions.add(settings);
  }

  @override
  Future<bool?> passthroughAllowed() async => passthroughAllowedValue;

  @override
  Future<void> reset() async {
    resetCalls += 1;
  }
}
