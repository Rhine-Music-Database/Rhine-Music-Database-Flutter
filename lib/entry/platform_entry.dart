// [file] platform_entry.dart - 区块索引: [platform-entry-app] [linux-mode-host]
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/mode/mode_store.dart';
import '../lite/app/lite_app.dart';
import '../platform/gallery.dart';
import '../platform/linux_full_mode.dart';
import '../platform/linux_mode_store.dart';
import '../platform/linux_platform_services.dart';
import '../platform/linux_plugin_bridge.dart';
import '../platform/linux_video_player.dart';
import '../platform/linux_window.dart';
import '../platform/ohos_platform_services.dart';
import '../provider/plugin_bridge.dart';
import 'entry_app.dart';

typedef RhineModeAppBuilder = Widget Function(ModeStore store);

const String linuxModeDescription =
    '驻派模式使用原生 Qt 桌面界面与 3D 场景。\n'
    '行动模式使用与 Android 一致的 Flutter 独立音频链路。';

// [platform-entry-app] PlatformEntryApp
/// Chooses the launch surface by target platform.
///
/// Android keeps the native Activity handoff in [EntryApp]. Linux keeps Lite in
/// Flutter and hands Full to the native Qt desktop host.
class PlatformEntryApp extends StatelessWidget {
  const PlatformEntryApp({
    super.key,
    this.linuxStore,
    this.liteBuilder,
    this.fullModePort,
    this.windowPort,
    this.exitApplication,
  });

  final ModeStore? linuxStore;
  final RhineModeAppBuilder? liteBuilder;
  final LinuxFullModePort? fullModePort;
  final LinuxWindowPort? windowPort;
  final Future<void> Function()? exitApplication;

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb && defaultTargetPlatform.name == 'ohos') {
      return OhosModeHost(
        store: linuxStore ?? const OhosModeStore(),
        liteBuilder: liteBuilder,
        fullModePort: fullModePort,
        windowPort: windowPort,
        exitApplication: exitApplication,
      );
    }
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.linux) {
      return const EntryApp();
    }
    return LinuxModeHost(
      store: linuxStore ?? LinuxModeStore(),
      liteBuilder: liteBuilder,
      fullModePort: fullModePort,
      windowPort: windowPort,
      exitApplication: exitApplication,
    );
  }
}

/// HarmonyOS keeps the Flutter engine for the mode picker and LiteMode, while
/// FullMode hands off to the in-process Qt OHOS host through the ArkTS side.
class OhosModeHost extends StatefulWidget {
  const OhosModeHost({
    super.key,
    required this.store,
    this.liteBuilder,
    this.fullModePort,
    this.windowPort,
    this.exitApplication,
  });

  final ModeStore store;
  final RhineModeAppBuilder? liteBuilder;
  final LinuxFullModePort? fullModePort;
  final LinuxWindowPort? windowPort;
  final Future<void> Function()? exitApplication;

  @override
  State<OhosModeHost> createState() => _OhosModeHostState();
}

class _OhosModeHostState extends State<OhosModeHost> {
  RhineMode? _mode;
  late final ModeLauncher _launcher = _OhosModeLauncher(
    onStart: _start,
    onExit: widget.exitApplication ?? _exitApplication,
  );
  late final OhosBasicSettingsPort _settingsPort = OhosBasicSettingsPort();
  late final OhosMediaSessionPort _mediaSessionPort = OhosMediaSessionPort();
  PluginBridgeClient? _pluginBridge;

  PluginBridgeClient _ensurePluginBridge() =>
      _pluginBridge ??= PluginBridgeClient();

  Future<void> _start(RhineMode mode) async {
    await widget.store.write(mode);
    if (!mounted) return;
    if (mode == RhineMode.full) {
      if (widget.fullModePort != null) {
        await widget.fullModePort!.launch();
      } else {
        await const OhosFullModeLauncher().launch();
      }
      return;
    }
    setState(() => _mode = RhineMode.lite);
  }

  static Future<void> _exitApplication() async {
    await ServicesBinding.instance.exitApplication(ui.AppExitType.required);
  }

  @override
  Widget build(BuildContext context) {
    final RhineMode? mode = _mode;
    if (mode == null) {
      return EntryApp(
        store: widget.store,
        launcher: _launcher,
        modeDescription:
            '驻派模式使用 Qt HarmonyOS 原生界面与 3D 场景。\n'
            '行动模式使用 Flutter 独立界面与 HarmonyOS 音频链路。',
      );
    }
    return widget.liteBuilder?.call(widget.store) ??
        LiteApp(
          modeStore: widget.store,
          settingsPort: _settingsPort,
          mediaSessionPort: _mediaSessionPort,
          pluginBridge: _ensurePluginBridge(),
          pluginRootResolver: resolveOhosPluginRoot,
        );
  }

  @override
  void dispose() {
    final PluginBridgeClient? bridge = _pluginBridge;
    if (bridge != null) unawaited(bridge.dispose());
    super.dispose();
  }
}

class _OhosModeLauncher implements ModeLauncher {
  const _OhosModeLauncher({required this.onStart, required this.onExit});

  final Future<void> Function(RhineMode mode) onStart;
  final Future<void> Function() onExit;

  @override
  Future<void> start(RhineMode mode) => onStart(mode);

  @override
  Future<void> exit() => onExit();
}

// [linux-mode-host] LinuxModeHost
/// Runs Lite in Flutter and hands Full to the native Qt executable.
class LinuxModeHost extends StatefulWidget {
  const LinuxModeHost({
    super.key,
    required this.store,
    this.liteBuilder,
    this.fullModePort,
    this.windowPort,
    this.exitApplication,
  });

  final ModeStore store;
  final RhineModeAppBuilder? liteBuilder;
  final LinuxFullModePort? fullModePort;
  final LinuxWindowPort? windowPort;
  final Future<void> Function()? exitApplication;

  @override
  State<LinuxModeHost> createState() => _LinuxModeHostState();
}

class _LinuxModeHostState extends State<LinuxModeHost> {
  RhineMode? _mode;
  late final LinuxFullModePort _fullModePort =
      widget.fullModePort ?? const MethodChannelLinuxFullMode();
  late final ModeLauncher _launcher = _LinuxModeLauncher(
    onStart: _start,
    onExit: widget.exitApplication ?? _exitApplication,
  );
  late final LinuxBasicSettingsPort _settingsPort = LinuxBasicSettingsPort();
  late final LinuxWindowPort _windowPort =
      widget.windowPort ?? MethodChannelLinuxWindow();
  late final LinuxMediaSessionPort _mediaSessionPort = LinuxMediaSessionPort(
    onQuit: _exitApplication,
    onRaise: _windowPort.raiseWindow,
  );
  PluginBridgeClient? _pluginBridge;

  @override
  void initState() {
    super.initState();
    LinuxVideoPlayerPlatform.registerWith();
  }

  PluginBridgeClient _ensurePluginBridge() =>
      _pluginBridge ??= PluginBridgeClient(backend: LinuxPluginBridgeBackend());

  Future<void> _start(RhineMode mode) async {
    await widget.store.write(mode);
    if (!mounted) {
      return;
    }
    if (mode == RhineMode.full) {
      await _fullModePort.launch();
      await (widget.exitApplication ?? _exitApplication)();
      return;
    }
    setState(() => _mode = RhineMode.lite);
  }

  static Future<void> _exitApplication() async {
    await ServicesBinding.instance.exitApplication(ui.AppExitType.required);
  }

  @override
  Widget build(BuildContext context) {
    final RhineMode? mode = _mode;
    if (mode == null) {
      return EntryApp(
        store: widget.store,
        launcher: _launcher,
        modeDescription: linuxModeDescription,
      );
    }
    return widget.liteBuilder?.call(widget.store) ??
        LiteApp(
          modeStore: widget.store,
          settingsPort: _settingsPort,
          mediaSessionPort: _mediaSessionPort,
          pluginBridge: _ensurePluginBridge(),
          gallery: const GalleryPort(saver: saveLinuxGalleryImage),
        );
  }

  @override
  void dispose() {
    final PluginBridgeClient? bridge = _pluginBridge;
    if (bridge != null) {
      unawaited(bridge.dispose());
    }
    super.dispose();
  }
}

class _LinuxModeLauncher implements ModeLauncher {
  const _LinuxModeLauncher({required this.onStart, required this.onExit});

  final Future<void> Function(RhineMode mode) onStart;
  final Future<void> Function() onExit;

  @override
  Future<void> start(RhineMode mode) => onStart(mode);

  @override
  Future<void> exit() => onExit();
}
