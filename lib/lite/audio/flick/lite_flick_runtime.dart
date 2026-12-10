// [file] lite_flick_runtime.dart - 区块索引: [lite-flick-runtime]
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../flick_bridge/api/audio_api.dart' as rust_audio;
import '../../flick_bridge/frb_generated.dart';

// [lite-flick-runtime] LiteFlickRuntime
/// Loads the Rust/Oboe engine once for LiteMode.
///
/// FullMode never imports this file, so its MediaPlayer path is untouched.
class LiteFlickRuntime {
  LiteFlickRuntime._();

  static final LiteFlickRuntime instance = LiteFlickRuntime._();

  Future<void>? _initializing;
  bool _initialized = false;

  bool get initialized => _initialized;

  Future<void> ensureInitialized() {
    if (_initialized) return Future<void>.value();
    return _initializing ??= _initialize();
  }

  Future<void> _initialize() async {
    if (kDebugMode) debugPrint('LiteMode: loading Flick Rust bridge');
    await RustLib.init();
    // RustLib.init creates the FRB entrypoint but does not necessarily open the
    // .so until the first generated API call. Force the dynamic library load
    // before invoking the JNI context initializer.
    rust_audio.audioIsNativeAvailable();
    final Object? contextReady = await const MethodChannel(
      'rhine.music.database/lite_audio',
    ).invokeMethod<Object?>(
      'initializeAndroidContext',
    ).timeout(const Duration(seconds: 3));
    if (kDebugMode) {
      debugPrint('LiteMode: Flick Android context ready=$contextReady');
    }
    if (contextReady != true) {
      throw StateError('Flick Android context initialization failed');
    }
    rust_audio.audioInit();
    rust_audio.audioSetHighResMode(enabled: false);
    rust_audio.audioSetDapBitPerfectEnabled(enabled: true);
    _initialized = true;
    if (kDebugMode) {
      debugPrint('LiteMode: Flick Rust audio engine initialized');
    }
  }
}
