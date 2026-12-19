// [file] lite_flick_runtime.dart - 区块索引: [lite-flick-runtime]
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../flick_bridge/api/audio_api.dart' as rust_audio;
import '../../flick_bridge/frb_generated.dart';

@visibleForTesting
bool liteFlickNeedsAndroidContext(TargetPlatform platform) =>
    platform == TargetPlatform.android;

// [lite-flick-runtime] LiteFlickRuntime
/// Loads the Rust/Oboe engine once for LiteMode.
///
/// FullMode never imports this file, so its MediaPlayer path is untouched.
class LiteFlickRuntime {
  LiteFlickRuntime._(this._initializer);

  @visibleForTesting
  LiteFlickRuntime.test(Future<void> Function() initializer)
    : this._(initializer);

  static final LiteFlickRuntime instance = LiteFlickRuntime._(null);

  final Future<void> Function()? _initializer;
  Future<void>? _initializing;
  bool _initialized = false;

  bool get initialized => _initialized;

  Future<void> ensureInitialized() {
    if (_initialized) return Future<void>.value();
    final Future<void>? running = _initializing;
    if (running != null) return running;
    late final Future<void> operation;
    operation = _initialize()
        .then((_) {
          _initialized = true;
        })
        .whenComplete(() {
          if (identical(_initializing, operation)) _initializing = null;
        });
    _initializing = operation;
    return operation;
  }

  Future<void> _initialize() async {
    final Future<void> Function()? initializer = _initializer;
    if (initializer != null) {
      await initializer();
      return;
    }
    if (kDebugMode) debugPrint('LiteMode: loading Flick Rust bridge');
    await RustLib.init();
    // RustLib.init creates the FRB entrypoint but does not necessarily open the
    // .so until the first generated API call. Force the dynamic library load
    // before invoking the JNI context initializer.
    rust_audio.audioIsNativeAvailable();
    if (!kIsWeb && liteFlickNeedsAndroidContext(defaultTargetPlatform)) {
      final Object? contextReady =
          await const MethodChannel('rhine.music.database/lite_audio')
              .invokeMethod<Object?>('initializeAndroidContext')
              .timeout(const Duration(seconds: 3));
      if (kDebugMode) {
        debugPrint('LiteMode: Flick Android context ready=$contextReady');
      }
      if (contextReady != true) {
        throw StateError('Flick Android context initialization failed');
      }
    }
    rust_audio.audioInit();
    rust_audio.audioSetHighResMode(enabled: false);
    // UI 的 bit-perfect 默认关闭；真实偏好由 LiteAudioLink 加载后下发。
    // 这里不能预置 true，否则新引擎会绕过 DSP，而设置页仍显示未启用。
    rust_audio.audioSetDapBitPerfectEnabled(enabled: false);
    if (kDebugMode) {
      debugPrint('LiteMode: Flick Rust audio engine initialized');
    }
  }
}
