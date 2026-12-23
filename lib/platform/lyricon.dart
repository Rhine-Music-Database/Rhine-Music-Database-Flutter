import 'dart:async';

import 'package:flutter/services.dart';

import 'lyricon_platform_stub.dart'
    if (dart.library.io) 'dart:io'
    show Platform;

bool get supportsLyriconPlatform => Platform.isAndroid;

abstract interface class LyriconPort {
  Future<void> setEnabled(bool enabled);
  Future<void> setSong(Map<String, Object?>? song);
  Future<void> setPlayback({required bool playing, required int positionMs});
}

class MethodChannelLyricon implements LyriconPort {
  const MethodChannelLyricon([
    this._channel = const MethodChannel('rhine.music.database/lyricon'),
  ]);

  final MethodChannel _channel;

  @override
  Future<void> setEnabled(bool enabled) =>
      _channel.invokeMethod<void>('setEnabled', enabled);

  @override
  Future<void> setSong(Map<String, Object?>? song) =>
      _channel.invokeMethod<void>('setSong', song);

  @override
  Future<void> setPlayback({required bool playing, required int positionMs}) =>
      _channel.invokeMethod<void>('setPlayback', <String, Object?>{
        'playing': playing,
        'positionMs': positionMs,
      });
}

typedef LyriconTrack = ({String id, String title, String artist});

/// One-way sidecar. Lyrics are mapped only when their document/offset changes;
/// normal position samples never resend the timeline or affect audio.
class LyriconPublisher {
  LyriconPublisher(this._port);

  final LyriconPort _port;
  bool _enabled = false;
  bool get enabled => _enabled;
  ({
    LyriconTrack track,
    int duration,
    Map<String, Object?>? document,
    double offset,
  })?
  _lastSong;
  ({bool playing, int position})? _lastPlayback;

  void setEnabled(bool enabled) {
    if (_enabled == enabled) return;
    _enabled = enabled;
    _lastSong = null;
    _lastPlayback = null;
    _send(() => _port.setEnabled(enabled));
  }

  void sync({
    required LyriconTrack? track,
    Map<String, Object?>? document,
    double offsetMs = 0,
    double durationMs = 0,
    double positionMs = 0,
    bool playing = false,
  }) {
    if (!_enabled) return;
    if (track == null) {
      if (_lastSong != null) {
        _lastSong = null;
        _lastPlayback = null;
        _send(() => _port.setSong(null));
      }
      return;
    }
    final duration = _ms(durationMs);
    final song = (
      track: track,
      duration: duration,
      document: document,
      offset: offsetMs,
    );
    if (song != _lastSong) {
      _lastSong = song;
      _lastPlayback = null;
      final payload = <String, Object?>{
        'id': track.id,
        'title': track.title,
        'artist': track.artist,
        'durationMs': duration,
        'lines': lyriconLines(
          document,
          durationMs: duration,
          offsetMs: offsetMs,
        ),
      };
      _send(() => _port.setSong(payload));
    }
    final playback = (playing: playing, position: _ms(positionMs, duration));
    if (playback != _lastPlayback) {
      _lastPlayback = playback;
      _send(
        () =>
            _port.setPlayback(playing: playing, positionMs: playback.position),
      );
    }
  }

  // Built-in MethodChannel delivers FIFO. Do not await IPC from the audio path.
  void _send(Future<void> Function() send) {
    unawaited(Future<void>.sync(send).catchError((Object _) {}));
  }
}

// Bound collection and string size before crossing the platform channel.
const _lineLimit = 5000;
const _wordLimit = 256;
const _textLimit = 2048;
const _textBudget = 65536;
const _wordBudget = 4000;
const _maxMs = 0x7fffffff;

int _ms(double value, [int max = 0]) =>
    value.isFinite ? value.clamp(0, max > 0 ? max : _maxMs).round() : 0;

double? _number(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : null;

typedef _TimedText = ({
  double start,
  double? end,
  String text,
  Map<Object?, Object?> row,
});

List<_TimedText> _timedRows(Object? raw, int limit) {
  if (raw is! List<Object?>) return const [];
  final rows = <_TimedText>[];
  for (final row in raw.take(limit)) {
    if (row is! Map<Object?, Object?>) continue;
    final start = _number(row['startMs']);
    final text = row['text'];
    if (start == null || text is! String || text.length > _textLimit) continue;
    final end = _number(row['endMs']);
    rows.add((
      start: start,
      end: end != null && end > start ? end : null,
      text: text,
      row: row,
    ));
  }
  // On equal stamps Rhine highlights the last source line.
  final byStart = {for (final row in rows) row.start: row};
  return byStart.values.toList()..sort((a, b) => a.start.compareTo(b.start));
}

/// Project a v1 timeline onto the unshifted playback clock. Plain text is
/// intentionally not assigned invented timestamps. For the last synced line,
/// use the song's end or a short hold when the duration is not yet known.
List<Map<String, Object?>> lyriconLines(
  Map<String, Object?>? document, {
  required int durationMs,
  required double offsetMs,
}) {
  if (document == null ||
      document['version'] != 1 ||
      (document['timing'] != 'line' && document['timing'] != 'word')) {
    return const [];
  }
  final documentOffset = _number(document['offsetMs']) ?? 0;
  final offset = documentOffset + (offsetMs.isFinite ? offsetMs : 0);
  if (!offset.isFinite) return const [];
  final rows = _timedRows(document['lines'], _lineLimit);
  final lines = <Map<String, Object?>>[];
  var remainingText = _textBudget;
  var remainingWords = _wordBudget;
  for (var i = 0; i < rows.length; i++) {
    final line = rows[i];
    final next = i + 1 < rows.length ? rows[i + 1].start : null;
    final boundary =
        next ?? (durationMs > 0 ? durationMs + offset : line.start + 4000);
    final begin = _ms(line.start - offset, durationMs);
    if (boundary <= line.start) continue;
    final rawEnd = line.end?.clamp(line.start, boundary).toDouble() ?? boundary;
    final end = _ms(rawEnd - offset, durationMs);
    if (end <= begin) continue;
    final translation = line.row['translation'];
    final translated = translation is String && translation.length <= _textLimit
        ? translation
        : '';
    remainingText -= line.text.length + translated.length;
    if (remainingText < 0) break;
    final words = <Map<String, Object?>>[];
    if (document['timing'] == 'word' && remainingWords > 0) {
      final tokens = _timedRows(line.row['words'], _wordLimit);
      for (var j = 0; j < tokens.length; j++) {
        final word = tokens[j];
        final wordBegin = _ms(word.start - offset).clamp(begin, end).toInt();
        final nextWord = j + 1 < tokens.length
            ? tokens[j + 1].start - offset
            : end.toDouble();
        final wordEnd = _ms(word.end != null ? word.end! - offset : nextWord)
            .clamp(begin, end)
            .toInt();
        if (wordEnd <= wordBegin || word.text.isEmpty) continue;
        if (remainingWords == 0 || word.text.length > remainingText) {
          words.clear();
          break;
        }
        remainingWords--;
        remainingText -= word.text.length;
        words.add({'beginMs': wordBegin, 'endMs': wordEnd, 'text': word.text});
      }
    }
    lines.add({
      'beginMs': begin,
      'endMs': end,
      'text': line.text,
      if (translated.isNotEmpty) 'translation': translated,
      if (words.isNotEmpty) 'words': words,
    });
  }
  return lines;
}
