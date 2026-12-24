// [file] lite_flick_dsp_port.dart - 区块索引: [lite-flick-dsp-backend] [flick-native-dsp-backend] [lite-flick-dsp-port] [build-flick-eq-bands]
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../debug/lite_perf.dart';
import '../../flick_bridge/api/audio_api.dart' as rust_audio;
import '../../flick_bridge/audio/engine.dart' as rust_engine;
import '../../flick_bridge/audio/equalizer.dart' as rust_eq;
import '../lite_audio_dsp.dart';
import '../lite_audio_models.dart';
import '../lite_audio_ports.dart';
import 'lite_flick_runtime.dart';

// [lite-flick-dsp-backend] LiteFlickDspBackend
abstract interface class LiteFlickDspBackend {
  Future<void> ensureInitialized();

  bool get audioInitialized;

  void configureEngine(LiteAudioEngine engine);

  Future<void> setEqualizer({
    required bool enabled,
    required double preampDb,
    required List<rust_eq.EqBandSpec> specs,
  });

  Future<void> setCompressor({
    required bool enabled,
    required double thresholdDb,
    required double ratio,
    required double attackMs,
    required double releaseMs,
    required double makeupGainDb,
  });

  Future<void> setLimiter({
    required bool enabled,
    required double inputGainDb,
    required double ceilingDb,
    required double releaseMs,
  });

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
  });

  Future<void> setConvolver({required bool enabled, required double mix});

  Future<void> loadIr(String path);

  Future<void> clearIr();

  Future<void> setExtendedGain(double gainDb);

  Future<bool> setAudioRestoration({required bool enabled});

  Future<void> applyOptions(LiteUac2Settings settings);

  Future<bool?> passthroughAllowed();

  Future<void> reset();

  String get activeEngine;
}

typedef FlickEngineConfiguration = ({
  rust_engine.AudioApiPreference audioApi,
  bool highResMode,
});

typedef FlickOutputConfiguration = ({
  bool dapBitPerfect,
  bool pipelinePassthrough,
  bool tuning432Hz,
});

@visibleForTesting
FlickEngineConfiguration flickEngineConfigurationFor(LiteAudioEngine engine) =>
    switch (engine) {
      LiteAudioEngine.androidManaged => (
        audioApi: rust_engine.AudioApiPreference.auto,
        highResMode: false,
      ),
      LiteAudioEngine.lowLatency || LiteAudioEngine.usbDac => (
        audioApi: rust_engine.AudioApiPreference.aAudio,
        // Flick 的 high-res 模式会反向关闭 Android direct USB。UAC2 直传
        // 已经通过 nativeRegisterRustDirectUsbDevice 单独注册，不能在这里
        // 打开 high-res，否则即使路由显示活跃也会退回系统混音输出。
        highResMode: false,
      ),
    };

@visibleForTesting
FlickOutputConfiguration flickOutputConfigurationFor(
  LiteUac2Settings settings,
) {
  final LiteUac2Settings effective = settings.effectiveDspSettings;
  return (
    dapBitPerfect: effective.bitPerfect,
    pipelinePassthrough: effective.bitPerfect || effective.rawStream,
    tuning432Hz: effective.tuning432Hz,
  );
}

// [flick-native-dsp-backend] FlickNativeDspBackend
class FlickNativeDspBackend implements LiteFlickDspBackend {
  const FlickNativeDspBackend();

  @override
  Future<void> ensureInitialized() =>
      LiteFlickRuntime.instance.ensureInitialized();

  @override
  bool get audioInitialized =>
      LiteFlickRuntime.instance.initialized && rust_audio.audioIsInitialized();

  @override
  void configureEngine(LiteAudioEngine engine) {
    final FlickEngineConfiguration configuration = flickEngineConfigurationFor(
      engine,
    );
    rust_audio.audioSetAudioApi(preference: configuration.audioApi);
    rust_audio.audioSetHighResMode(enabled: configuration.highResMode);
  }

  @override
  Future<void> setEqualizer({
    required bool enabled,
    required double preampDb,
    required List<rust_eq.EqBandSpec> specs,
  }) => rust_audio.audioSetEqualizer(
    enabled: enabled,
    preampDb: preampDb,
    specs: specs,
  );

  @override
  Future<void> setCompressor({
    required bool enabled,
    required double thresholdDb,
    required double ratio,
    required double attackMs,
    required double releaseMs,
    required double makeupGainDb,
  }) => rust_audio.audioSetCompressor(
    enabled: enabled,
    thresholdDb: thresholdDb,
    ratio: ratio,
    attackMs: attackMs,
    releaseMs: releaseMs,
    makeupGainDb: makeupGainDb,
  );

  @override
  Future<void> setLimiter({
    required bool enabled,
    required double inputGainDb,
    required double ceilingDb,
    required double releaseMs,
  }) => rust_audio.audioSetLimiter(
    enabled: enabled,
    inputGainDb: inputGainDb,
    ceilingDb: ceilingDb,
    releaseMs: releaseMs,
  );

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
  }) => rust_audio.audioSetFx(
    enabled: enabled,
    balance: balance,
    tempo: tempo,
    damp: damp,
    filterHz: filterHz,
    delayMs: delayMs,
    size: size,
    mix: mix,
    feedback: feedback,
    width: width,
  );

  @override
  Future<void> setConvolver({required bool enabled, required double mix}) =>
      rust_audio.audioSetConvolver(enabled: enabled, mix: mix);

  @override
  Future<void> loadIr(String path) => rust_audio.audioLoadIr(path: path);

  @override
  Future<void> clearIr() => rust_audio.audioClearIr();

  @override
  Future<void> setExtendedGain(double gainDb) =>
      rust_audio.audioSetReplaygain(gainDb: gainDb);

  @override
  Future<bool> setAudioRestoration({required bool enabled}) async {
    try {
      final Object? value = await const MethodChannel(liteAudioChannelName)
          .invokeMethod<Object?>('audioRestorationSet', <String, Object?>{
            'enabled': enabled,
          });
      return value == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> applyOptions(LiteUac2Settings settings) async {
    final LiteUac2Settings effective = settings.effectiveDspSettings;
    final FlickOutputConfiguration output = flickOutputConfigurationFor(
      effective,
    );
    rust_audio.audioSetDsdOutputMode(
      mode: switch (effective.dsdOutputMode) {
        LiteDsdOutputMode.auto => 3,
        LiteDsdOutputMode.forcePcm => 0,
        LiteDsdOutputMode.forceDop => 1,
        LiteDsdOutputMode.native => 2,
      },
    );
    rust_audio.audioSetDsdBigEndianOverride(
      value: switch (effective.dsdByteOrder) {
        LiteDsdByteOrder.auto => null,
        LiteDsdByteOrder.littleEndian => false,
        LiteDsdByteOrder.bigEndian => true,
      },
    );
    rust_audio.audioSetSasWireVariant(
      variant: switch (effective.dsdWireVariant) {
        LiteDsdWireVariant.auto || LiteDsdWireVariant.beMsb => 0,
        LiteDsdWireVariant.leMsb => 1,
        LiteDsdWireVariant.beLsb => 2,
        LiteDsdWireVariant.leLsb => 3,
      },
    );
    rust_audio.audioSetSasWireGrouping(
      grouping: switch (effective.dsdWireGrouping) {
        LiteDsdWireGrouping.auto || LiteDsdWireGrouping.u8 => 2,
        LiteDsdWireGrouping.u32 => 0,
        LiteDsdWireGrouping.u16 => 1,
      },
    );
    rust_audio.audioSetDsdSubslotOverride(
      value: effective.dsdSubslotOverride == 0
          ? null
          : effective.dsdSubslotOverride,
    );
    rust_audio.audioSetDapBitPerfectEnabled(enabled: output.dapBitPerfect);
    rust_audio.audioSet432HzTuningEnabled(enabled: output.tuning432Hz);
    if (audioInitialized) {
      try {
        rust_audio.audioSetPipelineModePassthrough(
          enabled: output.pipelinePassthrough,
        );
      } on Object {
        // The setting is replayed after the next engine start. The engine may
        // reject a runtime switch while the new output is still unverified;
        // do not turn a deferred bit-perfect/raw request into a settings
        // failure before that rebuild happens.
      }
    }
  }

  @override
  Future<bool?> passthroughAllowed() async {
    if (!audioInitialized) return null;
    try {
      final rust_audio.AudioRuntimeDebugJsonState state = await rust_audio
          .audioGetRuntimeDebugJsonState();
      return state.passthroughAllowed;
    } on Object {
      return null;
    }
  }

  @override
  Future<void> reset() async {
    if (!audioInitialized) return;
    await setEqualizer(
      enabled: false,
      preampDb: 0,
      specs: const <rust_eq.EqBandSpec>[],
    );
    await setCompressor(
      enabled: false,
      thresholdDb: -18,
      ratio: 3,
      attackMs: 12,
      releaseMs: 140,
      makeupGainDb: 0,
    );
    await setLimiter(
      enabled: false,
      inputGainDb: 0,
      ceilingDb: -.8,
      releaseMs: 80,
    );
    await setFx(
      enabled: false,
      balance: 0,
      tempo: 1,
      damp: .35,
      filterHz: 6800,
      delayMs: 240,
      size: .55,
      mix: .25,
      feedback: .35,
      width: 1,
    );
    await setExtendedGain(0);
    await setAudioRestoration(enabled: false);
    await clearIr();
  }

  @override
  String get activeEngine {
    if (!LiteFlickRuntime.instance.initialized) return 'uninitialized';
    return rust_audio.audioGetActiveEngine();
  }
}

// [lite-flick-dsp-port] LiteFlickDspPort
class LiteFlickDspPort implements LiteAudioPort, LiteAudioOptionsPort {
  LiteFlickDspPort({
    LiteFlickDspBackend? backend,
    this.performanceLogging = kDebugMode,
  }) : _backend = backend ?? const FlickNativeDspBackend();

  final LiteFlickDspBackend _backend;
  final bool performanceLogging;

  LiteAudioPayload? _stagedPayload;
  LiteAudioEngine _engine = LiteAudioEngine.androidManaged;
  LiteUac2Settings _options = const LiteUac2Settings();
  String? _loadedIrPath;
  String _activeEngine = 'uninitialized';
  bool _disposed = false;
  Future<void> _operationTail = Future<void>.value();

  Future<T> _runExclusive<T>(Future<T> Function() operation) {
    final Completer<T> completer = Completer<T>();
    _operationTail = _operationTail.then((_) async {
      try {
        completer.complete(await operation());
      } on Object catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  @override
  Future<int?> audioSessionId() async => null;

  @override
  Future<LiteEngineStatus> configureEngine(
    LiteAudioEngine engine, {
    String? deviceId,
  }) => _runExclusive(() async {
    if (_disposed) {
      return LiteEngineStatus(engine: engine, error: 'DSP 已释放');
    }
    final Stopwatch watch = Stopwatch()..start();
    try {
      await _backend.ensureInitialized();
      if (_disposed) {
        return LiteEngineStatus(engine: engine, error: 'DSP 已释放');
      }
      _backend.configureEngine(engine);
      _engine = engine;
      _activeEngine = _backend.activeEngine;
      watch.stop();
      _perf('audio_engine_configure', watch.elapsed, <String, Object?>{
        'engine': engine.name,
        'active': _activeEngine,
      });
      return LiteEngineStatus(
        engine: engine,
        active: true,
        deviceId: deviceId ?? '',
        sessionId: 1,
        lowLatency: engine == LiteAudioEngine.lowLatency,
      );
    } on Object catch (error) {
      return LiteEngineStatus(engine: engine, error: error.toString());
    }
  });

  @override
  Future<LiteDspStatus> apply(LiteAudioPayload payload) async {
    if (_disposed) {
      return const LiteDspStatus(message: 'DSP 已释放');
    }
    _stagedPayload = payload;
    if (!_backend.audioInitialized) {
      return LiteDspStatus(
        sessionId: payload.audioSessionId,
        skipped: const <String>['等待 Flick 引擎启动后应用'],
      );
    }
    return _runExclusive(() async {
      // 首个播放会话开始时引擎可能刚由 prepareEngine 重建；在该引擎上先
      // 重放一次选项（bit-perfect / 原始流 / DSD），再下发完整 DSP 链。
      if (!(_options.bitPerfect || _options.rawStream) ||
          await _backend.passthroughAllowed() == true) {
        await _backend.applyOptions(_options);
      }
      return _applyPayload(payload, preserveUnverifiedDsp: true);
    });
  }

  Future<LiteDspStatus> applyStaged() async {
    if (_disposed) {
      return const LiteDspStatus(message: 'DSP 已释放');
    }
    final LiteAudioPayload? payload = _stagedPayload;
    if (!_backend.audioInitialized) {
      return const LiteDspStatus(skipped: <String>['等待 Flick 引擎启动后应用']);
    }
    final LiteUac2Settings options = _options;
    return _runExclusive(() async {
      if (payload == null) {
        if (!(options.bitPerfect || options.rawStream) ||
            await _backend.passthroughAllowed() == true) {
          await _backend.applyOptions(options);
          if (options.bitPerfect || options.rawStream) {
            await _backend.setAudioRestoration(enabled: false);
          }
        }
        return const LiteDspStatus(skipped: <String>['等待音频设置加载']);
      }
      await _backend.applyOptions(options);
      return _applyPayload(payload, preserveUnverifiedDsp: true);
    });
  }

  /// 新 Rust engine handle 不继承已加载 IR，普通缓存必须失效后完整重放。
  Future<LiteDspStatus> reapplyAfterEngineStart() async {
    if (_disposed) {
      return const LiteDspStatus(message: 'DSP 已释放');
    }
    _loadedIrPath = null;
    final LiteAudioPayload? payload = _stagedPayload;
    if (!_backend.audioInitialized || payload == null) {
      return applyStaged();
    }
    final LiteUac2Settings options = _options;
    return _runExclusive(() async {
      final bool passthroughVerified =
          await _backend.passthroughAllowed() == true;
      await _backend.applyOptions(
        (options.bitPerfect || options.rawStream) && !passthroughVerified
            ? options.copyWith(bitPerfect: false, rawStream: false)
            : options,
      );
      // The new engine starts with no DSP runtime state. If passthrough was
      // not verified, replay the configured chain instead of claiming that
      // the previous handle's state was retained.
      return _applyPayload(payload, preserveUnverifiedDsp: false);
    });
  }

  @override
  Future<void> applyOptions(LiteUac2Settings settings) async {
    if (_disposed) return;
    _options = settings.effectiveDspSettings;
    final LiteUac2Settings options = _options;
    await _runExclusive(() async {
      // bit-perfect 必须在下一台 Rust 引擎创建前写入 EngineManager；
      // 不能因引擎尚未播放就提前返回，否则首次播放仍会落回 DSP 模式。
      await _backend.applyOptions(options);
    });
  }

  Future<LiteDspStatus> _applyPayload(
    LiteAudioPayload payload, {
    required bool preserveUnverifiedDsp,
  }) async {
    final Stopwatch watch = Stopwatch()..start();
    final List<String> applied = <String>[];
    final List<String> skipped = <String>[];
    try {
      final Map<String, Object?> eqMap = payload.eq;
      if (_options.bitPerfect || _options.rawStream) {
        final bool passthroughVerified =
            await _backend.passthroughAllowed() == true;
        if (!passthroughVerified) {
          if (preserveUnverifiedDsp) {
            return LiteDspStatus(
              sessionId: payload.audioSessionId,
              skipped: const <String>['Bit-perfect/原始流模式未获验证或无法读取，已保留 DSP 配置'],
              retained: true,
            );
          }
          skipped.add('直通验证未通过，新引擎已回退到软件 DSP');
        } else {
          await _backend.setEqualizer(
            enabled: false,
            preampDb: 0,
            specs: const <rust_eq.EqBandSpec>[],
          );
          await _backend.setCompressor(
            enabled: false,
            thresholdDb: -18,
            ratio: 3,
            attackMs: 12,
            releaseMs: 140,
            makeupGainDb: 0,
          );
          await _backend.setLimiter(
            enabled: false,
            inputGainDb: 0,
            ceilingDb: -.8,
            releaseMs: 80,
          );
          await _backend.setFx(
            enabled: false,
            balance: 0,
            tempo: 1,
            damp: .35,
            filterHz: 6800,
            delayMs: 240,
            size: .55,
            mix: .25,
            feedback: .35,
            width: 1,
          );
          await _backend.setConvolver(enabled: false, mix: 1);
          await _backend.setExtendedGain(0);
          await _backend.setAudioRestoration(enabled: false);
          return LiteDspStatus(
            sessionId: payload.audioSessionId,
            skipped: const <String>['Bit-perfect/原始流模式会旁路软件 DSP，以保证数据逐位输出'],
          );
        }
      }
      final LiteToneControl tone = _tone(eqMap['tone']);
      final bool eqEnabled = payload.enabled && eqMap['enabled'] == true;
      final double preampDb = _number(eqMap['preampDb']);
      final List<rust_eq.EqBandSpec> specs = buildFlickEqBands(
        enabled: eqEnabled,
        tone: tone,
        graphicEq: payload.graphicEq,
        frequencies: LiteAudioConfig.defaultGraphicFrequenciesHz,
        parametricEq: <LiteParametricEqBand>[
          for (final Map<String, Object?> band in payload.parametricEq)
            LiteParametricEqBand.fromJson(band),
        ],
      );
      await _backend.setEqualizer(
        enabled: eqEnabled,
        preampDb: eqEnabled ? preampDb : 0,
        specs: specs,
      );
      if (eqEnabled && (specs.isNotEmpty || preampDb.abs() > .01)) {
        applied.add('均衡器');
      }

      final Map<String, Object?> compressor = payload.compressor;
      await _backend.setCompressor(
        enabled: compressor['enabled'] == true,
        thresholdDb: _number(compressor['thresholdDb'], -18),
        ratio: _number(compressor['ratio'], 3),
        attackMs: _number(compressor['attackMs'], 12),
        releaseMs: _number(compressor['releaseMs'], 140),
        makeupGainDb: _number(compressor['makeupGainDb']),
      );
      if (compressor['enabled'] == true) applied.add('压缩器');

      final Map<String, Object?> limiter = payload.limiter;
      await _backend.setLimiter(
        enabled: limiter['enabled'] == true,
        inputGainDb: _number(limiter['inputGainDb']),
        ceilingDb: _number(limiter['ceilingDb'], -.8),
        releaseMs: _number(limiter['releaseMs'], 80),
      );
      if (limiter['enabled'] == true) applied.add('限制器');

      final Map<String, Object?> fx = payload.fx;
      final bool fxEnabled = payload.enabled && fx['enabled'] == true;
      await _backend.setFx(
        enabled: fxEnabled,
        balance: _number(fx['balance']),
        tempo: _number(fx['tempo'], 1),
        damp: _number(fx['damp'], .35),
        filterHz: _number(fx['filterHz'], 6800),
        delayMs: _number(fx['delayMs'], 240),
        size: _number(fx['size'], .55),
        mix: _number(fx['mix'], .25),
        feedback: _number(fx['feedback'], .35),
        width: _number(fx['width'], 1),
      );
      if (fxEnabled) applied.add('空间与时间 FX');

      final Map<String, Object?> convolver = payload.convolver;
      final bool convolverEnabled =
          payload.enabled && convolver['enabled'] == true;
      final String convolverPath = (convolver['path'] as String? ?? '').trim();
      if (convolverEnabled && convolverPath.isNotEmpty) {
        if (_loadedIrPath != convolverPath) {
          await _backend.loadIr(convolverPath);
          _loadedIrPath = convolverPath;
        }
        await _backend.setConvolver(
          enabled: true,
          mix: _number(convolver['mix'], 1),
        );
        applied.add('卷积脉冲响应');
      } else {
        await _backend.setConvolver(enabled: false, mix: 1);
        if (convolverPath.isEmpty && _loadedIrPath != null) {
          await _backend.clearIr();
          _loadedIrPath = null;
        }
        if (convolverEnabled) skipped.add('卷积已开启但未选择 IR 文件');
      }

      await _backend.setExtendedGain(payload.extendedVolumeMb / 100.0);
      if (payload.extendedVolumeMb > 0) applied.add('扩展音量');

      final bool restorationActive = await _backend.setAudioRestoration(
        enabled: payload.audioRestorationEnabled,
      );
      if (payload.audioRestorationEnabled) {
        if (restorationActive) {
          applied.add('音频重构');
        } else {
          skipped.add('音频重构仅在 DAC 独占且输出不低于 48 kHz/24-bit 时生效');
        }
      }

      _activeEngine = _backend.activeEngine;
      watch.stop();
      _perf('audio_dsp_native_apply', watch.elapsed, <String, Object?>{
        'engine': _engine.name,
        'active': _activeEngine,
        'applied': applied.length,
        'skipped': skipped.length,
      });
      return LiteDspStatus(
        sessionId: payload.audioSessionId,
        applied: applied,
        skipped: skipped,
      );
    } on Object catch (error) {
      return LiteDspStatus(
        sessionId: payload.audioSessionId,
        applied: applied,
        skipped: <String>[...skipped, error.toString()],
        message: 'Flick DSP 应用失败',
      );
    }
  }

  @override
  Future<void> release() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await _operationTail;
      await _backend.reset();
    } on Object catch (error) {
      _perf('audio_dsp_release_error', Duration.zero, <String, Object?>{
        'error': error.toString(),
      });
    }
    _stagedPayload = null;
    _loadedIrPath = null;
  }

  void _perf(String event, Duration elapsed, Map<String, Object?> fields) {
    if (!performanceLogging) return;
    LitePerfMonitor.duration(event, elapsed);
    LitePerfMonitor.event(event, <String, Object?>{
      ...fields,
      'us': elapsed.inMicroseconds,
    });
  }
}

// [build-flick-eq-bands] buildFlickEqBands
List<rust_eq.EqBandSpec> buildFlickEqBands({
  required bool enabled,
  required LiteToneControl tone,
  required List<double> graphicEq,
  required List<double> frequencies,
  List<LiteParametricEqBand> parametricEq = const <LiteParametricEqBand>[],
}) {
  if (!enabled) return const <rust_eq.EqBandSpec>[];
  final List<rust_eq.EqBandSpec> bands = <rust_eq.EqBandSpec>[];
  if (parametricEq.isNotEmpty) {
    for (final LiteParametricEqBand band in parametricEq.take(31)) {
      bands.add(
        rust_eq.EqBandSpec(
          bandType: switch (band.type) {
            LiteEqBandType.peaking => rust_eq.EqBandType.peaking,
            LiteEqBandType.lowShelf => rust_eq.EqBandType.lowShelf,
            LiteEqBandType.highShelf => rust_eq.EqBandType.highShelf,
          },
          freqHz: band.frequencyHz,
          gainDb: band.gainDb,
          q: band.q,
        ),
      );
    }
    return List<rust_eq.EqBandSpec>.unmodifiable(bands);
  }
  if (tone.lowDb.abs() > .01) {
    bands.add(
      rust_eq.EqBandSpec(
        bandType: rust_eq.EqBandType.lowShelf,
        freqHz: 80,
        gainDb: tone.lowDb,
        q: .7,
      ),
    );
  }
  final int count = math.min(graphicEq.length, frequencies.length);
  for (int index = 0; index < count; index += 1) {
    final double gain = graphicEq[index];
    if (gain.abs() <= .01) continue;
    bands.add(
      rust_eq.EqBandSpec(
        bandType: rust_eq.EqBandType.peaking,
        freqHz: frequencies[index],
        gainDb: gain,
        q: 1,
      ),
    );
  }
  if (tone.midDb.abs() > .01) {
    bands.add(
      rust_eq.EqBandSpec(
        bandType: rust_eq.EqBandType.peaking,
        freqHz: 1000,
        gainDb: tone.midDb,
        q: .8,
      ),
    );
  }
  if (tone.highDb.abs() > .01) {
    bands.add(
      rust_eq.EqBandSpec(
        bandType: rust_eq.EqBandType.highShelf,
        freqHz: 12000,
        gainDb: tone.highDb,
        q: .7,
      ),
    );
  }
  return List<rust_eq.EqBandSpec>.unmodifiable(bands);
}

LiteToneControl _tone(Object? value) {
  final Map<String, Object?> map = value is Map
      ? value.map<String, Object?>((Object? key, Object? item) {
          return MapEntry<String, Object?>(key.toString(), item);
        })
      : const <String, Object?>{};
  return LiteToneControl(
    lowDb: _number(map['lowDb']),
    midDb: _number(map['midDb']),
    highDb: _number(map['highDb']),
  );
}

double _number(Object? value, [double fallback = 0]) {
  if (value is num && value.isFinite) return value.toDouble();
  return fallback;
}
