// [file] mode_store.dart - 区块索引: [rhine-mode]
import 'package:flutter/services.dart';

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
