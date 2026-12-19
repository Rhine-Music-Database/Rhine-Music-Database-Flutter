// [file] linux_full_mode.dart - 区块索引: [linux-full-mode-port]
import 'package:flutter/services.dart';

import '../core/mode/mode_store.dart';

const String linuxModeLaunchChannelName = 'rhine.music/launch';

// [linux-full-mode-port] LinuxFullModePort
/// Starts the original Qt desktop host for FullMode.
abstract interface class LinuxFullModePort {
  Future<void> launch();
}

/// Calls the GTK runner to spawn the bundled native Qt host.
class MethodChannelLinuxFullMode implements LinuxFullModePort {
  const MethodChannelLinuxFullMode([
    this.channel = const MethodChannel(linuxModeLaunchChannelName),
  ]);

  final MethodChannel channel;

  @override
  Future<void> launch() async {
    await channel.invokeMethod<void>('start', RhineMode.full.name);
  }
}
