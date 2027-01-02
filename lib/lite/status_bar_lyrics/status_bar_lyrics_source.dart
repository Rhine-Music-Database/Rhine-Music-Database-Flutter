import 'dart:async';

import '../../basic/basic_models.dart' show BasicLyricLine;
import '../../platform/lyrics_output.dart';
import 'status_bar_lyrics_platform.dart';

/// 状态栏浮窗当前应显示的一行歌词（原文 + 可选翻译）。
class StatusBarLyricsDisplayLine {
  const StatusBarLyricsDisplayLine({
    required this.primary,
    required this.translation,
    required this.playing,
  });

  static const StatusBarLyricsDisplayLine empty = StatusBarLyricsDisplayLine(
    primary: '',
    translation: '',
    playing: false,
  );

  final String primary;
  final String translation;
  final bool playing;

  String get signature => '$primary\u0000$translation\u0000${playing ? 1 : 0}';
}

/// Project the canonical controller snapshot into the official line-only port.
/// Lyricon still receives the same snapshot with rich timing/document data.
StatusBarLyricsDisplayLine statusBarLyricsDisplayLine(
  LyricsOutputSnapshot snapshot,
) {
  final bool playing = snapshot.playing;
  if (snapshot.lyricsPreviewId.isNotEmpty ||
      !snapshot.hasTrack ||
      snapshot.lyrics.isEmpty) {
    return playing
        ? const StatusBarLyricsDisplayLine(
            primary: '',
            translation: '',
            playing: true,
          )
        : StatusBarLyricsDisplayLine.empty;
  }
  final int index =
      snapshot.lyricIndex >= 0 && snapshot.lyricIndex < snapshot.lyrics.length
      ? snapshot.lyricIndex
      : 0;
  final BasicLyricLine line = snapshot.lyrics[index];
  return StatusBarLyricsDisplayLine(
    primary: line.text.trim(),
    translation: line.translation.trim(),
    playing: playing,
  );
}

/// One in-flight platform call and at most one newer projection. Playback-only
/// ticks are suppressed here, not by the UI or the shared playback source.
final class StatusBarLyricsOutputDispatcher implements LyricsOutputSink {
  StatusBarLyricsOutputDispatcher(this._port);

  final StatusBarLyricsPort _port;
  StatusBarLyricsDisplayLine? _lastSent;
  StatusBarLyricsDisplayLine? _pending;
  Completer<void>? _sending;

  /// On resume, Android may have recreated the overlay or revoked permission.
  void replay(LyricsOutputSnapshot snapshot) {
    _lastSent = null;
    publish(snapshot);
  }

  @override
  void publish(LyricsOutputSnapshot snapshot) {
    final line = statusBarLyricsDisplayLine(snapshot);
    if (_sending == null && _sameLine(_lastSent, line)) return;
    unawaited(update(line));
  }

  bool _sameLine(StatusBarLyricsDisplayLine? a, StatusBarLyricsDisplayLine b) =>
      a != null &&
      a.playing == b.playing &&
      a.primary == b.primary &&
      a.translation == b.translation;

  Future<void> update(StatusBarLyricsDisplayLine line) {
    _pending = line;
    final active = _sending;
    if (active != null) return active.future;
    final done = _sending = Completer<void>();
    unawaited(_drain(done));
    return done.future;
  }

  Future<void> _drain(Completer<void> done) async {
    try {
      while (_pending != null) {
        final line = _pending!;
        _pending = null;
        if (_sameLine(_lastSent, line)) continue;
        try {
          await _port.updateLyrics(
            line.primary,
            line.translation,
            playing: line.playing,
          );
          _lastSent = line;
        } on Object {
          // The host may have applied the update before losing its receipt.
          // Allow the next event to reassert even a previously accepted line.
          _lastSent = null;
          if (_sameLine(_pending, line)) _pending = null;
        }
      }
    } finally {
      _sending = null;
      done.complete();
    }
  }
}
