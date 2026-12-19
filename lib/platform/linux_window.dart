// [file] linux_window.dart - 区块索引: [linux-window-port] [method-channel-linux-window]
import 'package:flutter/services.dart';

const String linuxWindowChannelName = 'rhine.music/window';

// [linux-window-port] LinuxWindowPort
/// Desktop window operations backed by the GTK runner.
abstract interface class LinuxWindowPort {
  Future<bool> isFullscreen();

  Future<bool> toggleFullscreen();

  Future<void> raiseWindow();
}

// [method-channel-linux-window] MethodChannelLinuxWindow
/// Calls the GTK window channel, degrading to a no-op outside the Linux runner.
class MethodChannelLinuxWindow implements LinuxWindowPort {
  MethodChannelLinuxWindow({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(linuxWindowChannelName);

  final MethodChannel _channel;

  @override
  Future<bool> isFullscreen() => _invokeBool('isFullscreen');

  @override
  Future<bool> toggleFullscreen() => _invokeBool('toggleFullscreen');

  @override
  Future<void> raiseWindow() async {
    try {
      await _channel.invokeMethod<void>('raise');
    } on MissingPluginException {
      // Non-Linux hosts do not install this channel.
    } on PlatformException {
      // Window activation is best-effort and must never block playback.
    }
  }

  Future<bool> _invokeBool(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
