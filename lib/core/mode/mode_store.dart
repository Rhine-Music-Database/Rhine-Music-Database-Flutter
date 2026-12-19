// [file] mode_store.dart - 区块索引: [rhine-mode]
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

// [rhine-mode] RhineMode
enum RhineMode { full, lite }

enum ModeSelection { missing, full, lite, invalid }

abstract interface class ModeStore {
  Future<ModeSelection> read();
  Future<void> write(RhineMode mode);
}

/// Uses the same native preference as the Android launcher.
class AndroidModeStore implements ModeStore {
  const AndroidModeStore([this.channel = const MethodChannel('rhine.music/mode')]);

  final MethodChannel channel;

  @override
  Future<ModeSelection> read() async {
    return switch (await channel.invokeMethod<String>('read')) {
      'missing' => ModeSelection.missing,
      'full' => ModeSelection.full,
      'lite' => ModeSelection.lite,
      'invalid' => ModeSelection.invalid,
      _ => throw const FormatException('Invalid native app mode response'),
    };
  }

  @override
  Future<void> write(RhineMode mode) async {
    final stored = await channel.invokeMethod<String>('write', mode.name);
    if (stored != mode.name) {
      throw StateError('Native app mode write was not confirmed');
    }
  }
}

/// Desktop launch mode persisted through Flutter's cross-platform preference
/// backend. Linux has no native Activity handoff, so the Dart entry reads and
/// writes this value directly.
class SharedPreferencesModeStore implements ModeStore {
  const SharedPreferencesModeStore({
    this.key = modePreferenceKey,
    this.preferences,
  });

  static const String modePreferenceKey = 'rhine.mode';

  final String key;
  final Future<SharedPreferences> Function()? preferences;

  Future<SharedPreferences> _open() =>
      (preferences ?? SharedPreferences.getInstance)();

  @override
  Future<ModeSelection> read() async {
    final SharedPreferences prefs = await _open();
    return switch (prefs.getString(key)) {
      null => ModeSelection.missing,
      'full' => ModeSelection.full,
      'lite' => ModeSelection.lite,
      _ => ModeSelection.invalid,
    };
  }

  @override
  Future<void> write(RhineMode mode) async {
    final SharedPreferences prefs = await _open();
    final bool saved = await prefs.setString(key, mode.name);
    if (!saved) {
      await prefs.reload();
      throw StateError('无法保存使用模式');
    }
  }
}
