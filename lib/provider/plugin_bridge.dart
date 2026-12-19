// [file] plugin_bridge.dart - 区块索引: [plugin-bridge-reply] [plugin-bridge-client]
/// 插件平台的 Node 传输桥（Dart 侧）。
///
/// Kotlin 实现在 `android/app/src/main/kotlin/rhine/music/database/porting/`：
/// `PluginBridgeChannel.kt`（通道）+ `PluginBridge.kt`（TCP 行协议）+ `NodeHost.kt`
/// （`node::Start` 的 JNI 接缝），原生侧 `android/app/src/main/cpp/node_host.cpp`。
///
/// 协议真值是 `MusicBridge/ios-runtime.cjs`：内嵌 Node 连回本机，首帧 `{token}` 握手，
/// 之后一行一个 JSON；业务请求 `{id, route:'/native/<provider>/<operation>', params:{args}}`，
/// 响应 `{id, body:{code,value}, cookies}`。语义与 Qt `MusicApi::call` 一致。
library;

import 'package:flutter/services.dart';

/// 通道名，与 Kotlin `PluginBridgeChannel.channelName` 逐字节相同。
const String pluginBridgeChannelName = 'rhine.music/plugin_bridge';

// [plugin-bridge-reply] PluginBridgeReply
/// 一次插件请求的结果。
class PluginBridgeReply {
  const PluginBridgeReply({
    this.value,
    this.error = '',
    this.cookies = const <String>[],
    this.secrets = const <String, Object?>{},
  });

  /// `body.value`（已转成普通 Dart 结构）。
  final Object? value;

  /// 失败原因（`body.message` / `body.errorKey` / 传输错误）；空串表示成功。
  final String error;

  /// 上游下发的 cookie（登录态需要它，但持久化由插件自己管）。
  final List<String> cookies;

  /// Private worker state returned by the plugin, kept separate from UI values.
  final Map<String, Object?> secrets;

  /// 是否成功。
  bool get ok => error.isEmpty;

  /// `value` 作为 Map 读（非 Map 时返回空表）。
  Map<String, Object?> get map {
    final Object? raw = value;
    if (raw is Map) {
      return raw.map((Object? key, Object? item) => MapEntry<String, Object?>('$key', item));
    }
    return const <String, Object?>{};
  }
}

/// 插件运行时状态（面板/诊断要显示真话，所以连资源根一起回报）。
class PluginBridgeStatus {
  const PluginBridgeStatus({
    this.running = false,
    this.session = '',
    this.error = '',
    this.resources = '',
    this.plugins = '',
    this.worker = false,
  });

  final bool running;
  final String session;
  final String error;
  final String resources;
  final String plugins;
  final bool worker;

  static PluginBridgeStatus fromMap(Object? raw) {
    if (raw is! Map) {
      return const PluginBridgeStatus(error: '插件通道不可用');
    }
    bool flag(Object? value) => value == true;
    String text(Object? value) => value == null ? '' : '$value';
    return PluginBridgeStatus(
      running: flag(raw['running']),
      session: text(raw['session']),
      error: text(raw['error']),
      resources: text(raw['resources']),
      plugins: text(raw['plugins']),
      worker: flag(raw['worker']),
    );
  }
}

/// Platform transport behind [PluginBridgeClient].
abstract interface class PluginBridgeBackend {
  Future<PluginBridgeStatus> status();

  Future<String> filesDir();

  Future<void> restart();

  Future<PluginBridgeReply> request(
    String provider,
    String operation, [
    Object? args = const <Object?>[],
    Map<String, Object?> cookies = const <String, Object?>{},
    Map<String, String> environment = const <String, String>{},
    List<String> responseSecretKeys = const <String>[],
  ]);

  Future<void> dispose();
}

class MethodChannelPluginBridgeBackend implements PluginBridgeBackend {
  MethodChannelPluginBridgeBackend({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(pluginBridgeChannelName);

  final MethodChannel _channel;

  @override
  Future<PluginBridgeStatus> status() async {
    try {
      return PluginBridgeStatus.fromMap(await _channel.invokeMethod<Object?>('status'));
    } on PlatformException catch (error) {
      return PluginBridgeStatus(error: error.message ?? '插件通道调用失败');
    } on MissingPluginException {
      return const PluginBridgeStatus(error: '当前构建没有插件通道');
    }
  }

  @override
  Future<String> filesDir() async {
    try {
      return await _channel.invokeMethod<String>('filesDir') ?? '';
    } on PlatformException {
      return '';
    } on MissingPluginException {
      return '';
    }
  }

  @override
  Future<void> restart() async {
    try {
      await _channel.invokeMethod<void>('restart');
    } on PlatformException {
      // 桌面构建没有插件桥：插件由 Qt 宿主加载，无需重开。
    } on MissingPluginException {
      // 同上。
    }
  }

  @override
  Future<PluginBridgeReply> request(
    String provider,
    String operation, [
    Object? args = const <Object?>[],
    Map<String, Object?> cookies = const <String, Object?>{},
    Map<String, String> environment = const <String, String>{},
    List<String> responseSecretKeys = const <String>[],
  ]) async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>('request', <String, Object?>{
        'provider': provider,
        'operation': operation,
        'args': args,
        'cookies': cookies,
        'environment': environment,
        'responseSecretKeys': responseSecretKeys,
      });
      if (raw is! Map) {
        return const PluginBridgeReply(error: '插件通道返回了意外的结果');
      }
      final List<String> replyCookies = <String>[
        if (raw['cookies'] is List) ...<String>[for (final Object? item in raw['cookies'] as List) '$item'],
      ];
      final Map<String, Object?> replySecrets = raw['secrets'] is Map
          ? (raw['secrets'] as Map).map(
              (Object? key, Object? value) => MapEntry<String, Object?>('$key', value),
            )
          : const <String, Object?>{};
      if (raw['ok'] != true) {
        final String message = '${raw['error'] ?? ''}';
        return PluginBridgeReply(
          error: message.isEmpty ? '插件请求失败' : message,
          cookies: replyCookies,
          secrets: replySecrets,
        );
      }
      return PluginBridgeReply(
        value: raw['value'],
        cookies: replyCookies,
        secrets: replySecrets,
      );
    } on PlatformException catch (error) {
      return PluginBridgeReply(error: error.message ?? '插件通道调用失败');
    } on MissingPluginException {
      return const PluginBridgeReply(error: '当前构建没有插件通道');
    }
  }

  @override
  Future<void> dispose() async {}
}

// [plugin-bridge-client] PluginBridgeClient
/// 通道的薄封装：只负责编解码，不藏状态机。
class PluginBridgeClient {
  PluginBridgeClient({MethodChannel? channel, PluginBridgeBackend? backend})
    : _backend = backend ?? MethodChannelPluginBridgeBackend(channel: channel);

  final PluginBridgeBackend _backend;

  /// 运行时状态（会顺带把 Node 拉起来，首次调用可能要等握手）。
  Future<PluginBridgeStatus> status() => _backend.status();

  /// 应用私有 files 根（Qt 的 `AppStorage::dataDirectory()` 同源）。
  ///
  /// 只给「把插件 manifest 同步到 Qt 的扫描目录」用；拿不到时回空串，调用方跳过。
  Future<String> filesDir() => _backend.filesDir();

  /// 插件安装/卸载/启停后重开会话：Node worker 的插件 registry 在进程内只构建
  /// 一次，不重开的话后续 `/native` 请求看不到磁盘上的变化。
  Future<void> restart() => _backend.restart();

  /// 发一条 `/native/<provider>/<operation>` 请求。
  Future<PluginBridgeReply> request(
    String provider,
    String operation, [
    Object? args = const <Object?>[],
    Map<String, Object?> cookies = const <String, Object?>{},
    Map<String, String> environment = const <String, String>{},
    List<String> responseSecretKeys = const <String>[],
  ]) => _backend.request(
    provider,
    operation,
    args,
    cookies,
    environment,
    responseSecretKeys,
  );

  Future<void> dispose() => _backend.dispose();
}
