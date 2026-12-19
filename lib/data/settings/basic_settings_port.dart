// [file] basic_settings_port.dart - 区块索引: [basic-settings-package-info] [shared-preferences-basic-settings-port] [memory-basic-settings-port]
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/preference_store.dart';

/// 跨语言契约：Android 侧 porting/BasicSettingsChannel.kt 的 CHANNEL 逐字相同。
const String basicSettingsChannelName = 'rhine.music.database/basic_settings';

/// 本 APK 的真实版本真值（PackageManager 读出来的，不是写死的）。
/// 平台没有报告 versionName 时的可见版本串（如实说“未知”，不编版本号）。
const String basicSettingsUnknownVersion = '未知版本';

// [basic-settings-package-info] BasicSettingsPackageInfo
class BasicSettingsPackageInfo {
  const BasicSettingsPackageInfo({
    required this.packageName,
    required this.versionName,
    required this.versionCode,
    required this.debuggable,
  });

  static const BasicSettingsPackageInfo unknown = BasicSettingsPackageInfo(
    packageName: '',
    versionName: '',
    versionCode: 0,
    debuggable: true,
  );

  final String packageName;
  final String versionName;
  final int versionCode;

  /// true = debuggable 构建 → 面板显示"开发版"并画 commit 行。
  final bool debuggable;
}

/// Full 与 Lite 共用 `panel/` 偏好和原生包信息通道。
const String basicSettingsPreferencePrefix = 'panel/';

/// 设置持久化的宿主端口（Android = MethodChannel；测试 = 内存）。
abstract interface class BasicSettingsHostPort {
  Future<BasicSettingsPackageInfo> packageInfo();

  Future<bool> openUrl(String url);
}

abstract class BasicSettingsPort {
  Future<Map<String, String>> readAll();
  Future<bool> write(String key, String value);
  Future<void> remove(String key);
  Future<BasicSettingsPackageInfo> packageInfo();
  Future<bool> openUrl(String url);
}

/// 真实落盘：通道失败一律收敛成"失败"，绝不假装写成功。
class MethodChannelBasicSettingsPort
    implements BasicSettingsPort, BasicSettingsHostPort {
  MethodChannelBasicSettingsPort({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(basicSettingsChannelName);

  final MethodChannel _channel;

  @override
  Future<Map<String, String>> readAll() async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>('all');
      if (raw is! Map) {
        return const <String, String>{};
      }
      final Map<String, String> out = <String, String>{};
      raw.forEach((Object? key, Object? value) {
        if (key is String && value is String) {
          out[key] = value;
        }
      });
      return out;
    } catch (_) {
      return const <String, String>{};
    }
  }

  @override
  Future<bool> write(String key, String value) async {
    try {
      final Object? ok = await _channel.invokeMethod<Object?>(
        'write',
        <String, Object?>{'key': key, 'value': value},
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> remove(String key) async {
    try {
      await _channel.invokeMethod<Object?>('remove', <String, Object?>{
        'key': key,
      });
    } catch (_) {
      // 删除失败等价于"值还在"：下一次读回会拿到旧值，面板不会撒谎。
    }
  }

  @override
  Future<BasicSettingsPackageInfo> packageInfo() async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>('packageInfo');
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
    } catch (_) {
      return BasicSettingsPackageInfo.unknown;
    }
  }

  @override
  Future<bool> openUrl(String url) async {
    try {
      final Object? ok = await _channel.invokeMethod<Object?>(
        'openUrl',
        <String, Object?>{'url': url},
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }
}

// [shared-preferences-basic-settings-port] SharedPreferencesBasicSettingsPort
/// 用 Flutter 官方 shared_preferences 真实落盘。
///
/// 键是完整 `<prefix><panel key>`（与 Qt 的 `"panel/" + key` 同一字符串），值一律字符串，
/// 解释仍归调用方。`packageInfo` / `openUrl` 不是持久化，仍走原通道。
class SharedPreferencesBasicSettingsPort implements BasicSettingsPort {
  SharedPreferencesBasicSettingsPort({
    Future<SharedPreferences> Function()? preferences,
    BasicSettingsHostPort? host,
  }) : _preferences = preferences ?? SharedPreferences.getInstance,
       _host = host ?? MethodChannelBasicSettingsPort();

  final Future<SharedPreferences> Function() _preferences;
  final BasicSettingsHostPort _host;

  @override
  Future<Map<String, String>> readAll() async {
    try {
      final SharedPreferences prefs = await _preferences();
      final Map<String, String> out = <String, String>{};
      for (final String key in prefs.getKeys()) {
        if (!key.startsWith(basicSettingsPreferencePrefix)) {
          continue;
        }
        final Object? value = prefs.get(key);
        if (value is String) {
          out[key] = value;
        }
      }
      return out;
    } catch (_) {
      // 读不到就当没有已存值：与 Qt 的"缺键给空串"同一语义，不编默认值。
      return const <String, String>{};
    }
  }

  @override
  Future<bool> write(String key, String value) async {
    // 只接受完整 `panel/<裸键>`：裸键写进去也永远读不出来（readAll 只收前缀键），
    // 那是"看起来存了、其实丢了"，宁可如实拒绝。
    if (!key.startsWith(basicSettingsPreferencePrefix)) {
      return false;
    }
    try {
      final SharedPreferences prefs = await _preferences();
      final bool ok = await prefs.setString(key, value);
      if (!ok) {
        // shared_preferences 会先把值写进内存缓存再落盘；落盘失败时缓存里已经"有值"，
        // 同进程的 readAll 会把没存住的值报成已存。这里按官方 API 重新读一次盘，
        // 让内存与本 APK 的真实落盘状态一致（失败就是失败，不假装成功）。
        await prefs.reload();
      }
      return ok;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> remove(String key) async {
    try {
      final SharedPreferences prefs = await _preferences();
      await prefs.remove(key);
    } catch (_) {
      // 删不存在的键不算错；删失败也不假装成功（读回自然还是旧值）。
    }
  }

  @override
  Future<BasicSettingsPackageInfo> packageInfo() => _host.packageInfo();

  @override
  Future<bool> openUrl(String url) => _host.openUrl(url);
}

// [memory-basic-settings-port] MemoryBasicSettingsPort
class MemoryBasicSettingsPort implements BasicSettingsPort {
  MemoryBasicSettingsPort({
    Map<String, String>? values,
    this.package = BasicSettingsPackageInfo.unknown,
    this.failWrites = false,
    this.failReads = false,
  }) : values = <String, String>{...?values};

  final Map<String, String> values;
  BasicSettingsPackageInfo package;

  /// true 时 [write] 返回 false 且不改内容（模拟 commit 失败）。
  bool failWrites;

  /// true 时 [readAll] 返回空表（模拟通道不可用）。
  bool failReads;

  /// 记录 openUrl 调用，测试断言"确实请求了真实 URL"。
  final List<String> openedUrls = <String>[];

  @override
  Future<Map<String, String>> readAll() async =>
      failReads ? const <String, String>{} : Map<String, String>.from(values);

  @override
  Future<bool> write(String key, String value) async {
    if (failWrites) {
      return false;
    }
    values[key] = value;
    return true;
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }

  @override
  Future<BasicSettingsPackageInfo> packageInfo() async => package;

  @override
  Future<bool> openUrl(String url) async {
    openedUrls.add(url);
    return true;
  }
}

/// Shares the panel backend between whitelisted settings and collection documents.
class BasicPanelPreferencePort implements PreferencePort {
  const BasicPanelPreferencePort(this._port, {this.qualified = true});

  final BasicSettingsPort _port;
  final bool qualified;

  String _key(String key) =>
      qualified ? key : '$basicSettingsPreferencePrefix$key';

  @override
  Future<String?> read(String key) async => (await _port.readAll())[_key(key)];

  @override
  Future<void> write(String key, String value) async {
    if (!await _port.write(_key(key), value)) {
      throw StateError('Settings write rejected: ${_key(key)}');
    }
  }

  @override
  Future<void> remove(String key) => _port.remove(_key(key));
}
