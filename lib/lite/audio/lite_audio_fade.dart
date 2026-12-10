// [file] lite_audio_fade.dart - 区块索引: [lite-audio-fade]
library;

import 'dart:async';

// [lite-audio-fade] LiteAudioFade
/// Manual-only pause/resume fades. Track starts and skips bypass this class.
class LiteAudioFade {
  const LiteAudioFade._();

  static Future<void> pause({
    required int durationMs,
    required double baseVolume,
    required Future<void> Function(double fraction) setVolume,
    required Future<void> Function() pause,
  }) async {
    await _ramp(
      durationMs: durationMs,
      from: baseVolume,
      to: 0,
      setVolume: setVolume,
    );
    await pause();
    await setVolume(baseVolume);
  }

  static Future<void> resume({
    required int durationMs,
    required double baseVolume,
    required Future<void> Function() play,
    required Future<void> Function(double fraction) setVolume,
  }) async {
    if (durationMs <= 0) {
      await play();
      await setVolume(baseVolume);
      return;
    }
    await setVolume(0);
    await play();
    await _ramp(
      durationMs: durationMs,
      from: 0,
      to: baseVolume,
      setVolume: setVolume,
    );
  }

  /// Reserved for track-tail/head overlap. Not used by current playback.
  static Future<void> fadeTrack({
    required Future<void> Function(double fraction) setVolume,
    required int durationMs,
    required double baseVolume,
  }) {
    return _ramp(
      durationMs: durationMs,
      from: baseVolume,
      to: 0,
      setVolume: setVolume,
    );
  }

  static Future<void> _ramp({
    required int durationMs,
    required double from,
    required double to,
    required Future<void> Function(double fraction) setVolume,
  }) async {
    if (durationMs <= 0) {
      await setVolume(to);
      return;
    }
    final int steps = (durationMs / 20).ceil().clamp(1, 50);
    for (var step = 1; step <= steps; ++step) {
      final double fraction = from + (to - from) * step / steps;
      await setVolume(fraction);
      if (step != steps) {
        await Future<void>.delayed(Duration(milliseconds: durationMs ~/ steps));
      }
    }
  }
}
