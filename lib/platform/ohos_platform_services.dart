// HarmonyOS（OHOS）平台服务适配。
//
// 复用 Flutter 跨平台偏好和包信息，补齐 Android 通道在 OHOS 上没有的
// packageInfo / openUrl 能力。媒体会话与插件桥使用同一套回环行协议，由
// OHOS ArkTS 宿主传入端口、脚本和用户插件目录。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/settings/basic_settings_port.dart';
import '../core/mode/mode_store.dart';
import '../entry/entry_app.dart';
import '../basic/platform_playback.dart';
import '../lite/audio/lite_audio_models.dart';
import '../lite/audio/lite_audio_dsp.dart';
import '../lite/audio/lite_audio_ports.dart';
import 'media_session.dart';

const String ohosPlatformChannelName = 'rhine.music/ohos_platform';
const String ohosPluginDirMethod = 'pluginDir';
const String ohosPackageInfoMethod = 'packageInfo';
const String ohosOpenUrlMethod = 'openUrl';
const String ohosModeChannelName = 'rhine.music/launch';

/// 共享偏好持久化 + OHOS 原生包信息/URL 打开。
class OhosBasicSettingsPort implements BasicSettingsPort {
  OhosBasicSettingsPort({
    Future<SharedPreferences> Function()? preferences,
    BasicSettingsHostPort? host,
    MethodChannel? channel,
  }) : _delegate = SharedPreferencesBasicSettingsPort(
         preferences: preferences,
         host: host ?? OhosBasicSettingsHostPort(channel: channel),
       );

  final SharedPreferencesBasicSettingsPort _delegate;

  @override
  Future<Map<String, String>> readAll() => _delegate.readAll();

  @override
  Future<bool> write(String key, String value) => _delegate.write(key, value);

  @override
  Future<void> remove(String key) => _delegate.remove(key);

  @override
  Future<BasicSettingsPackageInfo> packageInfo() => _delegate.packageInfo();

  @override
  Future<bool> openUrl(String url) => _delegate.openUrl(url);
}

class OhosBasicSettingsHostPort implements BasicSettingsHostPort {
  const OhosBasicSettingsHostPort({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(ohosPlatformChannelName);

  final MethodChannel _channel;

  @override
  Future<BasicSettingsPackageInfo> packageInfo() async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>(
        ohosPackageInfoMethod,
      );
      if (raw is! Map) {
        return BasicSettingsPackageInfo.unknown;
      }
      return BasicSettingsPackageInfo(
        packageName: raw['packageName'] is String
            ? raw['packageName']! as String
            : '',
        versionName: raw['versionName'] is String
            ? raw['versionName']! as String
            : '',
        versionCode: raw['versionCode'] is int ? raw['versionCode']! as int : 0,
        debuggable: raw['debuggable'] == true,
      );
    } on PlatformException {
      return BasicSettingsPackageInfo.unknown;
    } on MissingPluginException {
      return BasicSettingsPackageInfo.unknown;
    }
  }

  @override
  Future<bool> openUrl(String url) async {
    try {
      final Object? ok = await _channel.invokeMethod<Object?>(
        ohosOpenUrlMethod,
        <String, Object?>{'url': url},
      );
      return ok == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

/// OHOS 主机的模式保存/读取；与 Qt FullMode 共用同一偏好键。
///
/// HarmonyOS 的 shared_preferences 实现把 Dart key 加 `flutter.` 前缀后写入
/// OHOS data_preferences 的 `FlutterSharedPreferences` 文件。Qt 侧直接读同一
/// 个文件，键名因此也必须带上这个前缀。
class OhosModeStore implements ModeStore {
  const OhosModeStore({
    this.preferences,
    this.channel = const MethodChannel(ohosModeChannelName),
  });

  final Future<SharedPreferences> Function()? preferences;
  final MethodChannel channel;
  static const String nativePreferencePrefix = 'flutter.';

  Future<SharedPreferences> _open() =>
      (preferences ?? SharedPreferences.getInstance)();

  @override
  Future<ModeSelection> read() async {
    // Qt FullMode writes filesDir/rhine-mode when switching back to Lite.
    // Ask the ArkTS host first so it can import that file into
    // FlutterSharedPreferences before shared_preferences reloads from disk.
    try {
      final String? nativeMode = await channel.invokeMethod<String>('read');
      if (nativeMode == null ||
          nativeMode == 'missing' ||
          nativeMode == 'full' ||
          nativeMode == 'lite' ||
          nativeMode == 'invalid') {
        final SharedPreferences prefs = await _open();
        await prefs.reload();
      }
      if (nativeMode == 'missing' ||
          nativeMode == 'full' ||
          nativeMode == 'lite' ||
          nativeMode == 'invalid') {
        return switch (nativeMode) {
          'full' => ModeSelection.full,
          'lite' => ModeSelection.lite,
          'invalid' => ModeSelection.invalid,
          _ => ModeSelection.missing,
        };
      }
    } on PlatformException {
      // Host channel unavailable (for example in tests or early boot): fall
      // through to the shared_preferences store.
    } on MissingPluginException {
      // Same fallback as PlatformException.
    }
    try {
      final SharedPreferences prefs = await _open();
      return switch (prefs.getString(
        SharedPreferencesModeStore.modePreferenceKey,
      )) {
        null => ModeSelection.missing,
        'full' => ModeSelection.full,
        'lite' => ModeSelection.lite,
        _ => ModeSelection.invalid,
      };
    } on Object {
      return ModeSelection.missing;
    }
  }

  @override
  Future<void> write(RhineMode mode) async {
    final SharedPreferences prefs = await _open();
    if (!await prefs.setString(
      SharedPreferencesModeStore.modePreferenceKey,
      mode.name,
    )) {
      await prefs.reload();
      throw StateError('无法保存使用模式');
    }
  }
}

/// OHOS 的模式启动通道；FullMode 交由 ArkTS 宿主加载 Qt 动态库。
class OhosModeLauncher implements ModeLauncher {
  const OhosModeLauncher({
    this.channel = const MethodChannel(ohosModeChannelName),
  });

  final MethodChannel channel;

  @override
  Future<void> start(RhineMode mode) async {
    await channel.invokeMethod<void>('start', mode.name);
  }

  @override
  Future<void> exit() async {
    await channel.invokeMethod<void>('exit');
  }
}

/// OHOS 插件根目录：原生宿主返回私有/共享目录，Dart 只在失败时回退到
/// 应用支持目录下的 plugins，不硬编码 Android 路径。
Future<String?> resolveOhosPluginDir({
  MethodChannel? channel,
  bool probe = true,
}) async {
  final MethodChannel target =
      channel ?? const MethodChannel(ohosPlatformChannelName);
  try {
    final String? path = await target.invokeMethod<String>(ohosPluginDirMethod);
    if (path != null && path.isNotEmpty) {
      return path;
    }
  } on PlatformException {
    // fall through
  } on MissingPluginException {
    // fall through
  }
  if (!probe) {
    return null;
  }
  try {
    final Directory support = await _ohosApplicationSupportDirectory();
    final Directory directory = Directory('${support.path}/plugins');
    await directory.create(recursive: true);
    return directory.path;
  } on Object {
    return null;
  }
}

Future<Directory?> resolveOhosPluginRoot() async {
  final String? path = await resolveOhosPluginDir();
  if (path == null || path.isEmpty) return null;
  final Directory directory = Directory(path);
  await directory.create(recursive: true);
  return directory;
}

Future<Directory> _ohosApplicationSupportDirectory() async {
  const MethodChannel paths = MethodChannel('plugins.flutter.io/path_provider');
  final String? path = await paths.invokeMethod<String>(
    'getApplicationSupportDirectory',
  );
  if (path == null || path.isEmpty) {
    throw StateError('OHOS application support path unavailable');
  }
  return Directory(path);
}

/// OHOS 媒体控件端口。当前阶段共享 ArkTS 宿主提供的 `rhine.music.database/media_session`
/// 通道（保证与音乐 UI 的事件契约一致）；在系统媒体会话宿主尚未启用时，所有
/// 调用安全降级为 no-op / false，不阻断播放链路。
class OhosMediaSessionPort implements MediaSessionPort {
  OhosMediaSessionPort({MethodChannel? methodChannel})
    : _delegate = MethodChannelMediaSession(
        methodChannel:
            methodChannel ?? const MethodChannel(mediaSessionMethodChannelName),
      );

  final MethodChannelMediaSession _delegate;

  @override
  Stream<String> get actions => _delegate.actions;

  @override
  Future<bool> ensureStarted() async {
    try {
      return await _delegate.ensureStarted();
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> update(MediaSessionState state) async {
    try {
      await _delegate.update(state);
    } on PlatformException {
      // HarmonyOS 系统媒体会话尚在暂缓范围，忽略未实现错误。
    } on MissingPluginException {
      // 同上。
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _delegate.stop();
    } on PlatformException {
      // 同上。
    } on MissingPluginException {
      // 同上。
    }
  }

  @override
  Future<String?> cacheDirectory() async {
    try {
      return await _delegate.cacheDirectory();
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> dispose() async {
    try {
      await _delegate.dispose();
    } on PlatformException {
      // 忽略平台通道已消失的收尾错误。
    } on MissingPluginException {
      // 同上。
    }
  }
}

/// OHOS 上将 Flick 的 Android 专属 JNI/音频初始化降级为安全空实现，保留
/// 播放控制状态与 UI 契约；真正音频后端由 OHOS native 通道补齐后接管。
class OhosLiteAudioPort implements BasicAudioPort, BasicAudioVolumePort {
  OhosLiteAudioPort({
    this.channel = const MethodChannel('rhine.music.database/lite_audio'),
    EventChannel? stateChannel,
  }) : _stateChannel =
           stateChannel ?? const EventChannel(basicAudioStateChannel) {
    _subscription = _stateChannel.receiveBroadcastStream().listen(
      _onPlatformState,
      onError: _onPlatformError,
    );
  }

  final MethodChannel channel;
  final EventChannel _stateChannel;
  StreamSubscription<dynamic>? _subscription;
  final List<void Function(BasicAudioState)> _listeners = [];
  BasicAudioState _state = BasicAudioState.idle;
  int _generation = 0;

  @override
  BasicAudioState get state => _state;

  @override
  void addListener(void Function(BasicAudioState) listener) {
    _listeners.add(listener);
  }

  @override
  void removeListener(void Function(BasicAudioState) listener) {
    _listeners.remove(listener);
  }

  void _publish(BasicAudioState state) {
    _state = state;
    for (final listener in List<void Function(BasicAudioState)>.of(
      _listeners,
    )) {
      listener(state);
    }
  }

  /// ArkTS `RhineAudioPlugin` 通过 `basic_audio_state` EventChannel 推送
  /// AVPlayer 的异步状态（prepared/playing/paused/timeUpdate）。方法回包
  /// 到达时 AVPlayer 往往还没切完状态，必须采纳事件通道里的真实快照。
  void _onPlatformState(Object? event) {
    final BasicAudioState? parsed = BasicAudioState.tryParse(event);
    if (parsed == null || parsed.generation < _generation) {
      return;
    }
    _publish(parsed);
  }

  void _onPlatformError(Object error, StackTrace stackTrace) {
    // 平台事件失败时保持当前状态；MethodChannel 回包与 getState 仍可兜底。
  }

  @override
  Future<void> prepare(String url, {required int generation}) async {
    _generation = generation;
    _publish(
      _state.copyWith(
        generation: generation,
        playing: false,
        buffering: url.trim().isNotEmpty,
        completed: false,
        positionMs: 0,
        durationMs: 0,
        error: '',
      ),
    );
    try {
      final Object? raw = await channel.invokeMethod<Object?>(
        'prepare',
        <String, Object?>{'url': url, 'generation': generation},
      );
      if (raw is Map) {
        _publish(BasicAudioState.tryParse(raw) ?? _state);
      }
    } on Object {
      // Native backend is optional in the first OHOS milestone; keep UI alive.
    }
  }

  @override
  Future<void> play({required int generation}) async {
    if (generation != _generation) return;
    try {
      final Object? raw = await channel.invokeMethod<Object?>(
        'play',
        <String, Object?>{'generation': generation},
      );
      if (raw is Map) _publish(BasicAudioState.tryParse(raw) ?? _state);
    } on Object {
      _publish(
        _state.copyWith(playing: true, buffering: false, completed: false),
      );
    }
  }

  @override
  Future<void> pause({required int generation}) async {
    if (generation != _generation) return;
    try {
      final Object? raw = await channel.invokeMethod<Object?>(
        'pause',
        <String, Object?>{'generation': generation},
      );
      if (raw is Map) _publish(BasicAudioState.tryParse(raw) ?? _state);
    } on Object {
      _publish(_state.copyWith(playing: false, buffering: false));
    }
  }

  @override
  Future<void> seekTo(double positionMs, {required int generation}) async {
    if (generation != _generation) return;
    try {
      final Object? raw = await channel.invokeMethod<Object?>(
        'seekTo',
        <String, Object?>{'positionMs': positionMs, 'generation': generation},
      );
      if (raw is Map) _publish(BasicAudioState.tryParse(raw) ?? _state);
    } on Object {
      _publish(
        _state.copyWith(positionMs: positionMs.clamp(0, double.infinity)),
      );
    }
  }

  @override
  Future<void> stop() async {
    try {
      await channel.invokeMethod<void>('stop');
    } on Object {
      // ignore missing native backend
    }
    _publish(
      _state.copyWith(playing: false, buffering: false, completed: true),
    );
  }

  @override
  Future<void> setVolume(double fraction) async {
    final double volume = fraction.isFinite
        ? fraction.clamp(0.0, 1.0)
        : _state.volume;
    _publish(_state.copyWith(volume: volume));
    try {
      await channel.invokeMethod<void>('setVolume', volume);
    } on Object {
      // ignore missing native backend
    }
  }

  @override
  Future<void> dispose() async {
    _generation += 1;
    final StreamSubscription<dynamic>? subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    try {
      await channel.invokeMethod<void>('dispose');
    } on Object {
      // Native backend optional during early boot.
    }
    _publish(BasicAudioState.idle);
    _listeners.clear();
  }
}

/// HarmonyOS 阶段只提供系统 AVPlayer 主音频链路；Flick 的 EQ/FX、
/// 独占 UAC2/DAC 与频谱不在本阶段启用。该端口把这一边界明确、稳定地
/// 报告给 LiteAudioLink，避免尝试加载缺失的 Rust 动态库。
class OhosLiteDspPort implements LiteAudioPort, LiteAudioOptionsPort {
  const OhosLiteDspPort();

  static const LiteDspStatus _status = LiteDspStatus(
    message: 'HarmonyOS 暂不支持高级音效与 USB DAC 独占',
    skipped: <String>['均衡器与音效暂未适配', 'USB DAC / UAC2 独占暂未适配', '音频重构模型暂未适配'],
  );

  @override
  Future<int?> audioSessionId() async => 1;

  @override
  Future<LiteEngineStatus> configureEngine(
    LiteAudioEngine engine, {
    String? deviceId,
  }) async => LiteEngineStatus(
    engine: LiteAudioEngine.androidManaged,
    active: true,
    lowLatency: false,
  );

  @override
  Future<LiteDspStatus> apply(LiteAudioPayload payload) async => _status;

  @override
  Future<void> applyOptions(LiteUac2Settings settings) async {}

  @override
  Future<void> release() async {}
}

/// OHOS 不提供 UAC2 设备枚举；空设备与安全 no-op 保持界面不抛错。
class OhosLiteUac2Port
    implements
        LiteUac2Port,
        LiteUac2EventPort,
        LiteUac2ControlPort,
        LiteUac2StatusPort {
  const OhosLiteUac2Port();

  @override
  Future<List<LiteUac2Device>> devices() async => const <LiteUac2Device>[];

  @override
  Future<bool> requestPermission(String deviceId) async => false;

  @override
  Future<LiteUac2Status> route(
    String deviceId,
    LiteUac2Settings settings,
  ) async => LiteUac2Status.disconnected;

  @override
  Future<LiteUac2Status> clearRoute() async => LiteUac2Status.disconnected;

  @override
  Future<bool> updateSettings(LiteUac2Settings settings) async => true;

  @override
  void setDeviceChangeHandler(void Function(List<LiteUac2Device>)? handler) {}

  @override
  Future<bool> setVolume(
    double volume, {
    bool hardwareOnly = false,
    bool sliderCurve = false,
  }) async => false;

  @override
  Future<bool> setMuted(bool muted, {bool hardwareOnly = false}) async => false;

  @override
  Future<bool> setExclusiveMode(bool enabled) async => false;

  @override
  Future<bool> setPlaybackActive(bool active) async => false;

  @override
  Future<double?> volume({bool hardwareOnly = false}) async => null;

  @override
  Future<bool?> muted({bool hardwareOnly = false}) async => null;

  @override
  Future<LiteUac2Status> status() async => LiteUac2Status.disconnected;
}

/// OHOS 的 FullMode 启动器：把模式握手交给 ArkTS 宿主，宿主负责在同进程
/// 加载 Qt OHOS 动态库并创建 QAbility/QML 窗口。
class OhosFullModeLauncher implements ModeLauncher {
  const OhosFullModeLauncher({
    this.channel = const MethodChannel(ohosModeChannelName),
  });

  final MethodChannel channel;

  @override
  Future<void> start(RhineMode mode) async {
    if (mode != RhineMode.full) {
      return;
    }
    await channel.invokeMethod<void>('start', mode.name);
  }

  @override
  Future<void> exit() async {
    await channel.invokeMethod<void>('exit');
  }

  Future<void> launch() => start(RhineMode.full);
}

/// 诊断配置：OHOS 默认不上报 Clarity/Sentry 原生 SDK，避免缺平台插件时
/// 初始化链路阻断开机；Dart 层业务错误仍可在 debug 日志中查看。
@visibleForTesting
bool ohosDiagnosticsNativeEnabled() => false;
