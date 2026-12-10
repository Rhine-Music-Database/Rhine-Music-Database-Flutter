// [file] lite_audio_link.dart - 区块索引: [lite-audio-link]
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../basic/platform_playback.dart';
import '../../data/settings/basic_settings_port.dart';
import '../debug/lite_perf.dart';
import 'lite_audio_dsp.dart';
import 'lite_audio_fade.dart';
import 'lite_audio_models.dart';
import 'lite_audio_ports.dart';

// [lite-audio-link] LiteAudioLink
class LiteAudioLink extends ChangeNotifier {
  LiteAudioLink({
    required this.audio,
    required this.storage,
    required this.dsp,
    required this.uac2,
    this.storageKey = '${basicSettingsPreferencePrefix}lite-audio-config',
    this.fadeDurationMs,
  });

  final BasicAudioPort audio;
  final BasicSettingsPort storage;
  final LiteAudioPort dsp;
  final LiteUac2Port uac2;
  final String storageKey;
  final int? fadeDurationMs;

  LiteAudioConfig _config = const LiteAudioConfig();
  LiteEngineStatus _engineStatus = const LiteEngineStatus();
  LiteAudioEngine _lastConfiguredEngine = LiteAudioEngine.androidManaged;
  LiteDspStatus _dspStatus = const LiteDspStatus();
  LiteUac2Status _uac2Status = LiteUac2Status.disconnected;
  List<LiteUac2Device> _uac2Devices = const <LiteUac2Device>[];
  bool _loaded = false;
  bool _disposed = false;
  int _applyGeneration = 0;
  int? _lastAppliedSessionId;
  int? _audioSessionIdSnapshot;
  bool _hasAudioSnapshot = false;
  int? _observedAudioGeneration;
  int? _probedAudioGeneration;
  bool _audioListenerAttached = false;
  bool _uac2HandlerAttached = false;
  bool _sessionProbeInFlight = false;
  bool _uac2RouteInFlight = false;
  LiteUac2Device? _reconnectDevice;
  Timer? _commitTimer;
  Completer<bool>? _commitCompleter;
  Future<bool>? _commitInFlight;

  /// 当前音频链路流信息（如 `48kHz 24-Bit`），每 2 秒从链路真值刷新：
  /// USB 直传时读 UAC2 协商出的流格式，否则直读 Flick 引擎运行态的
  /// 输出采样率/声道。这是运行中的链路状态，不是曲目元数据。
  final ValueNotifier<String> streamInfo = ValueNotifier<String>('');
  Timer? _streamInfoTimer;

  LiteAudioConfig get config => _config;
  LiteEngineStatus get engineStatus => _engineStatus;
  LiteDspStatus get dspStatus => _dspStatus;
  LiteUac2Status get uac2Status => _uac2Status;
  List<LiteUac2Device> get uac2Devices => _uac2Devices;
  bool get loaded => _loaded;

  Future<void> load() async {
    final Map<String, String> values = await storage.readAll();
    if (_disposed) return;
    final String? raw = values[storageKey];
    final Object? decoded = raw == null ? null : jsonDecode(raw);
    final int version = decoded is Map && decoded['schemaVersion'] is num
        ? (decoded['schemaVersion']! as num).toInt()
        : 0;
    _config = LiteAudioConfig.fromJson(decoded);
    if (raw != null && version < LiteAudioConfig.schemaVersion) {
      await storage.write(storageKey, jsonEncode(_config.toJson()));
    }
    _loaded = true;
    if (!_audioListenerAttached) {
      audio.addListener(_audioStateChanged);
      _audioListenerAttached = true;
    }
    notifyListeners();
    // UAC2 capability reads call into the Flick Rust bridge, so the engine
    // must initialize and load the native library before device enumeration.
    await configureEngine(fallbackOnFailure: true);
    await refreshUac2();
    if (uac2 is LiteUac2EventPort && !_uac2HandlerAttached) {
      (uac2 as LiteUac2EventPort).setDeviceChangeHandler(_uac2DevicesChanged);
      _uac2HandlerAttached = true;
    }
    await _applyDspOptions(_config.uac2);
    await applyDsp();
    // 链路流信息轮询：引擎初始化完成后才直读运行态，2s 一拍。
    _refreshStreamInfo();
    _streamInfoTimer ??= Timer.periodic(
      const Duration(seconds: 2),
      (_) => _refreshStreamInfo(),
    );
  }

  Future<bool> update(LiteAudioConfig value) {
    if (_disposed || !_loaded) return Future<bool>.value(false);
    _config = value;
    notifyListeners();
    final Completer<bool> completer = _commitCompleter ??= Completer<bool>();
    _commitTimer?.cancel();
    _commitTimer = Timer(const Duration(milliseconds: 80), () {
      unawaited(_commit());
    });
    return completer.future;
  }

  Future<bool> flush() {
    _commitTimer?.cancel();
    _commitTimer = null;
    return _commitInFlight ?? _commit();
  }

  Future<bool> _commit() async {
    final Future<bool>? running = _commitInFlight;
    if (running != null) return running;
    final Completer<bool>? completer = _commitCompleter;
    _commitCompleter = null;
    if (completer == null || _disposed || !_loaded) {
      return false;
    }
    final Stopwatch persistWatch = Stopwatch()..start();
    final Future<bool> operation = _commitNow(completer);
    _commitInFlight = operation;
    try {
      return await operation;
    } finally {
      persistWatch.stop();
      if (kDebugMode) {
        LitePerfMonitor.duration('audio_persist', persistWatch.elapsed);
      }
      if (identical(_commitInFlight, operation)) _commitInFlight = null;
    }
  }

  Future<bool> _commitNow(Completer<bool> completer) async {
    LiteAudioConfig snapshot = _config;
    if (snapshot.engine != _lastConfiguredEngine) {
      await configureEngine();
      if (!_engineStatus.active) {
        final LiteEngineStatus failed = _engineStatus;
        final String failure = failed.error;
        _config = _config.copyWith(engine: _lastConfiguredEngine);
        final LiteEngineStatus fallback = await dsp.configureEngine(
          _lastConfiguredEngine,
        );
        _engineStatus = LiteEngineStatus(
          engine: fallback.engine,
          active: fallback.active,
          deviceId: fallback.deviceId,
          sessionId: fallback.sessionId,
          lowLatency: fallback.lowLatency,
          error: failure.isNotEmpty ? failure : fallback.error,
          errorEngine: failure.isNotEmpty ? failed.engine : fallback.errorEngine,
        );
        _audioSessionIdSnapshot = _engineStatus.sessionId;
        notifyListeners();
        if (!completer.isCompleted) completer.complete(false);
        return false;
      }
      snapshot = _config;
    }
    final bool written = await storage.write(
      storageKey,
      jsonEncode(snapshot.toJson()),
    );
    if (!written) {
      if (!completer.isCompleted) completer.complete(false);
      return false;
    }
    await uac2.updateSettings(snapshot.uac2);
    await _applyDspOptions(snapshot.uac2);
    if (_uac2Status.active && uac2 is LiteUac2ControlPort) {
      await (uac2 as LiteUac2ControlPort).setExclusiveMode(
        snapshot.uac2.bitPerfect,
      );
    }
    await applyDsp();
    if (!completer.isCompleted) completer.complete(true);
    return true;
  }

  Future<void> configureEngine({bool fallbackOnFailure = false}) async {
    if (_disposed || !_loaded) return;
    LiteEngineStatus status =
        _config.engine == LiteAudioEngine.usbDac && !_uac2Status.active
        ? const LiteEngineStatus(
            engine: LiteAudioEngine.usbDac,
            error: 'USB 直传尚未激活，请先选择并授权 UAC2 设备',
          )
        : await dsp.configureEngine(
            _config.engine,
            deviceId: _config.engine == LiteAudioEngine.usbDac
                ? _uac2Status.deviceId
                : null,
          );
    if (_disposed) return;
    if (!status.active &&
        fallbackOnFailure &&
        _config.engine == LiteAudioEngine.usbDac) {
      _config = _config.copyWith(engine: LiteAudioEngine.androidManaged);
      status = await dsp.configureEngine(LiteAudioEngine.androidManaged);
      if (_disposed) return;
      await storage.write(storageKey, jsonEncode(_config.toJson()));
    }
    _engineStatus = status;
    if (status.active) _lastConfiguredEngine = _config.engine;
    _audioSessionIdSnapshot = _engineStatus.sessionId;
    _hasAudioSnapshot = true;
    notifyListeners();
  }

  Future<void> manualPause() async {
    if (_disposed || !audio.state.playing) return;
    final int generation = audio.state.generation;
    await LiteAudioFade.pause(
      durationMs: fadeDurationMs ?? _config.fade.durationMs,
      baseVolume: audio.state.volume,
      setVolume: _setAudioVolume,
      pause: () => audio.pause(generation: generation),
    );
  }

  Future<void> manualResume() async {
    if (_disposed || audio.state.playing) return;
    final int generation = audio.state.generation;
    await LiteAudioFade.resume(
      durationMs: fadeDurationMs ?? _config.fade.durationMs,
      baseVolume: audio.state.volume,
      play: () => audio.play(generation: generation),
      setVolume: _setAudioVolume,
    );
  }

  Future<List<LiteUac2Device>> refreshUac2() async {
    final Stopwatch watch = Stopwatch()..start();
    final List<LiteUac2Device> devices = await uac2.devices();
    watch.stop();
    if (_disposed) return _uac2Devices;
    _uac2Devices = devices;
    if (kDebugMode) {
      LitePerfMonitor.duration('audio_uac2_refresh', watch.elapsed);
      LitePerfMonitor.event('audio_uac2_refresh', <String, Object?>{
        'devices': devices.length,
        'us': watch.elapsed.inMicroseconds,
      });
    }
    notifyListeners();
    if (!_uac2Status.active && _config.uac2.autoEngageUsbDac) {
      final LiteUac2Device? authorized = devices
          .where((LiteUac2Device device) => device.hasPermission)
          .firstOrNull;
      if (authorized != null) unawaited(routeUac2(authorized.id));
    }
    return devices;
  }

  void _uac2DevicesChanged(List<LiteUac2Device> devices) {
    if (_disposed) return;
    final LiteUac2Device? previous = _uac2Devices
        .where((LiteUac2Device device) => device.id == _uac2Status.deviceId)
        .firstOrNull;
    final bool activeDeviceStillPresent =
        !_uac2Status.active ||
        devices.any(
          (LiteUac2Device device) => device.id == _uac2Status.deviceId,
        );
    final bool routeLost = _uac2Status.active && !activeDeviceStillPresent;
    _uac2Devices = devices;
    if (routeLost) {
      _reconnectDevice = previous;
      _uac2Status = LiteUac2Status(
        deviceId: _uac2Status.deviceId,
        connected: false,
        active: false,
        state: LiteUac2State.idle,
        warning: _config.uac2.autoReconnect
            ? 'USB DAC 已断开，等待重新枚举'
            : 'USB DAC 已断开',
      );
      _engineStatus = LiteEngineStatus(
        engine: LiteAudioEngine.usbDac,
        deviceId: _uac2Status.deviceId,
        error: 'USB DAC 已断开',
      );
    } else if (_uac2Status.active) {
      _reconnectDevice = null;
    }
    notifyListeners();
    if (_reconnectDevice != null && _config.uac2.autoReconnect) {
      final LiteUac2Device previousDevice = _reconnectDevice!;
      LiteUac2Device? match = devices
          .where((LiteUac2Device device) => device.id == previousDevice.id)
          .firstOrNull;
      match ??= devices.where((LiteUac2Device device) {
        return device.vendorId > 0 &&
            device.vendorId == previousDevice.vendorId &&
            device.productId == previousDevice.productId &&
            (previousDevice.serial.isEmpty ||
                device.serial == previousDevice.serial);
      }).firstOrNull;
      if (match != null) {
        unawaited(routeUac2(match.id));
        return;
      }
    } else if (!_config.uac2.autoReconnect) {
      _reconnectDevice = null;
    }
    if (_config.uac2.autoEngageUsbDac &&
        !_uac2Status.active &&
        devices.isNotEmpty) {
      unawaited(routeUac2(devices.first.id));
      return;
    }
    if (routeLost) unawaited(_fallbackFromUsbRoute());
  }

  Future<bool> routeUac2(String deviceId) async {
    if (_uac2RouteInFlight) return false;
    _uac2RouteInFlight = true;
    try {
      return await _routeUac2(deviceId);
    } finally {
      _uac2RouteInFlight = false;
    }
  }

  Future<bool> _routeUac2(String deviceId) async {
    final Stopwatch watch = Stopwatch()..start();
    bool result = false;
    if (deviceId.isEmpty) {
      _uac2Status = await uac2.clearRoute();
      if (uac2 is LiteUac2ControlPort) {
        await (uac2 as LiteUac2ControlPort).setPlaybackActive(false);
      }
      _config = _config.copyWith(engine: LiteAudioEngine.androidManaged);
      await storage.write(storageKey, jsonEncode(_config.toJson()));
      await configureEngine();
      await _applyDspOptions(_config.uac2);
      await applyDsp();
      result = true;
    } else {
      final bool allowed = await uac2.requestPermission(deviceId);
      if (!allowed) {
        _uac2Status = LiteUac2Status(deviceId: deviceId, error: '需要 USB 权限');
        notifyListeners();
        if (kDebugMode) {
          LitePerfMonitor.event('audio_uac2_route_failed', <String, Object?>{
            'device': deviceId,
            'permission': false,
            'us': watch.elapsed.inMicroseconds,
          });
        }
        return false;
      }
      _uac2Status = await uac2.route(deviceId, _config.uac2);
      if (_uac2Status.active) {
        _reconnectDevice = null;
        _config = _config.copyWith(engine: LiteAudioEngine.usbDac);
        await storage.write(storageKey, jsonEncode(_config.toJson()));
        await configureEngine();
        await _applyDspOptions(_config.uac2);
        await applyDsp();
        if (uac2 is LiteUac2ControlPort) {
          await (uac2 as LiteUac2ControlPort).setPlaybackActive(true);
          await (uac2 as LiteUac2ControlPort).setExclusiveMode(
            _config.uac2.bitPerfect,
          );
        }
      }
      result = _uac2Status.active;
    }
    notifyListeners();
    if (kDebugMode) {
      LitePerfMonitor.duration('audio_uac2_route', watch.elapsed);
      LitePerfMonitor.event('audio_uac2_route', <String, Object?>{
        'device': deviceId,
        'active': result,
        'us': watch.elapsed.inMicroseconds,
      });
    }
    return result;
  }

  Future<void> _applyDspOptions(LiteUac2Settings settings) async {
    if (dsp is! LiteAudioOptionsPort) return;
    await (dsp as LiteAudioOptionsPort).applyOptions(
      _uac2Status.active
          ? settings
          : settings.copyWith(bitPerfect: false, rawStream: false),
    );
  }

  Future<void> _applyDspOptionsAndPayload() async {
    await _applyDspOptions(_config.uac2);
    await applyDsp();
  }

  Future<void> _fallbackFromUsbRoute() async {
    if (_disposed ||
        _uac2Status.active ||
        _config.engine != LiteAudioEngine.usbDac) {
      return;
    }
    _config = _config.copyWith(engine: LiteAudioEngine.androidManaged);
    await storage.write(storageKey, jsonEncode(_config.toJson()));
    await configureEngine();
    await _applyDspOptionsAndPayload();
  }

  Future<bool> updateUac2(LiteUac2Settings settings) async {
    final bool changed = await update(_config.copyWith(uac2: settings));
    if (changed && _uac2Status.active) {
      await routeUac2(_uac2Status.deviceId);
    }
    return changed;
  }

  Future<bool> setUac2Volume(
    double volume, {
    bool hardwareOnly = false,
    bool sliderCurve = false,
  }) async {
    if (uac2 is! LiteUac2ControlPort) return false;
    final bool changed = await (uac2 as LiteUac2ControlPort).setVolume(
      volume,
      hardwareOnly: hardwareOnly,
      sliderCurve: sliderCurve,
    );
    if (changed) await refreshUac2RouteStatus();
    return changed;
  }

  Future<bool> setUac2Muted(bool muted, {bool hardwareOnly = false}) async {
    if (uac2 is! LiteUac2ControlPort) return false;
    final bool changed = await (uac2 as LiteUac2ControlPort).setMuted(
      muted,
      hardwareOnly: hardwareOnly,
    );
    if (changed) await refreshUac2RouteStatus();
    return changed;
  }

  Future<void> refreshUac2RouteStatus() async {
    if (!_uac2Status.active || _uac2Status.deviceId.isEmpty) return;
    if (uac2 is LiteUac2ControlPort) {
      final double? volume = await (uac2 as LiteUac2ControlPort).volume();
      final bool? muted = await (uac2 as LiteUac2ControlPort).muted();
      _uac2Status = LiteUac2Status(
        deviceId: _uac2Status.deviceId,
        connected: _uac2Status.connected,
        active: _uac2Status.active,
        error: _uac2Status.error,
        state: _uac2Status.state,
        routeLabel: _uac2Status.routeLabel,
        warning: _uac2Status.warning,
        compatibilityNotice: _uac2Status.compatibilityNotice,
        currentFormat: _uac2Status.currentFormat,
        volumeMode: _uac2Status.volumeMode,
        hasVolumeControl: _uac2Status.hasVolumeControl,
        volumeControlWritable: _uac2Status.volumeControlWritable,
        volumeFraction: volume ?? _uac2Status.volumeFraction,
        muted: muted ?? _uac2Status.muted,
        directUsbRegistered: _uac2Status.directUsbRegistered,
        usbInterfaceClaimed: _uac2Status.usbInterfaceClaimed,
        externalRoute: _uac2Status.externalRoute,
      );
      notifyListeners();
    }
  }

  Future<void> applyDsp() async {
    final int generation = ++_applyGeneration;
    final int? sessionId = _hasAudioSnapshot ? _audioSessionIdSnapshot : null;
    if (_disposed || generation != _applyGeneration) return;
    _lastAppliedSessionId = sessionId;
    if (sessionId == null) {
      _dspStatus = const LiteDspStatus(message: '等待音频会话');
      if (kDebugMode) LitePerfMonitor.event('audio_dsp_wait_session');
      notifyListeners();
      return;
    }
    final Stopwatch watch = Stopwatch()..start();
    _dspStatus = await dsp.apply(
      buildLiteAudioPayload(_config, audioSessionId: sessionId),
    );
    watch.stop();
    if (kDebugMode) {
      LitePerfMonitor.duration('audio_dsp_apply', watch.elapsed);
      LitePerfMonitor.event('audio_dsp_apply', <String, Object?>{
        'session': sessionId,
        'applied': _dspStatus.applied.length,
        'skipped': _dspStatus.skipped.length,
        'us': watch.elapsedMicroseconds,
      });
    }
    if (!_disposed) notifyListeners();
  }

  void _audioStateChanged(BasicAudioState state) {
    if (_disposed || !_loaded) return;
    final bool generationChanged = _observedAudioGeneration != state.generation;
    _observedAudioGeneration = state.generation;
    final bool sessionChanged = state.audioSessionId != _audioSessionIdSnapshot;
    _audioSessionIdSnapshot = state.audioSessionId;
    _hasAudioSnapshot = true;
    if (!generationChanged && _lastAppliedSessionId != null) return;
    if (!generationChanged && _probedAudioGeneration == state.generation) {
      return;
    }
    _probedAudioGeneration = state.generation;
    if (kDebugMode) {
      LitePerfMonitor.event('audio_state', <String, Object?>{
        'generation': state.generation,
        'playing': state.playing,
        'buffering': state.buffering,
        'changed': generationChanged,
        'sessionChanged': sessionChanged,
        'audioSessionId': state.audioSessionId ?? 0,
        'sessionApplied': _lastAppliedSessionId ?? 0,
      });
    }
    if (_sessionProbeInFlight) return;
    _sessionProbeInFlight = true;
    unawaited(_applyForCurrentSession());
  }

  Future<void> _applyForCurrentSession() async {
    try {
      final int? sessionId = _audioSessionIdSnapshot;
      if (_disposed ||
          sessionId == null ||
          sessionId == _lastAppliedSessionId) {
        if (sessionId == null) _probedAudioGeneration = null;
        return;
      }
      await applyDsp();
    } finally {
      _sessionProbeInFlight = false;
    }
  }

  Future<void> disposeAudio() async {
    await dsp.release();
    await audio.dispose();
    streamInfo.value = '';
  }

  /// 每 2s 读取一次当前音频链路真值，变化时才通知（ValueNotifier 去重）。
  /// 位深探测是异步文件操作，走异步组串；2s 一拍不会重叠（端口内有缓存与在飞闸）。
  void _refreshStreamInfo() {
    unawaited(_refreshStreamInfoNow());
  }

  Future<void> _refreshStreamInfoNow() async {
    final String label = await _streamLabel();
    if (streamInfo.value != label) {
      streamInfo.value = label;
    }
  }

  /// 组当前链路流信息串；链路无活动流时为空串。
  Future<String> _streamLabel() async {
    // USB 直传：显示 UAC2 协商出的流格式（位深/DSD 在 directUsb 链路里是实况）。
    final LiteUac2AudioFormat? uac2 = _uac2Status.active
        ? _uac2Status.currentFormat
        : null;
    if (uac2 != null) {
      if (uac2.isDsd) {
        return uac2.dsdRateLabel;
      }
      return '${_kHzLabel(uac2.sampleRate)} ${uac2.bitDepth}-Bit';
    }
    // 系统托管：直读 Flick 引擎运行态的输出采样率/声道，位深/码率取解码器
    // 对当前源上报的 codec 参数真值（本地与 HTTP 一致）；没有在响的流不显示。
    if (audio.state.playing || audio.state.positionMs > 0) {
      final LiteStreamInfoPort? port = audio is LiteStreamInfoPort
          ? audio as LiteStreamInfoPort
          : null;
      if (port != null) {
        final int? sampleRate = port.engineSampleRate();
        if (sampleRate != null && sampleRate > 0) {
          final int? bitDepth = port.engineBitDepth();
          final int? bitrate = port.engineBitrate();
          final int? channels = port.engineChannels();
          return <String>[
            _kHzLabel(sampleRate),
            if (bitDepth != null && bitDepth > 0) '$bitDepth-Bit',
            if (bitrate != null && bitrate > 0)
              '${(bitrate / 1000).round()}kbps',
            if (channels != null && channels > 0) '${channels}ch',
          ].join(' ');
        }
      }
    }
    return '';
  }

  /// 采样率（Hz）→ `48kHz` / `44.1kHz`。
  static String _kHzLabel(int sampleRate) {
    final double khz = sampleRate / 1000;
    return khz == khz.roundToDouble()
        ? '${khz.round()}kHz'
        : '${khz.toStringAsFixed(1)}kHz';
  }

  Future<void> _setAudioVolume(double fraction) async {
    final BasicAudioVolumePort? volume = audio is BasicAudioVolumePort
        ? audio as BasicAudioVolumePort
        : null;
    if (volume != null) {
      await volume.setVolume(fraction);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _streamInfoTimer?.cancel();
    _streamInfoTimer = null;
    streamInfo.dispose();
    if (_audioListenerAttached) {
      audio.removeListener(_audioStateChanged);
      _audioListenerAttached = false;
    }
    if (_uac2HandlerAttached && uac2 is LiteUac2EventPort) {
      (uac2 as LiteUac2EventPort).setDeviceChangeHandler(null);
      _uac2HandlerAttached = false;
    }
    _commitTimer?.cancel();
    _commitCompleter?.complete(false);
    _commitCompleter = null;
    super.dispose();
  }
}
