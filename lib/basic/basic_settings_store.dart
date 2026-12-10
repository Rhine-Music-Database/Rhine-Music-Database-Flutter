// [file] basic_settings_store.dart - 区块索引: [basic-settings-package-version] [basic-settings-store]
import '../data/settings/basic_settings_port.dart';
import '../data/storage/preference_store.dart';
import '../hud/modals/settings_modal.dart';
import 'basic_settings.dart';

export '../data/settings/basic_settings_port.dart';

// [basic-settings-package-version] BasicSettingsPackageVersion
/// Full 模式的版本行投影。Lite 直接读取共享包信息。
extension BasicSettingsPackageVersion on BasicSettingsPackageInfo {
  BasicSettingsVersion? get version {
    if (versionName.isEmpty) {
      return null;
    }
    return BasicSettingsVersion(
      version: versionName,
      releaseBuild: !debuggable,
      commitTitle: '',
    );
  }
}

/// 一次加载的结果：面板要的三样真值（快照 / 版本 / 包信息）一起给。
class BasicSettingsLoad {
  const BasicSettingsLoad({
    required this.snapshot,
    required this.package,
    required this.raw,
  });

  final SettingsPreferenceSnapshot snapshot;
  final BasicSettingsPackageInfo package;

  /// 原始 `panel/<key>` 表（键含前缀，值逐字），供真实生效路径复用。
  final Map<String, String> raw;

  BasicSettingsVersion? get version => package.version;

  /// 原始表里取一个 panel key 的已存值；缺键给空串（与 Host::preference 一致）。
  String value(String panelKey) =>
      raw['$basicSettingsPreferencePrefix$panelKey'] ?? '';
}

/// 设置面板落在 `panel/<key>`（Qt/src/Host.cpp:1075），与既有 HUD 偏好同一键空间。
/// 把 `panel/<key>` 原始表收敛成 [SettingsPreferenceSnapshot]（默认值取 Qt 真值表）。
SettingsPreferenceSnapshot basicSettingsSnapshotFrom(
  Map<String, String> raw, {
  bool dark = true,
}) {
  String value(String key) => raw['$basicSettingsPreferencePrefix$key'] ?? '';
  bool flag(String key, {required bool fallback}) {
    final String text = value(key).trim().toLowerCase();
    if (text == 'on' || text == 'true' || text == '1') {
      return true;
    }
    if (text == 'off' || text == 'false' || text == '0') {
      return false;
    }
    return fallback;
  }

  int intValue(String key, int fallback) {
    final String text = value(key).trim();
    final int? parsed = int.tryParse(text);
    return parsed ?? fallback;
  }

  final String theme = value('theme');
  final String quality = value('quality');
  return SettingsPreferenceSnapshot(
    preferences: <String, String>{
      for (final MapEntry<String, String> entry in raw.entries)
        if (entry.key.startsWith(basicSettingsPreferencePrefix))
          entry.key.substring(basicSettingsPreferencePrefix.length):
              entry.value,
    },
    // 面板显示"当前生效"的配色：只有显式存过 'dark' 才是暗色，缺键（以及旧版本
    // 残留的 'system'）一律算亮色——这是本项目的默认配色，没有系统亮度检测。
    themeMode: theme == 'dark' ? 'dark' : 'light',
    reducedMotion: flag('motion', fallback: false),
    startupAnimation: flag('startup-animation', fallback: false),
    discRotation: flag('disc-rotation', fallback: false),
    // 垂直同步默认关闭、右侧画面遮罩默认 0（出厂默认）。
    vsync: flag('vsync', fallback: false),
    archiveMaskStrength: intValue('archive-mask-strength', 0),
    quality: quality.isEmpty ? 'lossless' : quality,
    alternative: flag('alternative', fallback: false),
    officialPlayerActive: false,
  );
}

// [basic-settings-store] BasicSettingsStore
/// 设置读写器：只经由 [PreferenceStore]（白名单 + 长度上限 + 离线语义都在那里）。
class BasicSettingsStore {
  BasicSettingsStore({required BasicSettingsPort port, bool offline = false})
    : _port = port,
      _preferences = PreferenceStore(
        port: BasicPanelPreferencePort(port),
        offline: offline,
      );

  final BasicSettingsPort _port;
  final PreferenceStore _preferences;

  BasicSettingsPort get port => _port;

  Future<BasicSettingsLoad> load({bool dark = false}) async {
    final Map<String, String> raw = await _port.readAll();
    return BasicSettingsLoad(
      snapshot: basicSettingsSnapshotFrom(raw, dark: dark),
      package: await _port.packageInfo(),
      raw: raw,
    );
  }

  /// 写一个 panel key（前缀由 [PreferenceStore] 自己加：它的白名单是**裸键**，
  /// 传 `panel/xxx` 会被当成未知键直接丢弃——Qt/src/Host.cpp:1107 的白名单也是裸键）。
  /// 返回真实结果：false = 没落盘。
  Future<bool> write(String panelKey, String value) =>
      _preferences.write(panelKey, value);

  Future<void> remove(String panelKey) => _preferences.remove(panelKey);

  Future<String> read(String panelKey) => _preferences.read(panelKey);

  Future<bool> openUrl(String url) => _port.openUrl(url);
}
