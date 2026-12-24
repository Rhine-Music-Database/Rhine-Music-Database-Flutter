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

typedef _CommitOutcome = ({
  bool success,
  LiteAudioConfig? applied,
  String error,
});

// [lite-audio-link] LiteAudioLink
class LiteAudioLink extends ChangeNotifier {
  LiteAudioLink({
    required this.audio,
    required this.storage,
    required this.dsp,
    required this.uac2,
    this.storageKey = '${basicSettingsPreferencePrefix}lite-audio-config',
    this.fadeDurationMs,
    this.streamInfoPollingEnabled = true,
    this.restorationModelAvailable = kLiteAudioRestorationModelAvailable,
  });

  final BasicAudioPort audio;
  final BasicSettingsPort storage;
  final LiteAudioPort dsp;
  final LiteUac2Port uac2;
  final String storageKey;
  final int? fadeDurationMs;
  final bool streamInfoPollingEnabled;
  final bool restorationModelAvailable;

  LiteAudioConfig _config = const LiteAudioConfig();
  LiteAudioConfig _lastStableConfig = const LiteAudioConfig();
  String _configError = '';
  LiteEngineStatus _engineStatus = const LiteEngineStatus();
  LiteAudioEngine _lastConfiguredEngine = LiteAudioEngine.androidManaged;
  LiteDspStatus _dspStatus = const LiteDspStatus();
  LiteUac2Status _uac2Status = LiteUac2Status.disconnected;
  List<LiteUac2Device> _uac2Devices = const <LiteUac2Device>[];
  bool _loaded = false;
  bool _disposed = false;
  int _configRevision = 0;
  int _committedRevision = 0;
  bool _dspApplyRequested = false;
  LiteAudioConfig? _dspApplyConfig;
  int? _lastAppliedSessionId;
  int? _audioSessionIdSnapshot;
  bool _hasAudioSnapshot = false;
  int? _observedAudioGeneration;
  int? _probedAudioGeneration;
  bool _audioListenerAttached = false;
  bool _dspStatusListenerAttached = false;
  bool _uac2HandlerAttached = false;
  bool _sessionProbeInFlight = false;
  bool _streamInfoRefreshRequested = false;
  Future<void> _uac2RouteTail = Future<void>.value();
  bool _audioReleased = false;
  LiteUac2Device? _reconnectDevice;
  Timer? _commitTimer;
  Completer<bool>? _commitCompleter;
  Future<bool>? _commitInFlight;
  Future<void>? _dspApplyInFlight;
  Future<void>? _streamInfoRefreshInFlight;
  Future<void>? _shutdownInFlight;
  Future<void>? _manualPauseInFlight;
  Future<void>? _manualResumeInFlight;
  Future<void> _manualFadeTail = Future<void>.value();
  Future<bool>? _uac2RecoveryInFlight;
  String? _pendingUac2RouteDeviceId;
  int? _pendingUac2RouteRequestId;
  int _uac2RouteRequestSequence = 0;
  int _uac2RouteCancellationGeneration = 0;
  int _engineSelectionRequestSequence = 0;

  bool get _uac2RouteHeld => _uac2Status.routeHeld;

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
  String get configError => _configError;

  Future<void> load() async {
    final Map<String, String> values = await storage.readAll();
    if (_disposed) return;
    final String? raw = values[storageKey];
    Object? decoded;
    bool repaired = false;
    try {
      decoded = raw == null ? null : jsonDecode(raw);
    } on Object {
      decoded = null;
      repaired = true;
    }
    final int version = decoded is Map && decoded['schemaVersion'] is num
        ? (decoded['schemaVersion']! as num).toInt()
        : 0;
    try {
      _config = LiteAudioConfig.fromJson(decoded);
    } on Object {
      _config = const LiteAudioConfig();
      repaired = true;
    }
    if (!restorationModelAvailable && _config.audioRestoration.enabled) {
      _config = _config.copyWith(
        audioRestoration: const LiteAudioRestorationConfig(),
      );
      repaired = true;
    }
    _lastStableConfig = _config;
    if (raw != null && (repaired || version < LiteAudioConfig.schemaVersion)) {
      await storage.write(storageKey, jsonEncode(_config.toJson()));
    }
    _loaded = true;
    if (!_audioListenerAttached) {
      audio.addListener(_audioStateChanged);
      _audioListenerAttached = true;
    }
    if (audio is LiteDspStatusPort && !_dspStatusListenerAttached) {
      (audio as LiteDspStatusPort).setDspStatusListener(_audioDspStatusChanged);
      _dspStatusListenerAttached = true;
    }
    notifyListeners();
    // UAC2 capability reads call into the Flick Rust bridge, so the engine
    // must initialize and load the native library before device enumeration.
    await configureEngine(fallbackOnFailure: true);
    if (_disposed) return;
    await refreshUac2();
    if (_disposed) return;
    await _adoptActiveUac2Route();
    if (_disposed) return;
    if (uac2 is LiteUac2EventPort && !_uac2HandlerAttached) {
      (uac2 as LiteUac2EventPort).setDeviceChangeHandler(_uac2DevicesChanged);
      _uac2HandlerAttached = true;
    }
    await _applyDspOptions(_config.uac2);
    if (_disposed) return;
    await applyDsp();
    if (_disposed) return;
    _lastStableConfig = _config;
    _configError = '';
    if (streamInfoPollingEnabled) {
      // 链路流信息轮询：引擎初始化完成后才直读运行态，2s 一拍。
      _refreshStreamInfo();
      _streamInfoTimer ??= Timer.periodic(
        const Duration(seconds: 2),
        (_) => _refreshStreamInfo(),
      );
    }
  }

  Future<bool> update(LiteAudioConfig value) {
    if (_disposed || !_loaded) return Future<bool>.value(false);
    _config = !restorationModelAvailable && value.audioRestoration.enabled
        ? value.copyWith(audioRestoration: const LiteAudioRestorationConfig())
        : value;
    _configRevision += 1;
    notifyListeners();
    final Completer<bool> completer = _commitCompleter ??= Completer<bool>();
    _commitTimer?.cancel();
    _commitTimer = Timer(const Duration(milliseconds: 80), () {
      unawaited(_commit());
    });
    return completer.future;
  }

  /// 用户显式选择托管引擎时，同时关闭自动 DAC 接管，避免下一次枚举或
  /// 热插拔又把链路切回 UAC2；用户仍可在 UAC2 高级设置中重新开启。
  Future<bool> selectEngine(LiteAudioEngine engine) async {
    final int selectionRequestId = ++_engineSelectionRequestSequence;
    if (engine == LiteAudioEngine.usbDac) {
      if (_uac2Status.active && _uac2RouteHeld) {
        if (_config.engine == LiteAudioEngine.usbDac) return true;
        return update(_config.copyWith(engine: LiteAudioEngine.usbDac));
      }
      final List<LiteUac2Device> devices = await uac2.devices();
      if (_disposed || selectionRequestId != _engineSelectionRequestSequence) {
        return false;
      }
      _uac2Devices = devices;
      final LiteUac2Device? target =
          devices.where((LiteUac2Device device) => device.active).firstOrNull ??
          devices
              .where(
                (LiteUac2Device device) => device.id == _uac2Status.deviceId,
              )
              .firstOrNull ??
          devices
              .where((LiteUac2Device device) => device.hasPermission)
              .firstOrNull ??
          devices.firstOrNull;
      if (target == null) {
        _uac2Status = _uac2Status.copyWith(
          state: LiteUac2State.error,
          error: '未发现 USB 音频输出设备',
        );
        notifyListeners();
        return false;
      }
      notifyListeners();
      return routeUac2(target.id);
    }
    if (_uac2RouteHeld) {
      if (_uac2RecoveryInFlight == null) _invalidatePendingUac2Route();
      return routeUac2('', managedEngine: engine);
    }
    _invalidatePendingUac2Route();
    final LiteUac2Settings uac2Settings = engine == LiteAudioEngine.usbDac
        ? _config.uac2
        : _config.uac2.copyWith(autoEngageUsbDac: false);
    if (engine != LiteAudioEngine.usbDac) _reconnectDevice = null;
    return update(_config.copyWith(engine: engine, uac2: uac2Settings));
  }

  Future<bool> flush() {
    if (_disposed) return Future<bool>.value(false);
    _commitTimer?.cancel();
    _commitTimer = null;
    return _commit();
  }

  Future<bool> _commit() {
    if (_disposed) return Future<bool>.value(false);
    final Future<bool>? running = _commitInFlight;
    if (running != null) return running;
    final Stopwatch persistWatch = Stopwatch()..start();
    late final Future<bool> operation;
    operation = _drainCommits().whenComplete(() {
      persistWatch.stop();
      if (kDebugMode) {
        LitePerfMonitor.duration('audio_persist', persistWatch.elapsed);
      }
      if (identical(_commitInFlight, operation)) _commitInFlight = null;
    });
    _commitInFlight = operation;
    return operation;
  }

  Future<bool> _drainCommits() async {
    bool succeeded = true;
    while (!_disposed && _loaded && _committedRevision < _configRevision) {
      final int targetRevision = _configRevision;
      final Completer<bool>? completer = _commitCompleter;
      _commitCompleter = null;
      bool committed = false;
      _CommitOutcome? outcome;
      String failure = '';
      try {
        outcome = await _commitNow();
        committed = outcome.success;
      } on Object catch (error) {
        failure = error.toString();
        if (kDebugMode) {
          LitePerfMonitor.event('audio_commit_error', <String, Object?>{
            'revision': targetRevision,
            'error': error.toString(),
          });
        }
      }
      final LiteAudioConfig? applied = outcome?.applied;
      if (applied != null) _lastStableConfig = applied;
      if (!committed && _configRevision == targetRevision) {
        if (applied == null) _config = _lastStableConfig;
        _configError = outcome?.error.isNotEmpty == true
            ? outcome!.error
            : failure.isNotEmpty
            ? '音频设置未生效：$failure'
            : '音频设置未生效';
        if (!_disposed) notifyListeners();
      } else if (committed) {
        _configError = '';
      }
      _committedRevision = targetRevision;
      succeeded = succeeded && committed;
      if (completer != null && !completer.isCompleted) {
        if (committed) {
          completer.complete(true);
        } else {
          completer.complete(false);
        }
      }
    }
    if (_disposed) {
      _commitCompleter?.complete(false);
      _commitCompleter = null;
    }
    return succeeded;
  }

  Future<_CommitOutcome> _commitNow() async {
    if (_disposed) {
      return (success: false, applied: null, error: '音频链路已释放');
    }
    LiteAudioConfig snapshot = _config;
    final LiteAudioConfig previous = _lastStableConfig;
    final bool engineChanged = snapshot.engine != previous.engine;
    if (snapshot.engine != LiteAudioEngine.usbDac && _uac2RouteHeld) {
      // 默认/低延迟是系统托管链路，不能与已经注册的 UAC2 直传同时存在。
      if (!await _clearUac2ForManagedOutput()) {
        return (success: false, applied: null, error: 'UAC2 路由未能释放');
      }
      if (_disposed) {
        return (success: false, applied: null, error: '音频链路已释放');
      }
    }
    if (engineChanged) {
      await configureEngine();
      if (_disposed) {
        return (success: false, applied: null, error: '音频链路已释放');
      }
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
          errorEngine: failure.isNotEmpty
              ? failed.engine
              : fallback.errorEngine,
        );
        _audioSessionIdSnapshot = _engineStatus.sessionId;
        notifyListeners();
        return (
          success: false,
          applied: _config,
          error: failure.isNotEmpty ? failure : fallback.error,
        );
      }
    }
    if (!await uac2.updateSettings(snapshot.uac2)) {
      await _restoreNativeState(previous);
      return (success: false, applied: null, error: 'UAC2 设置未生效');
    }
    if (_disposed) {
      return (success: false, applied: null, error: '音频链路已释放');
    }
    bool exclusiveApplied = true;
    if (_uac2Status.active && uac2 is LiteUac2ControlPort) {
      exclusiveApplied = await (uac2 as LiteUac2ControlPort).setExclusiveMode(
        snapshot.uac2.bitPerfect,
      );
      if (_disposed) {
        return (success: false, applied: null, error: '音频链路已释放');
      }
    }
    if (snapshot.uac2.bitPerfect && !exclusiveApplied) {
      snapshot = snapshot.copyWith(
        uac2: snapshot.uac2.copyWith(bitPerfect: false),
      );
      _config = _config.copyWith(
        uac2: _config.uac2.copyWith(bitPerfect: false),
      );
      _uac2Status = _uac2Status.copyWith(warning: '独占模式未生效，已回退到软件 DSP 路径');
      if (uac2 is LiteUac2ControlPort) {
        await (uac2 as LiteUac2ControlPort).setExclusiveMode(false);
      }
      if (!_disposed) notifyListeners();
    }
    try {
      await _applyDspOptions(snapshot.uac2);
    } on Object catch (error) {
      await _restoreNativeState(previous);
      return (success: false, applied: null, error: '音频链路设置未生效：$error');
    }
    if (snapshot.requiresOutputReloadFrom(previous)) {
      final bool reloaded = await _reloadOutputAndApply(snapshot);
      if (!reloaded) {
        await _restoreNativeState(previous);
        return (
          success: false,
          applied: null,
          error: _configError.isNotEmpty ? _configError : '音频链路重载失败',
        );
      }
      if (_disposed) {
        return (success: false, applied: null, error: '音频链路已释放');
      }
    }
    // Non-real-time changes may reopen the native output at a different actual
    // format. Refresh the link's visible truth after the transport resumes.
    if (!_disposed) await refreshUac2RouteStatus();
    if (_disposed) {
      return (success: false, applied: null, error: '音频链路已释放');
    }
    try {
      await applyDsp();
      if (_dspStatus.message.isNotEmpty && _dspStatus.message != '等待音频会话') {
        throw StateError(_dspStatus.message);
      }
    } on Object catch (error) {
      await _restoreNativeState(previous);
      return (success: false, applied: null, error: '音频设置未生效：$error');
    }
    // Keep the persisted snapshot behind the native transaction. If the
    // output rebuild fails, the old settings remain the startup truth.
    bool written;
    try {
      written = await storage.write(storageKey, jsonEncode(snapshot.toJson()));
    } on Object catch (error) {
      await _restoreNativeState(previous);
      return (success: false, applied: null, error: '音频设置保存失败：$error');
    }
    if (!written) {
      await _restoreNativeState(previous);
      return (success: false, applied: null, error: '音频设置保存失败');
    }
    if (_disposed) {
      return (success: false, applied: null, error: '音频链路已释放');
    }
    return (
      success: exclusiveApplied,
      applied: snapshot,
      error: exclusiveApplied ? '' : '独占模式未生效，已回退到软件 DSP 路径',
    );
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
      _lastStableConfig = _config;
    }
    _engineStatus = status;
    if (status.active) _lastConfiguredEngine = _config.engine;
    _audioSessionIdSnapshot = _engineStatus.sessionId;
    _hasAudioSnapshot = true;
    notifyListeners();
  }

  Future<void> manualPause() {
    if (_disposed || !audio.state.playing) return Future<void>.value();
    return _manualPauseInFlight ??= _enqueueManualFade(_manualPause)
        .whenComplete(() {
          _manualPauseInFlight = null;
        });
  }

  Future<void> _manualPause() async {
    if (_disposed || !audio.state.playing) return;
    final int generation = audio.state.generation;
    await LiteAudioFade.pause(
      durationMs: fadeDurationMs ?? _config.fade.durationMs,
      baseVolume: audio.state.volume,
      setVolume: _setAudioVolume,
      pause: () => audio.pause(generation: generation),
    );
  }

  Future<void> manualResume() {
    if (_disposed || audio.state.playing) return Future<void>.value();
    return _manualResumeInFlight ??= _enqueueManualFade(_manualResume)
        .whenComplete(() {
          _manualResumeInFlight = null;
        });
  }

  Future<void> _enqueueManualFade(Future<void> Function() operation) {
    final Completer<void> completer = Completer<void>();
    _manualFadeTail = _manualFadeTail.then((_) async {
      try {
        await operation();
        completer.complete();
      } on Object catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<void> _manualResume() async {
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
    if (!_uac2RouteHeld &&
        _config.uac2.autoEngageUsbDac &&
        !devices.any((LiteUac2Device device) => device.active)) {
      final LiteUac2Device? authorized = devices
          .where((LiteUac2Device device) => device.hasPermission)
          .firstOrNull;
      if (authorized != null && _pendingUac2RouteDeviceId != authorized.id) {
        unawaited(routeUac2(authorized.id));
      }
    }
    return devices;
  }

  Future<void> _adoptActiveUac2Route() async {
    if (_uac2Status.active || uac2 is! LiteUac2StatusPort) return;
    final LiteUac2Device? active = _uac2Devices
        .where((LiteUac2Device device) => device.active)
        .firstOrNull;
    if (active == null) return;
    final LiteUac2Status status = await (uac2 as LiteUac2StatusPort).status();
    if (_disposed || !status.active) return;
    _uac2Status = status;
    _reconnectDevice = null;
    _config = _config.copyWith(engine: LiteAudioEngine.usbDac);
    await storage.write(storageKey, jsonEncode(_config.toJson()));
    if (_disposed) return;
    await configureEngine();
    if (!_engineStatus.active) {
      await _fallbackFailedUsbRoute();
      return;
    }
    if (!await _reloadOutputAndApply(_config)) {
      final String failure = _configError.isNotEmpty
          ? _configError
          : 'USB DAC 音频链路重载失败';
      await _fallbackFailedUsbRoute(error: failure);
      return;
    }
    await applyDsp();
    _lastStableConfig = _config;
    if (!_disposed) notifyListeners();
  }

  void _uac2DevicesChanged(List<LiteUac2Device> devices) {
    if (_disposed) return;
    final LiteUac2Device? previous = _uac2Devices
        .where((LiteUac2Device device) => device.id == _uac2Status.deviceId)
        .firstOrNull;
    final bool activeDeviceStillPresent =
        !_uac2RouteHeld ||
        devices.any(
          (LiteUac2Device device) => device.id == _uac2Status.deviceId,
        );
    final bool routeLost = _uac2RouteHeld && !activeDeviceStillPresent;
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
    } else if (_uac2RouteHeld) {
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
        unawaited(_reconnectOrFallback(match.id));
        return;
      }
    } else if (!_config.uac2.autoReconnect) {
      _reconnectDevice = null;
    }
    final LiteUac2Device? autoEngageTarget =
        devices
            .where((LiteUac2Device device) => device.hasPermission)
            .firstOrNull ??
        devices.firstOrNull;
    if (_config.uac2.autoEngageUsbDac &&
        !_uac2RouteHeld &&
        autoEngageTarget != null &&
        _pendingUac2RouteDeviceId != autoEngageTarget.id) {
      unawaited(routeUac2(autoEngageTarget.id));
      return;
    }
    if (routeLost) unawaited(_fallbackFromUsbRoute());
  }

  Future<void> _reconnectOrFallback(String deviceId) async {
    if (await routeUac2(deviceId)) return;
    if (_disposed) return;
    _reconnectDevice = null;
    await _fallbackFromUsbRoute();
  }

  Future<bool> routeUac2(String deviceId, {LiteAudioEngine? managedEngine}) {
    if (_disposed) return Future<bool>.value(false);
    final Future<bool>? recovery = _uac2RecoveryInFlight;
    if (deviceId.isEmpty && recovery != null) {
      if (managedEngine == null) return recovery;
      return recovery.then((bool recovered) async {
        if (!recovered || _disposed) return false;
        return selectEngine(managedEngine);
      });
    }
    final int requestId = ++_uac2RouteRequestSequence;
    final int cancellationGeneration = _uac2RouteCancellationGeneration;
    if (deviceId.isNotEmpty) {
      _pendingUac2RouteDeviceId = deviceId;
      _pendingUac2RouteRequestId = requestId;
    }
    final Completer<bool> completer = Completer<bool>();
    _uac2RouteTail = _uac2RouteTail.then((_) async {
      if (_disposed ||
          cancellationGeneration != _uac2RouteCancellationGeneration) {
        completer.complete(false);
        return;
      }
      try {
        completer.complete(
          await _routeUac2(
            deviceId,
            cancellationGeneration: cancellationGeneration,
            managedEngine: managedEngine,
          ),
        );
      } on Object catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        if (_pendingUac2RouteRequestId == requestId) {
          _pendingUac2RouteRequestId = null;
          _pendingUac2RouteDeviceId = null;
        }
      }
    });
    return completer.future;
  }

  Future<bool> _routeUac2(
    String deviceId, {
    required int cancellationGeneration,
    LiteAudioEngine? managedEngine,
  }) async {
    if (_disposed ||
        cancellationGeneration != _uac2RouteCancellationGeneration) {
      return false;
    }
    final Stopwatch watch = Stopwatch()..start();
    bool result = false;
    final LiteUac2Status previousStatus = _uac2Status;
    final bool hadHeldRoute = previousStatus.routeHeld;
    final bool sameActiveRoute =
        deviceId.isNotEmpty &&
        hadHeldRoute &&
        previousStatus.active &&
        previousStatus.deviceId == deviceId;
    if (deviceId.isEmpty) {
      _uac2Status = await uac2.clearRoute();
      if (_uac2RouteHeld || _uac2Status.error.isNotEmpty) {
        notifyListeners();
        return false;
      }
      if (uac2 is LiteUac2ControlPort) {
        await (uac2 as LiteUac2ControlPort).setPlaybackActive(false);
      }
      final LiteAudioEngine nextEngine =
          managedEngine ??
          (_config.engine == LiteAudioEngine.usbDac
              ? LiteAudioEngine.androidManaged
              : _config.engine);
      _config = _config.copyWith(
        engine: nextEngine,
        uac2: managedEngine == null
            ? _config.uac2
            : _config.uac2.copyWith(autoEngageUsbDac: false),
      );
      await storage.write(storageKey, jsonEncode(_config.toJson()));
      await configureEngine();
      await _applyDspOptions(_config.uac2);
      if (!await _reloadOutputAndApply(
        _config,
        resumePlayback: managedEngine == null,
      )) {
        notifyListeners();
        return false;
      }
      await applyDsp();
      _lastStableConfig = _config;
      result = !_uac2RouteHeld && _uac2Status.error.isEmpty;
    } else {
      final bool allowed = await uac2.requestPermission(deviceId);
      if (_disposed ||
          cancellationGeneration != _uac2RouteCancellationGeneration) {
        return false;
      }
      if (!allowed) {
        _uac2Status = hadHeldRoute
            ? previousStatus.copyWith(error: '切换到 USB DAC $deviceId 需要权限')
            : LiteUac2Status(deviceId: deviceId, error: '需要 USB 权限');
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
      final LiteUac2Status targetStatus = await uac2.route(
        deviceId,
        _config.uac2,
      );
      if (_disposed ||
          cancellationGeneration != _uac2RouteCancellationGeneration) {
        if (targetStatus.routeHeld) {
          _uac2Status = await uac2.clearRoute();
          if (!_uac2RouteHeld) {
            if (uac2 is LiteUac2ControlPort) {
              await (uac2 as LiteUac2ControlPort).setPlaybackActive(false);
            }
            await configureEngine();
            if (await _reloadOutputAndApply(_config, resumePlayback: false)) {
              await applyDsp();
            }
          }
        }
        return false;
      }
      _uac2Status = targetStatus;
      if (_uac2Status.active) {
        _reconnectDevice = null;
        _config = _config.copyWith(engine: LiteAudioEngine.usbDac);
        await configureEngine();
        if (!_engineStatus.active) {
          await _fallbackFailedUsbRoute();
          return false;
        }
        await storage.write(storageKey, jsonEncode(_config.toJson()));
        await _applyDspOptions(_config.uac2);
        await applyDsp();
        _lastStableConfig = _config;
        if (uac2 is LiteUac2ControlPort) {
          await (uac2 as LiteUac2ControlPort).setPlaybackActive(true);
          await (uac2 as LiteUac2ControlPort).setExclusiveMode(
            _config.uac2.bitPerfect,
          );
        }
        if (!sameActiveRoute && !await _reloadOutputAndApply(_config)) {
          final String failure = _configError.isNotEmpty
              ? _configError
              : 'USB DAC 音频链路重载失败';
          await _fallbackFailedUsbRoute(error: failure);
          return false;
        }
      } else if (hadHeldRoute ||
          _uac2RouteHeld ||
          _config.engine == LiteAudioEngine.usbDac) {
        final String failure = targetStatus.error.isNotEmpty
            ? '切换到 USB DAC $deviceId 失败：${targetStatus.error}'
            : '切换到 USB DAC $deviceId 未生效';
        await _fallbackFailedUsbRoute(error: failure);
        return false;
      }
      result = _uac2Status.active;
    }
    if (!_disposed) notifyListeners();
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

  void _invalidatePendingUac2Route() {
    _uac2RouteCancellationGeneration += 1;
    _pendingUac2RouteRequestId = null;
    _pendingUac2RouteDeviceId = null;
  }

  Future<void> _applyDspOptions(LiteUac2Settings settings) async {
    if (dsp is! LiteAudioOptionsPort) return;
    await (dsp as LiteAudioOptionsPort).applyOptions(
      _uac2Status.active
          ? settings
          : settings.copyWith(bitPerfect: false, rawStream: false),
    );
  }

  Future<bool> _reloadOutputAndApply(
    LiteAudioConfig snapshot, {
    bool resumePlayback = true,
  }) async {
    try {
      await configureEngine();
      if (_disposed || !_engineStatus.active) return false;
      final BasicAudioPort target = audio;
      if (target is LiteAudioOutputReloadPort) {
        await (target as LiteAudioOutputReloadPort).reloadForOutputChange(
          preferredSampleRate: _preferredOutputSampleRate(snapshot),
          resumePlayback: resumePlayback,
        );
      }
      if (_disposed) return false;
      await _applyDspOptions(snapshot.uac2);
      return true;
    } on Object catch (error) {
      if (!_disposed) {
        _configError = '音频链路重载失败：$error';
        notifyListeners();
      }
      return false;
    }
  }

  int? _preferredOutputSampleRate(LiteAudioConfig config) {
    if (config.engine == LiteAudioEngine.usbDac && _uac2RouteHeld) {
      return switch (config.uac2.formatPreference) {
        LiteUac2FormatPreference.custom => config.uac2.customSampleRate,
        LiteUac2FormatPreference.compatibility => 48000,
        LiteUac2FormatPreference.highestQuality => null,
      };
    }
    final LiteStreamInfoPort? stream = audio is LiteStreamInfoPort
        ? audio as LiteStreamInfoPort
        : null;
    return stream?.engineSampleRate();
  }

  /// Best-effort compensation for a failed native transaction. The persisted
  /// snapshot is not written until the rebuild succeeds, so this only has to
  /// restore the live format/options that the native ports already accepted.
  Future<void> _restoreNativeState(LiteAudioConfig previous) async {
    if (_disposed) return;
    if (previous.engine == LiteAudioEngine.usbDac && !_uac2RouteHeld) {
      // The failed transition already released the direct route; there is no
      // device to restore without re-requesting permission and rerouting.
      return;
    }
    try {
      if (_uac2RouteHeld) {
        await uac2.updateSettings(previous.uac2);
        if (uac2 is LiteUac2ControlPort) {
          await (uac2 as LiteUac2ControlPort).setExclusiveMode(
            previous.uac2.bitPerfect,
          );
        }
      }
      final LiteEngineStatus status = await dsp.configureEngine(
        previous.engine,
        deviceId: previous.engine == LiteAudioEngine.usbDac
            ? _uac2Status.deviceId
            : null,
      );
      _engineStatus = status;
      _audioSessionIdSnapshot = status.sessionId;
      await _applyDspOptions(previous.uac2);
      final BasicAudioPort target = audio;
      if (target is LiteAudioOutputReloadPort) {
        await (target as LiteAudioOutputReloadPort).reloadForOutputChange(
          preferredSampleRate: _preferredOutputSampleRate(previous),
        );
      }
      await applyDsp(previous);
    } on Object {
      // The original failure remains the actionable error. A subsequent
      // route/health refresh will expose any compensation failure.
    }
  }

  Future<void> _applyDspOptionsAndPayload() async {
    await _applyDspOptions(_config.uac2);
    await applyDsp();
  }

  Future<void> _fallbackFromUsbRoute() async {
    if (_disposed ||
        _uac2RouteHeld ||
        _config.engine != LiteAudioEngine.usbDac) {
      return;
    }
    _config = _config.copyWith(engine: LiteAudioEngine.androidManaged);
    await storage.write(storageKey, jsonEncode(_config.toJson()));
    final bool outputReady = await _reloadOutputAndApply(_config);
    if (outputReady) await applyDsp();
    _lastStableConfig = _config;
    if (!outputReady) notifyListeners();
  }

  Future<bool> _fallbackFailedUsbRoute({String error = ''}) async {
    _uac2Status = await uac2.clearRoute();
    if (_uac2RouteHeld || _uac2Status.error.isNotEmpty) {
      if (!_disposed) notifyListeners();
      return false;
    }
    if (uac2 is LiteUac2ControlPort) {
      await (uac2 as LiteUac2ControlPort).setPlaybackActive(false);
    }
    _config = _config.copyWith(engine: LiteAudioEngine.androidManaged);
    await storage.write(storageKey, jsonEncode(_config.toJson()));
    if (_disposed) return false;
    if (!await _reloadOutputAndApply(_config)) {
      if (error.isNotEmpty && !_disposed) {
        _uac2Status = _uac2Status.copyWith(
          state: LiteUac2State.error,
          error: error,
          warning: _configError,
        );
        notifyListeners();
      }
      return false;
    }
    await applyDsp();
    _lastStableConfig = _config;
    if (error.isNotEmpty && !_disposed) {
      _uac2Status = _uac2Status.copyWith(
        state: LiteUac2State.error,
        error: error,
      );
      notifyListeners();
    }
    return _engineStatus.active;
  }

  Future<bool> updateUac2(LiteUac2Settings settings) async {
    final bool changed = await update(_config.copyWith(uac2: settings));
    if (!changed || !_uac2RouteHeld) return changed;
    return routeUac2(_uac2Status.deviceId);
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
    if (!_uac2RouteHeld || _uac2Status.deviceId.isEmpty) return;
    if (uac2 is LiteUac2StatusPort) {
      final bool wasHeld = _uac2RouteHeld;
      final LiteUac2Status refreshed = await (uac2 as LiteUac2StatusPort)
          .status();
      if (_disposed) return;
      _uac2Status = refreshed;
      notifyListeners();
      if (wasHeld && !_uac2RouteHeld) {
        if (_config.engine == LiteAudioEngine.usbDac) {
          await _fallbackFromUsbRoute();
        } else {
          await _applyDspOptionsAndPayload();
        }
        return;
      }
      if (wasHeld && _uac2RouteHeld && !refreshed.active) {
        _scheduleUnhealthyRouteCleanup();
      }
    } else if (uac2 is LiteUac2ControlPort) {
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

  void _scheduleUnhealthyRouteCleanup() {
    if (_disposed || _uac2RecoveryInFlight != null) return;
    final Future<bool> operation = _recoverUnhealthyRoute();
    _uac2RecoveryInFlight = operation;
    unawaited(
      operation.whenComplete(() {
        if (identical(_uac2RecoveryInFlight, operation)) {
          _uac2RecoveryInFlight = null;
        }
      }),
    );
  }

  Future<bool> _recoverUnhealthyRoute() async {
    try {
      return await routeUac2('');
    } on Object catch (error) {
      if (!_disposed) {
        _uac2Status = _uac2Status.copyWith(
          state: LiteUac2State.error,
          warning: 'UAC2 路由清理失败：$error',
        );
        notifyListeners();
      }
      return false;
    }
  }

  Future<bool> _clearUac2ForManagedOutput() {
    final Future<bool>? recovery = _uac2RecoveryInFlight;
    return recovery ?? routeUac2('');
  }

  Future<void> applyDsp([LiteAudioConfig? config]) {
    if (_disposed) return Future<void>.value();
    _dspApplyRequested = true;
    _dspApplyConfig = config;
    final Future<void>? running = _dspApplyInFlight;
    if (running != null) return running;

    late final Future<void> operation;
    operation = _drainDspApplies().whenComplete(() {
      if (identical(_dspApplyInFlight, operation)) _dspApplyInFlight = null;
    });
    _dspApplyInFlight = operation;
    return operation;
  }

  Future<void> _drainDspApplies() async {
    while (_dspApplyRequested && !_disposed) {
      _dspApplyRequested = false;
      final int? sessionId = _hasAudioSnapshot ? _audioSessionIdSnapshot : null;
      if (sessionId == null) {
        _lastAppliedSessionId = null;
        _dspStatus = const LiteDspStatus(message: '等待音频会话');
        if (kDebugMode) LitePerfMonitor.event('audio_dsp_wait_session');
        notifyListeners();
        return;
      }
      _lastAppliedSessionId = sessionId;
      final LiteAudioConfig snapshot = _dspApplyConfig ?? _config;
      _dspApplyConfig = null;
      final Stopwatch watch = Stopwatch()..start();
      final LiteDspStatus status = await dsp.apply(
        buildLiteAudioPayload(snapshot, audioSessionId: sessionId),
      );
      watch.stop();
      if (_disposed) return;
      if (_dspApplyRequested) continue;
      _dspStatus = status;
      if (kDebugMode) {
        LitePerfMonitor.duration('audio_dsp_apply', watch.elapsed);
        LitePerfMonitor.event('audio_dsp_apply', <String, Object?>{
          'session': sessionId,
          'applied': status.applied.length,
          'skipped': status.skipped.length,
          'us': watch.elapsedMicroseconds,
        });
      }
      notifyListeners();
    }
  }

  void _audioStateChanged(BasicAudioState state) {
    if (_disposed || !_loaded) return;
    final bool generationChanged = _observedAudioGeneration != state.generation;
    _observedAudioGeneration = state.generation;
    final bool sessionChanged = state.audioSessionId != _audioSessionIdSnapshot;
    _audioSessionIdSnapshot = state.audioSessionId;
    _hasAudioSnapshot = true;
    if (!generationChanged &&
        !sessionChanged &&
        _lastAppliedSessionId != null) {
      return;
    }
    if (!generationChanged &&
        !sessionChanged &&
        _probedAudioGeneration == state.generation) {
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
    if (_sessionProbeInFlight) {
      if (sessionChanged) _dspApplyRequested = true;
      return;
    }
    _sessionProbeInFlight = true;
    unawaited(_applyForCurrentSession());
  }

  void _audioDspStatusChanged(LiteDspStatus status) {
    if (_disposed) return;
    _dspStatus = status;
    notifyListeners();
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
    if (_audioReleased) return;
    _audioReleased = true;
    try {
      await dsp.release();
    } finally {
      await audio.dispose();
      if (!_disposed) streamInfo.value = '';
    }
  }

  /// 完整关闭链路：先停止监听/定时器，再释放 native 音频后端。
  Future<void> shutdown() {
    return _shutdownInFlight ??= _shutdown();
  }

  Future<void> _shutdown() async {
    if (!_disposed) dispose();
    await disposeAudio();
  }

  /// 每 2s 读取一次当前音频链路真值，变化时才通知（ValueNotifier 去重）。
  /// 位深探测是异步文件操作，走异步组串；2s 一拍不会重叠（端口内有缓存与在飞闸）。
  void _refreshStreamInfo() {
    unawaited(_refreshStreamInfoNow());
  }

  @visibleForTesting
  Future<void> refreshStreamInfo() => _refreshStreamInfoNow();

  Future<void> _refreshStreamInfoNow() {
    if (_disposed) return Future<void>.value();
    _streamInfoRefreshRequested = true;
    final Future<void>? running = _streamInfoRefreshInFlight;
    if (running != null) return running;

    late final Future<void> operation;
    operation = _drainStreamInfoRefreshes().whenComplete(() {
      if (identical(_streamInfoRefreshInFlight, operation)) {
        _streamInfoRefreshInFlight = null;
      }
    });
    _streamInfoRefreshInFlight = operation;
    return operation;
  }

  Future<void> _drainStreamInfoRefreshes() async {
    while (_streamInfoRefreshRequested && !_disposed) {
      _streamInfoRefreshRequested = false;
      await _refreshStreamInfoOnce();
    }
  }

  Future<void> _refreshStreamInfoOnce() async {
    if (_uac2RouteHeld) await refreshUac2RouteStatus();
    final String label = await _streamLabel();
    if (_disposed) return;
    if (streamInfo.value != label) {
      streamInfo.value = label;
    }
  }

  /// 组当前链路流信息串；链路无活动流时为空串。
  Future<String> _streamLabel() async {
    if (!audio.state.playing && !audio.state.buffering) return '';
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
    final LiteStreamInfoPort? port = audio is LiteStreamInfoPort
        ? audio as LiteStreamInfoPort
        : null;
    if (port != null) {
      final int? sampleRate = port.engineSampleRate();
      if (sampleRate != null && sampleRate > 0) {
        final int? bitDepth = port.engineBitDepth();
        final int? bitrate = port.engineBitrate();
        final int? channels = port.engineChannels();
        final String output = <String>[
          _kHzLabel(sampleRate),
          if (channels != null && channels > 0) '${channels}ch',
        ].join(' ');
        final String source = <String>[
          if (bitDepth != null && bitDepth > 0) '$bitDepth-Bit',
          if (bitrate != null && bitrate > 0) '${(bitrate / 1000).round()}kbps',
        ].join(' ');
        return source.isEmpty ? '输出 $output' : '输出 $output · 源 $source';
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

  /// 键盘音量键的唯一入口：步进作用于应用内音量（不是系统音量）。
  /// 音源尚未起播时也照常写入，下一次 prepare 会带上新值；音量上限按 0..1
  /// 夹取，与播放条/设置页滑杆共用同一条链路。
  Future<void> adjustVolume(double delta) async {
    if (_disposed) return;
    await _setAudioVolume((audio.state.volume + delta).clamp(0.0, 1.0));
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
    if (_dspStatusListenerAttached && audio is LiteDspStatusPort) {
      (audio as LiteDspStatusPort).setDspStatusListener(null);
      _dspStatusListenerAttached = false;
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
