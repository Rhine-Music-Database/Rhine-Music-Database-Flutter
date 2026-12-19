// [file] linux_mode_store.dart - 区块索引: [linux-mode-store]
import 'dart:async';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/mode/mode_store.dart';

String resolveLinuxModePath({Map<String, String>? environment}) {
  final Map<String, String> env = environment ?? Platform.environment;
  final String configured = env['XDG_CONFIG_HOME']?.trim() ?? '';
  final String home = env['HOME']?.trim() ?? '';
  final String base = configured.isNotEmpty
      ? configured
      : home.isNotEmpty
      ? '$home/.config'
      : '${Directory.systemTemp.path}/rhine-music-config';
  return '$base/rhine-music-database/mode';
}

// [linux-mode-store] LinuxModeStore
/// Mode persistence shared with the Qt FullMode settings action.
class LinuxModeStore implements ModeStore {
  LinuxModeStore({
    String? path,
    Map<String, String>? environment,
    Future<SharedPreferences> Function()? preferences,
  }) : path = path ?? resolveLinuxModePath(environment: environment),
       _preferences = preferences ?? SharedPreferences.getInstance;

  final String path;
  final Future<SharedPreferences> Function() _preferences;

  @override
  Future<ModeSelection> read() async {
    final File file = File(path);
    try {
      if (await file.exists()) {
        return _decode((await file.readAsString()).trim());
      }
    } on FileSystemException {
      return ModeSelection.invalid;
    }

    // Migrate the short-lived branch-local SharedPreferences key on first run.
    try {
      final SharedPreferences legacy = await _preferences();
      final String? raw = legacy.getString(
        SharedPreferencesModeStore.modePreferenceKey,
      );
      if (raw == null) {
        return ModeSelection.missing;
      }
      final ModeSelection selection = _decode(raw);
      if (selection == ModeSelection.full || selection == ModeSelection.lite) {
        try {
          await write(
            selection == ModeSelection.full ? RhineMode.full : RhineMode.lite,
          );
        } on Object {
          // Keep the valid legacy choice for this launch; migration can retry.
        }
      }
      return selection;
    } on Object {
      return ModeSelection.missing;
    }
  }

  @override
  Future<void> write(RhineMode mode) async {
    final File file = File(path);
    await file.parent.create(recursive: true);
    final File temporary = File(
      '${file.path}.rhine-tmp-${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await temporary.writeAsString('${mode.name}\n', flush: true);
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) {
        await temporary.delete();
      }
    }
    final String stored = (await file.readAsString()).trim();
    if (stored != mode.name) {
      throw StateError('无法保存使用模式');
    }
  }

  static ModeSelection _decode(String value) => switch (value) {
    'full' => ModeSelection.full,
    'lite' => ModeSelection.lite,
    '' => ModeSelection.missing,
    _ => ModeSelection.invalid,
  };
}
