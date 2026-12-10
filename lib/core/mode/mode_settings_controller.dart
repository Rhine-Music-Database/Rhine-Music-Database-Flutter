// [file] mode_settings_controller.dart - 区块索引: [mode-label]
import 'package:flutter/foundation.dart';

import 'mode_store.dart';

const String modeRestartHint = '请完全退出应用，再从桌面图标启动以应用变更。';

// [mode-label] modeLabel
String modeLabel(RhineMode mode) => switch (mode) {
  RhineMode.full => '驻派模式',
  RhineMode.lite => '行动模式',
};

/// Settings use the launcher's store in both Full and Lite. This controller
/// changes the next launch only; it cannot replace the active host or root.
class ModeSettingsController extends ChangeNotifier {
  ModeSettingsController({
    required this.runningMode,
    this.store = const AndroidModeStore(),
  });

  final ModeStore store;
  final RhineMode runningMode;
  ModeSelection? _selection;
  bool _busy = false;
  bool _readFailed = false;
  bool _disposed = false;

  bool get busy => _busy;
  bool get retryRead => _readFailed || _selection == ModeSelection.invalid;
  bool get canChoose => !_busy && !retryRead && _selection != null;

  RhineMode? get storedMode => switch (_selection) {
    ModeSelection.full => RhineMode.full,
    ModeSelection.lite => RhineMode.lite,
    _ => null,
  };

  bool get restartNeeded => storedMode != null && storedMode != runningMode;

  Future<void> load() async {
    if (_busy || _disposed) return;
    _busy = true;
    notifyListeners();
    try {
      _selection = await store.read();
      _readFailed = false;
    } catch (_) {
      _selection = null;
      _readFailed = true;
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> select(RhineMode mode) async {
    if (_disposed || !canChoose) return false;
    if (storedMode == mode) return true;
    _busy = true;
    notifyListeners();
    try {
      await store.write(mode);
      _selection = switch (mode) {
        RhineMode.full => ModeSelection.full,
        RhineMode.lite => ModeSelection.lite,
      };
      return true;
    } catch (_) {
      return false;
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
