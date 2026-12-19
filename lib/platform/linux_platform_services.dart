// [file] linux_platform_services.dart - 区块索引: [linux-settings-host] [linux-settings-port] [linux-media-session]
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/settings/basic_settings_port.dart';
import 'linux_mpris.dart';
import 'media_session.dart';

typedef LinuxPackageInfoLoader = Future<PackageInfo> Function();
typedef LinuxProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

// [linux-settings-host] LinuxBasicSettingsHostPort
/// Desktop implementation of the settings host capabilities that Android gets
/// from BasicSettingsChannel.kt.
class LinuxBasicSettingsHostPort implements BasicSettingsHostPort {
  const LinuxBasicSettingsHostPort({
    this.loadPackageInfo,
    this.runProcess,
    this.openTimeout = const Duration(seconds: 5),
  });

  final LinuxPackageInfoLoader? loadPackageInfo;
  final LinuxProcessRunner? runProcess;
  final Duration openTimeout;

  @override
  Future<BasicSettingsPackageInfo> packageInfo() async {
    try {
      final PackageInfo info = await (loadPackageInfo ??
          PackageInfo.fromPlatform)();
      return BasicSettingsPackageInfo(
        packageName: info.packageName,
        versionName: info.version,
        versionCode: int.tryParse(info.buildNumber) ?? 0,
        debuggable: kDebugMode,
      );
    } on Object {
      return BasicSettingsPackageInfo.unknown;
    }
  }

  static bool isOpenableUrl(String value) {
    final Uri? uri = Uri.tryParse(value.trim());
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.hasAuthority;
  }

  @override
  Future<bool> openUrl(String url) async {
    final String trimmed = url.trim();
    if (!isOpenableUrl(trimmed)) {
      return false;
    }
    try {
      final ProcessResult result =
          await (runProcess ?? _runXdgOpen)('xdg-open', <String>[trimmed]).timeout(
            openTimeout,
          );
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }
}

Future<ProcessResult> _runXdgOpen(
  String executable,
  List<String> arguments,
) => Process.run(executable, arguments, runInShell: false);

// [linux-settings-port] LinuxBasicSettingsPort
/// SharedPreferences persistence plus Linux package information and URL opening.
class LinuxBasicSettingsPort implements BasicSettingsPort {
  LinuxBasicSettingsPort({
    Future<SharedPreferences> Function()? preferences,
    BasicSettingsHostPort? host,
  }) : _delegate = SharedPreferencesBasicSettingsPort(
         preferences: preferences,
         host: host ?? const LinuxBasicSettingsHostPort(),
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

typedef LinuxMprisStarter =
    Future<LinuxMprisSession?> Function(
      void Function(String action) onAction,
      Future<void> Function()? onQuit,
    );

// [linux-media-session] LinuxMediaSessionPort
/// MPRIS-backed media controls plus the real application cache directory that
/// artwork caching depends on. A missing session bus degrades to no controls.
class LinuxMediaSessionPort implements MediaSessionPort {
  LinuxMediaSessionPort({
    Future<String?> Function()? cacheDirectory,
    this.onQuit,
    this.onRaise,
    this.startMpris,
  }) : _cacheDirectory = cacheDirectory ?? _defaultLinuxCacheDirectory;

  final Future<String?> Function() _cacheDirectory;
  final Future<void> Function()? onQuit;
  final Future<void> Function()? onRaise;
  final LinuxMprisStarter? startMpris;
  final StreamController<String> _actions =
      StreamController<String>.broadcast(sync: true);
  LinuxMprisSession? _mpris;
  MediaSessionState? _lastState;
  Future<bool>? _starting;
  bool _disposed = false;

  @override
  Stream<String> get actions => _actions.stream;

  @override
  Future<bool> ensureStarted() {
    if (_disposed) {
      return Future<bool>.value(false);
    }
    if (_mpris != null) {
      return Future<bool>.value(true);
    }
    final Future<bool>? pending = _starting;
    if (pending != null) {
      return pending;
    }
    late final Future<bool> operation;
    operation = _startMprisInternal().whenComplete(() {
      if (identical(_starting, operation)) {
        _starting = null;
      }
    });
    _starting = operation;
    return operation;
  }

  Future<bool> _startMprisInternal() async {
    try {
      void dispatchAction(String action) {
        if (action == 'raise') {
          final Future<void> Function()? raise = onRaise;
          if (raise != null) {
            unawaited(raise());
          }
          return;
        }
        _actions.add(action);
      }
      final LinuxMprisSession? session = await (startMpris ??
          _defaultStartMpris)(dispatchAction, onQuit);
      if (session == null || _disposed) {
        await session?.dispose();
        return false;
      }
      _mpris = session;
      final MediaSessionState? state = _lastState;
      if (state != null) {
        await session.update(state);
      }
      return true;
    } on Object {
      return false;
    }
  }

  static Future<LinuxMprisSession?> _defaultStartMpris(
    void Function(String action) onAction,
    Future<void> Function()? onQuit,
  ) async {
    final LinuxMprisService service = LinuxMprisService(
      onAction: onAction,
      onQuit: onQuit,
    );
    return await service.start() ? service : null;
  }

  @override
  Future<void> update(MediaSessionState state) async {
    if (_disposed) {
      return;
    }
    _lastState = state;
    try {
      await _mpris?.update(state);
    } on Object {
      // Keep the playback authority alive if the desktop shell disappears.
    }
  }

  @override
  Future<void> stop() async {
    _lastState = const MediaSessionState(
      playing: false,
      positionMs: 0,
      durationMs: 0,
    );
    try {
      await _mpris?.stop();
    } on Object {
      // No session bus means there is no desktop metadata to clear.
    }
  }

  @override
  Future<String?> cacheDirectory() async {
    try {
      return await _cacheDirectory();
    } on Object {
      return null;
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    final LinuxMprisSession? mpris = _mpris;
    _mpris = null;
    try {
      await mpris?.dispose();
    } on Object {
      // Best-effort cleanup during process shutdown.
    }
    if (!_actions.isClosed) {
      await _actions.close();
    }
  }
}

Future<String?> _defaultLinuxCacheDirectory() async {
  final Directory directory = await getApplicationCacheDirectory();
  await directory.create(recursive: true);
  return directory.path;
}

String _joinDesktopPath(String base, String leaf) {
  var normalized = base;
  while (normalized.length > 1 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  return normalized == '/' ? '/$leaf' : '$normalized/$leaf';
}

String _safeGalleryName(String name, String mime) {
  String base = name.replaceAll('\\', '/').split('/').last.trim();
  base = base.replaceAll(RegExp(r'[\x00-\x1f/]'), '_');
  if (base.isEmpty || base == '.' || base == '..') {
    base = 'cover';
  }
  if (!base.contains('.')) {
    final String extension =
        mime == 'image/png'
            ? '.png'
            : mime == 'image/webp'
            ? '.webp'
            : '.jpg';
    base += extension;
  }
  return base;
}

Future<String?> _defaultLinuxPicturesDirectory() async {
  try {
    final ProcessResult result = await Process.run(
      'xdg-user-dir',
      const <String>['PICTURES'],
      runInShell: false,
    ).timeout(const Duration(seconds: 2));
    final String path = '${result.stdout}'.trim();
    if (result.exitCode == 0 && path.isNotEmpty && path != '/') {
      return path;
    }
  } on Object {
    // Fall back to the XDG default below.
  }
  final String home = Platform.environment['HOME']?.trim() ?? '';
  return home.isEmpty ? null : _joinDesktopPath(home, 'Pictures');
}

Future<String?> saveLinuxGalleryImage({
  required Uint8List bytes,
  required String name,
  required String mime,
  Future<String?> Function()? picturesDirectory,
}) async {
  if (bytes.isEmpty) {
    return '图片内容为空';
  }
  final String? base = await (picturesDirectory ??
      _defaultLinuxPicturesDirectory)();
  if (base == null || base.isEmpty) {
    return '无法确定图片目录';
  }
  final Directory directory = Directory(
    _joinDesktopPath(base, 'RHINE Music'),
  );
  try {
    await directory.create(recursive: true);
    final String safe = _safeGalleryName(name, mime);
    final int dot = safe.lastIndexOf('.');
    final String stem = dot > 0 ? safe.substring(0, dot) : safe;
    final String extension = dot > 0 ? safe.substring(dot) : '';
    File target = File(_joinDesktopPath(directory.path, safe));
    int suffix = 2;
    while (await target.exists()) {
      target = File(
        _joinDesktopPath(
          directory.path,
          '$stem (${suffix++})$extension',
        ),
      );
    }
    final File temporary = File(
      _joinDesktopPath(
        directory.path,
        '.$stem.rhine-tmp-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(target.path);
    } finally {
      if (await temporary.exists()) {
        await temporary.delete();
      }
    }
    return null;
  } on Object catch (error) {
    return '写入失败：$error';
  }
}
