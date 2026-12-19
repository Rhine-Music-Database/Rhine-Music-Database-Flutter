// [file] linux_plugin_bridge.dart - 区块索引: [linux-node-host] [linux-bridge-paths] [linux-plugin-bridge]
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:package_info_plus/package_info_plus.dart';

import '../bridge/node_runtime.dart';
import '../provider/plugin_bridge.dart';

const String linuxApplicationId = 'rhine.music.rhine_music_database';
const Duration linuxBridgeRequestTimeout = Duration(seconds: 60);

String _joinPath(String base, String leaf) {
  var normalized = base;
  while (normalized.length > 1 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  return normalized == '/' ? '/$leaf' : '$normalized/$leaf';
}

bool _bridgeExists(String root) {
  return File(_joinPath(_joinPath(root, 'MusicBridge'), 'ios-runtime.cjs'))
          .existsSync() &&
      File(_joinPath(_joinPath(root, 'MusicBridge'), 'worker.cjs')).existsSync();
}

// [linux-bridge-paths] LinuxBridgePaths
/// Resolve the MusicBridge and user-data roots without depending on an Android
/// application context.
class LinuxBridgePaths {
  LinuxBridgePaths({
    String? resourcesRoot,
    String? dataRoot,
    String? cacheRoot,
    String? nodeExecutable,
    Map<String, String>? environment,
    String? executablePath,
    String? workingDirectory,
  }) : resourcesRoot =
           resourcesRoot ??
           findLinuxMusicBridgeRoot(
             environment: environment,
             executablePath: executablePath,
             workingDirectory: workingDirectory,
           ),
       dataRoot =
           dataRoot ??
           resolveLinuxDataRoot(environment: environment),
       cacheRoot =
           cacheRoot ??
           resolveLinuxCacheRoot(environment: environment),
       nodeExecutable =
           nodeExecutable ??
           resolveLinuxNodeExecutable(
             resourcesRoot:
                 resourcesRoot ??
                 findLinuxMusicBridgeRoot(
                   environment: environment,
                   executablePath: executablePath,
                   workingDirectory: workingDirectory,
                 ),
             environment: environment,
           );

  final String? resourcesRoot;
  final String dataRoot;
  final String cacheRoot;
  final String nodeExecutable;

  String get pluginRoot => _joinPath(dataRoot, 'plugins');
  String get cliHome => _joinPath(_joinPath(dataRoot, 'plugin-data'), 'cli');
  String get nodeTemp => _joinPath(cacheRoot, 'rhine-node');
  String get workerPath =>
      resourcesRoot == null
          ? ''
          : _joinPath(_joinPath(resourcesRoot!, 'MusicBridge'), 'worker.cjs');
  String get runtimePath =>
      resourcesRoot == null
          ? ''
          : _joinPath(
              _joinPath(resourcesRoot!, 'MusicBridge'),
              'ios-runtime.cjs',
            );

  void ensureDirectories() {
    Directory(pluginRoot).createSync(recursive: true);
    Directory(dataRoot).createSync(recursive: true);
    Directory(cliHome).createSync(recursive: true);
    Directory(nodeTemp).createSync(recursive: true);
  }

  String dataDirForProvider(String provider) {
    final String safe = RegExp(r'^[a-z0-9-]{1,40}$').hasMatch(provider)
        ? provider
        : 'provider';
    final String dir = _joinPath(_joinPath(dataRoot, 'plugin-data'), safe);
    Directory(dir).createSync(recursive: true);
    return dir;
  }
}

String? findLinuxMusicBridgeRoot({
  Map<String, String>? environment,
  String? executablePath,
  String? workingDirectory,
}) {
  final Map<String, String> env = environment ?? Platform.environment;
  final String? configured = env['RHINE_BRIDGE_ROOT']?.trim();
  if (configured != null && configured.isNotEmpty) {
    if (_bridgeExists(configured)) {
      return configured;
    }
    final String nested = _joinPath(configured, 'MusicBridge');
    if (File(_joinPath(nested, 'ios-runtime.cjs')).existsSync() &&
        File(_joinPath(nested, 'worker.cjs')).existsSync()) {
      return configured;
    }
  }

  final String executable =
      executablePath ?? Platform.resolvedExecutable;
  final Directory executableDir = File(executable).absolute.parent;
  final String bundleRoot = _joinPath(
    _joinPath(executableDir.path, 'data'),
    'music_bridge',
  );
  if (_bridgeExists(bundleRoot)) {
    return bundleRoot;
  }

  final List<Directory> starts = <Directory>[
    executableDir,
    Directory(workingDirectory ?? Directory.current.path).absolute,
  ];
  final Set<String> visited = <String>{};
  for (final Directory start in starts) {
    Directory cursor = start;
    for (int depth = 0; depth < 10; depth++) {
      if (!visited.add(cursor.path)) {
        break;
      }
      final String resources = _joinPath(cursor.path, 'output/resources');
      if (_bridgeExists(resources)) {
        return resources;
      }
      if (_bridgeExists(cursor.path)) {
        return cursor.path;
      }
      final Directory parent = cursor.parent;
      if (parent.path == cursor.path) {
        break;
      }
      cursor = parent;
    }
  }
  return null;
}

String _xdgRoot(
  Map<String, String> environment,
  String variable,
  String homeSuffix,
) {
  final String xdg = environment[variable]?.trim() ?? '';
  if (xdg.isNotEmpty) {
    return xdg;
  }
  final String home = environment['HOME']?.trim() ?? '';
  if (home.isNotEmpty) {
    return _joinPath(home, homeSuffix);
  }
  return _joinPath(Directory.systemTemp.path, 'rhine-music');
}

String resolveLinuxDataRoot({Map<String, String>? environment}) =>
    _joinPath(
      _xdgRoot(
        environment ?? Platform.environment,
        'XDG_DATA_HOME',
        '.local/share',
      ),
      linuxApplicationId,
    );

String resolveLinuxCacheRoot({Map<String, String>? environment}) =>
    _joinPath(
      _xdgRoot(
        environment ?? Platform.environment,
        'XDG_CACHE_HOME',
        '.cache',
      ),
      linuxApplicationId,
    );

String resolveLinuxNodeExecutable({
  String? resourcesRoot,
  Map<String, String>? environment,
}) {
  final Map<String, String> env = environment ?? Platform.environment;
  final String configured = env['RHINE_NODE_EXECUTABLE']?.trim() ?? '';
  if (configured.isNotEmpty) {
    return configured;
  }
  if (resourcesRoot != null) {
    final String bundled = _joinPath(
      _joinPath(resourcesRoot, 'MusicBridge'),
      'node',
    );
    if (File(bundled).existsSync()) {
      return bundled;
    }
  }
  return 'node';
}

// [linux-node-host] LinuxNodeRuntimeHost
/// Owns the Node executable launched by [NodeRuntime]. The runtime itself
/// owns the loopback listener, token handshake, and line framing.
class LinuxNodeRuntimeHost implements NodeRuntimeHost {
  LinuxNodeRuntimeHost({
    required this.root,
    required this.nodeExecutable,
    this.environment = const <String, String>{},
  });

  final String root;
  final String nodeExecutable;
  final Map<String, String> environment;

  Process? _process;
  String _reason = '';
  bool _disposed = false;

  String get reason => _reason;

  @override
  Future<NodeRuntimeHostStatus> prepare() async {
    if (!_bridgeExists(root)) {
      _reason = '缺少 MusicBridge 运行时：$root';
      return NodeRuntimeHostStatus(
        prepared: false,
        root: root,
        reason: _reason,
      );
    }
    if (nodeExecutable.contains('/') && !File(nodeExecutable).existsSync()) {
      _reason = '找不到 Node 可执行文件：$nodeExecutable';
      return NodeRuntimeHostStatus(
        prepared: false,
        root: root,
        reason: _reason,
      );
    }
    try {
      final ProcessResult probe = await Process.run(
        nodeExecutable,
        const <String>['--version'],
        runInShell: false,
        environment: <String, String>{
          ...Platform.environment,
          ...environment,
        },
      ).timeout(const Duration(seconds: 3));
      if (probe.exitCode != 0) {
        _reason = 'Node 不可用（exit ${probe.exitCode}）';
        return NodeRuntimeHostStatus(
          prepared: false,
          root: root,
          reason: _reason,
        );
      }
    } on Object catch (error) {
      _reason = 'Node 不可用：$error';
      return NodeRuntimeHostStatus(
        prepared: false,
        root: root,
        reason: _reason,
      );
    }
    _reason = '';
    return NodeRuntimeHostStatus(prepared: true, root: root);
  }

  @override
  void startRuntime(NodeRuntimeStartSpec spec) {
    if (_disposed) {
      return;
    }
    final List<String> args =
        spec.argv.length > 1
            ? spec.argv.sublist(1)
            : const <String>[];
    unawaited(
      Process.start(
        nodeExecutable,
        args,
        workingDirectory: root,
        environment: <String, String>{
          ...Platform.environment,
          ...environment,
        },
        runInShell: false,
      ).then((Process process) {
        if (_disposed) {
          process.kill(ProcessSignal.sigterm);
          return;
        }
        _process = process;
        unawaited(process.stdout.drain<void>());
        unawaited(process.stderr.drain<void>());
      }).catchError((Object error) {
        _reason = 'Node 进程启动失败：$error';
      }),
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    final Process? process = _process;
    _process = null;
    if (process == null) {
      return;
    }
    process.kill(ProcessSignal.sigterm);
    try {
      await process.exitCode.timeout(const Duration(seconds: 2));
    } on Object {
      process.kill(ProcessSignal.sigkill);
    }
  }
}

// [linux-plugin-bridge] LinuxPluginBridgeBackend
/// Desktop equivalent of Android's PluginBridge.kt.
///
/// It uses the same `ios-runtime.cjs` token handshake and worker stdin/stdout
/// protocol, while keeping all request routing and credentials off disk.
class LinuxPluginBridgeBackend implements PluginBridgeBackend {
  LinuxPluginBridgeBackend({
    String? resourcesRoot,
    String? dataRoot,
    String? cacheRoot,
    String? nodeExecutable,
    Map<String, String>? environment,
    String? executablePath,
    String? workingDirectory,
    NodeRuntime? runtime,
    this.requestTimeout = linuxBridgeRequestTimeout,
  }) : _paths = LinuxBridgePaths(
         resourcesRoot: resourcesRoot,
         dataRoot: dataRoot,
         cacheRoot: cacheRoot,
         nodeExecutable: nodeExecutable,
         environment: environment,
         executablePath: executablePath,
         workingDirectory: workingDirectory,
       ),
       _runtime = runtime ?? NodeRuntime.instance;

  final LinuxBridgePaths _paths;
  final NodeRuntime _runtime;
  final Duration requestTimeout;

  final Map<int, Completer<Map<String, Object?>>> _pending =
      <int, Completer<Map<String, Object?>>>{};
  final List<int> _lineBuffer = <int>[];
  StreamSubscription<Map<String, Object?>>? _messages;
  String? _session;
  String _lastError = '';
  String _clientVersion = '';
  int _sequence = 1;
  Future<bool>? _starting;
  bool _disposed = false;

  @override
  Future<PluginBridgeStatus> status() async {
    final String? root = _paths.resourcesRoot;
    final File worker =
        root == null
            ? File('')
            : File(_joinPath(_joinPath(root, 'MusicBridge'), 'worker.cjs'));
    return PluginBridgeStatus(
      running:
          !_disposed &&
          _runtime.authenticated &&
          _runtime.isLive &&
          !_runtime.exited,
      session: _session ?? '',
      error: _lastError,
      resources: root ?? '',
      plugins: _paths.pluginRoot,
      worker: root != null && worker.existsSync(),
    );
  }

  @override
  Future<String> filesDir() async => _paths.dataRoot;

  @override
  Future<void> restart() async {
    if (_disposed) {
      return;
    }
    if (!await _ensureStarted()) {
      return;
    }
    _failPending('插件运行时已重载');
    _sendStart();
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
    if (_disposed) {
      return const PluginBridgeReply(error: '插件运行时已关闭');
    }
    if (!RegExp(r'^[a-z0-9-]{1,40}$').hasMatch(provider) ||
        operation.isEmpty) {
      return const PluginBridgeReply(error: '缺少 provider 或 operation');
    }
    if (!await _ensureStarted()) {
      return PluginBridgeReply(
        error: _lastError.isEmpty ? '插件运行时不可用' : _lastError,
      );
    }

    final String dataDir = _paths.dataDirForProvider(provider);
    final Map<String, String> expandedEnvironment = <String, String>{
      for (final MapEntry<String, String> entry in environment.entries)
        entry.key: entry.value.replaceAll(r'$dataDir', dataDir),
    };
    final int id = _sequence++;
    final Completer<Map<String, Object?>> completer =
        Completer<Map<String, Object?>>();
    _pending[id] = completer;
    final List<int> payload = utf8.encode(
      '${jsonEncode(<String, Object?>{
        'id': id,
        'route': '/native/$provider/$operation',
        'params': <String, Object?>{'args': args},
        'cookies': cookies,
        'env': expandedEnvironment,
      })}\n',
    );
    _runtime.send(<String, Object?>{
      'type': 'input',
      'session': _session ?? '',
      'data': base64Encode(payload),
    });

    final Map<String, Object?> reply;
    try {
      reply = await completer.future.timeout(requestTimeout);
    } on TimeoutException {
      _pending.remove(id);
      return PluginBridgeReply(
        error:
            _lastError.isEmpty
                ? '插件请求超时'
                : _lastError,
      );
    } on Object catch (error) {
      _pending.remove(id);
      return PluginBridgeReply(
        error: _lastError.isEmpty ? '$error' : _lastError,
      );
    }
    return _replyFromResponse(reply, responseSecretKeys);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _failPending('插件运行时已关闭');
    final StreamSubscription<Map<String, Object?>>? messages = _messages;
    _messages = null;
    await messages?.cancel();
    if (_session != null && _runtime.isLive) {
      _runtime.send(<String, Object?>{
        'type': 'stop',
        'session': _session,
      });
    }
    await _runtime.shutdown();
  }

  Future<bool> _ensureStarted() {
    if (_runtime.launched) {
      return Future<bool>.value(_runtime.isLive && !_runtime.exited);
    }
    final Future<bool>? running = _starting;
    if (running != null) {
      return running;
    }
    late final Future<bool> operation;
    operation = _start().whenComplete(() {
      if (identical(_starting, operation)) {
        _starting = null;
      }
    });
    _starting = operation;
    return operation;
  }

  Future<bool> _start() async {
    try {
      final String? root = _paths.resourcesRoot;
      if (root == null || !_bridgeExists(root)) {
        _lastError = '缺少 MusicBridge 运行时';
        return false;
      }
      _paths.ensureDirectories();
      try {
        _clientVersion = (await PackageInfo.fromPlatform()).version;
      } on Object {
        _clientVersion = '';
      }
      final LinuxNodeRuntimeHost host = LinuxNodeRuntimeHost(
        root: root,
        nodeExecutable: _paths.nodeExecutable,
        environment: <String, String>{
          'RHINE_USER_PLUGINS': _paths.pluginRoot,
          'RHINE_CLI_HOME': _paths.cliHome,
        },
      );
      final bool launched = await _runtime.launch(root, host);
      if (!launched || _disposed) {
        _lastError = host.reason.isEmpty ? 'Node 运行时启动失败' : host.reason;
        return false;
      }
      _messages = _runtime.messages.listen(_onRuntimeMessage);
      _sendStart();
      return true;
    } on Object catch (error) {
      _lastError = '插件运行时初始化失败：$error';
      return false;
    }
  }

  void _sendStart() {
    final String session =
        '${DateTime.now().microsecondsSinceEpoch}-${_sequence++}';
    _session = session;
    _lineBuffer.clear();
    _lastError = '';
    _runtime.send(<String, Object?>{
      'type': 'start',
      'session': session,
      'script': _paths.workerPath,
      'stderrLog': true,
      'env': <String, Object?>{
        'TMPDIR': _paths.nodeTemp,
        'RHINE_USER_PLUGINS': _paths.pluginRoot,
        'RHINE_DISABLED_PLUGINS': _readDisabledPlugins(),
        'RHINE_CLI_HOME': _paths.cliHome,
        'RHINE_PLATFORM': 'linux',
        'RHINE_QQ_DEVICE_STATE_PATH': _joinPath(
          _paths.dataRoot,
          'qq-device.json',
        ),
        'RHINE_KUGOU_DEVICE_STATE_PATH': _joinPath(
          _paths.dataRoot,
          'kugou-device.json',
        ),
        'RHINE_KUGOU_EDITION': 'standard',
        if (_clientVersion.isNotEmpty) 'RHINE_CLIENT_VERSION': _clientVersion,
      },
    });
  }

  String _readDisabledPlugins() {
    final File state = File(
      _joinPath(_paths.pluginRoot, 'plugins-state.json'),
    );
    if (!state.existsSync()) {
      return '';
    }
    try {
      final Object? decoded = jsonDecode(state.readAsStringSync());
      if (decoded is! Map || decoded['disabled'] is! List) {
        return '';
      }
      return <String>[
        for (final Object? item in decoded['disabled'] as List)
          if (item is String && item.isNotEmpty) item,
      ].join(',');
    } on Object {
      return '';
    }
  }

  void _onRuntimeMessage(Map<String, Object?> message) {
    if (_disposed) {
      return;
    }
    final Object? type = message['type'];
    if (type == 'runtime-error') {
      _lastError = '插件运行时不可用';
      _failPending(_lastError);
      return;
    }
    if (type == 'error') {
      if (message['session'] is String && message['session'] != _session) {
        return;
      }
      final String detail = '${message['detail'] ?? ''}';
      _lastError =
          detail.length > 200 ? detail.substring(0, 200) : detail;
      return;
    }
    if (type == 'finished') {
      if (message['session'] is String && message['session'] != _session) {
        return;
      }
      _lastError = '插件运行时已退出';
      _failPending(_lastError);
      return;
    }
    if (type != 'output' ||
        (message['session'] is String &&
            message['session'] != _session)) {
      return;
    }
    final Object? raw = message['data'];
    if (raw is! String) {
      return;
    }
    final Uint8List bytes;
    try {
      bytes = base64Decode(raw);
    } on Object {
      return;
    }
    _lineBuffer.addAll(bytes);
    while (true) {
      final int newline = _lineBuffer.indexOf(0x0a);
      if (newline < 0) {
        return;
      }
      final List<int> line = _lineBuffer.sublist(0, newline);
      _lineBuffer.removeRange(0, newline + 1);
      if (line.isEmpty) {
        continue;
      }
      try {
        final Object? decoded = jsonDecode(utf8.decode(line));
        if (decoded is! Map) {
          continue;
        }
        final Object? rawId = decoded['id'];
        if (rawId is! num) {
          continue;
        }
        final int id = rawId.toInt();
        final Completer<Map<String, Object?>>? pending = _pending.remove(id);
        pending?.complete(
          decoded.map(
            (Object? key, Object? value) =>
                MapEntry<String, Object?>('$key', value),
          ),
        );
      } on Object {
        // A malformed worker line is ignored; the request timeout remains the
        // failure boundary for its caller.
      }
    }
  }

  PluginBridgeReply _replyFromResponse(
    Map<String, Object?> reply,
    List<String> responseSecretKeys,
  ) {
    const Set<String> protocolFields = <String>{
      'id',
      'body',
      'cookies',
      '_epoch',
      '_credentialKey',
      '_metadataCacheHit',
      '_pluginLoadFailure',
    };
    final Object? rawBody = reply['body'];
    final Map<String, Object?> body =
        rawBody is Map
            ? rawBody.map(
              (Object? key, Object? value) =>
                  MapEntry<String, Object?>('$key', value),
            )
            : const <String, Object?>{};
    final int code =
        body['code'] is num ? (body['code']! as num).toInt() : 200;
    final List<String> cookies = <String>[
      if (reply['cookies'] is List)
        for (final Object? item in reply['cookies']! as List) '$item',
    ];
    final Map<String, Object?> secrets = <String, Object?>{
      for (final String key in responseSecretKeys)
        if (!protocolFields.contains(key) && reply.containsKey(key))
          key: reply[key],
    };
    if (code != 200) {
      final String message = '${body['message'] ?? body['errorKey'] ?? ''}';
      return PluginBridgeReply(
        error: message.isEmpty ? '插件返回 $code' : message,
        cookies: cookies,
        secrets: secrets,
      );
    }
    return PluginBridgeReply(
      value: body['value'],
      cookies: cookies,
      secrets: secrets,
    );
  }

  void _failPending(String message) {
    final List<Completer<Map<String, Object?>>> pending =
        List<Completer<Map<String, Object?>>>.of(_pending.values);
    _pending.clear();
    for (final Completer<Map<String, Object?>> completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(StateError(message));
      }
    }
  }
}
