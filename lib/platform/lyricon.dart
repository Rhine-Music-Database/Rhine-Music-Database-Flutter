import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'lyricon_platform_stub.dart'
    if (dart.library.io) 'dart:io'
    show Platform;
import 'lyrics_output.dart';
import 'media_session.dart' show mediaSessionMethodChannel;

const _receiptTimeout = Duration(seconds: 3);
const _maxTransportDocumentChars = 512 * 1024;
const _maxTransportMetadataChars = 2048;

// Never log exception messages or arguments: either can include song data.
void _warn(String operation, Object error) {
  debugPrint('RhineLyricon: $operation failed (${error.runtimeType})');
}

Future<bool> supportsLyriconPlatform() async {
  if (!Platform.isAndroid) return false;
  try {
    return await mediaSessionMethodChannel
            .invokeMethod<bool>('lyricon.isSupported')
            .timeout(_receiptTimeout) ??
        false;
  } on Object catch (error) {
    _warn('isSupported', error);
    return false;
  }
}

abstract interface class LyriconPort {
  /// Eligibility and receiver presence, not a claim that SystemUI is hooked.
  Future<bool> refreshEnvironment();
  Future<void> setEnabled(bool enabled);
  Future<void> setSong(Map<String, Object?>? song);
  Future<void> setPlayback({
    required bool playing,
    required int positionMs,
    required int seq,
  });
}

class MethodChannelLyricon implements LyriconPort {
  const MethodChannelLyricon([this._channel = mediaSessionMethodChannel]);

  final MethodChannel _channel;

  // The host returns true only for an accepted operation. A null/false or
  // malformed reply must not let us suppress the next valid snapshot.
  Future<void> _send(String method, Object? arguments) async {
    final ack = await _channel.invokeMethod<Object?>(
      'lyricon.$method',
      arguments,
    );
    if (ack is! bool || !ack) {
      throw PlatformException(code: 'lyricon_unavailable');
    }
  }

  @override
  Future<bool> refreshEnvironment() async {
    final reply = await _channel.invokeMethod<Object?>(
      'lyricon.refreshEnvironment',
    );
    return reply == true;
  }

  @override
  Future<void> setEnabled(bool enabled) => _send('setEnabled', enabled);

  @override
  Future<void> setSong(Map<String, Object?>? song) => _send('setSong', song);

  @override
  Future<void> setPlayback({
    required bool playing,
    required int positionMs,
    required int seq,
  }) => _send('setPlayback', <String, Object?>{
    'playing': playing,
    'positionMs': positionMs,
    'seq': seq,
  });
}

typedef LyriconTrack = ({String id, String title, String artist});
typedef _Song = ({
  LyriconTrack track,
  int duration,
  Map<String, Object?>? document,
  double offset,
});
typedef _Playback = ({bool playing, int position});

/// Thin LiteMode channel adapter feeding canonical v1 snapshots into Kotlin
/// LyriconHost's unified async worker pipeline.
///
/// Only one platform-channel call is in flight at a time (latest-wins). All
/// timeline projection, offset addition, grapheme truncation, throttling and
/// Binder retries belong to Kotlin LyriconPublisher.
class LyriconPublisher implements LyricsOutputSink {
  LyriconPublisher(this._port);

  final LyriconPort _port;
  bool _enabled = false;
  bool get enabled => _enabled;
  _Song? _song;
  _Playback? _playback;

  bool? _lastEnabled = false;
  _Song? _lastSong;
  bool _songUncertain = false;
  _Playback? _lastPlayback;
  int _seq = 0;
  bool _sending = false;
  Timer? _retry;
  int _failures = 0;

  Future<bool> refreshEnvironment() async {
    try {
      return await _port.refreshEnvironment().timeout(_receiptTimeout);
    } on Object catch (error) {
      _warn('refreshEnvironment', error);
      return false;
    }
  }

  void setEnabled(bool enabled) {
    if (_enabled == enabled) return;
    _enabled = enabled;
    _song = null;
    _playback = null;
    _wake();
  }

  @override
  void publish(LyricsOutputSnapshot snapshot) {
    if (!_enabled) return;
    sync(
      track: snapshot.hasTrack
          ? (
              id: snapshot.trackKey,
              title: snapshot.title,
              artist: snapshot.artist,
            )
          : null,
      document: snapshot.richDocument,
      offsetMs: snapshot.offsetMs,
      durationMs: snapshot.durationMs.toDouble(),
      positionMs: snapshot.positionMs.toDouble(),
      playing: snapshot.playing,
    );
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
    final duration = _ms(durationMs);
    final song = track == null
        ? null
        : (
            track: track,
            duration: duration,
            document: document,
            offset: offsetMs.isFinite ? offsetMs : 0.0,
          );
    final changed = _song != song;
    _song = song;
    _playback = song == null
        ? null
        : (playing: playing, position: _ms(positionMs, duration));
    if (changed) {
      _wake();
    } else if (_lastPlayback != _playback) {
      _schedule();
    }
  }

  void _wake() {
    _retry?.cancel();
    _retry = null;
    _failures = 0;
    _schedule();
  }

  void _schedule() {
    if (_sending || _retry != null) return;
    _sending = true;
    unawaited(_drain());
  }

  Future<void> _drain() async {
    try {
      while (true) {
        final enabled = _enabled;
        final song = _song;
        final playback = _playback;
        var operation = 'setEnabled';
        try {
          if (_lastEnabled != enabled) {
            await _port.setEnabled(enabled).timeout(_receiptTimeout);
            _lastEnabled = enabled;
            _lastSong = null;
            if (!enabled) _songUncertain = false;
            _lastPlayback = null;
            if (!enabled) _seq = 0;
          } else if (!enabled) {
            return;
          } else if (_songUncertain || song != _lastSong) {
            operation = 'setSong';
            await _port
                .setSong(
                  song == null
                      ? <String, Object?>{'clear': true, 'seq': ++_seq}
                      : _payload(song, ++_seq),
                )
                .timeout(_receiptTimeout);
            _lastSong = song;
            _songUncertain = false;
            _lastPlayback = null;
          } else if (playback != null && playback != _lastPlayback) {
            operation = 'setPlayback';
            await _port
                .setPlayback(
                  playing: playback.playing,
                  positionMs: playback.position,
                  seq: ++_seq,
                )
                .timeout(_receiptTimeout);
            _lastPlayback = playback;
            _failures = 0;
          } else {
            return;
          }
        } on Object catch (error) {
          if (_failures == 0) _warn(operation, error);
          // A lost receipt may hide a successful call. Force reconciliation
          // even when the user switched back to the previously accepted song.
          if (operation == 'setEnabled' ||
              (error is PlatformException &&
                  error.code == 'lyricon_unavailable')) {
            _lastEnabled = null;
          }
          if (operation == 'setSong') _songUncertain = true;
          _lastPlayback = null;
          if (enabled != _enabled || song != _song) continue;
          _failures++;
          if (_enabled || _failures == 1) {
            _retry = Timer(
              Duration(seconds: 1 << (_failures - 1).clamp(0, 5)),
              () {
                _retry = null;
                _schedule();
              },
            );
          }
          return;
        }
      }
    } finally {
      _sending = false;
    }
  }
}

const _maxMs = 0x7fffffff;

int _ms(double value, [int max = 0]) =>
    value.isFinite ? value.clamp(0, max > 0 ? max : _maxMs).round() : 0;

// Anti-OOM ceiling only; Kotlin LyriconPayload owns the 512-char grapheme-safe
// metadata truncation so combining marks and ZWJ clusters are never clipped early.
String _transportMetadata(String text) {
  if (text.length <= _maxTransportMetadataChars) return text;
  final last = text.codeUnitAt(_maxTransportMetadataChars - 1);
  final limit = last >= 0xd800 && last <= 0xdbff
      ? _maxTransportMetadataChars - 1
      : _maxTransportMetadataChars;
  return text.substring(0, limit);
}

Map<String, Object?> _payload(_Song song, int seq) => {
  'seq': seq,
  'id': _transportMetadata(song.track.id),
  'title': _transportMetadata(song.track.title),
  'artist': _transportMetadata(song.track.artist),
  'durationMs': song.duration,
  'offsetMs': song.offset,
  'document': _canonicalDocumentJson(song.document),
};

// Recursively ensure JSON-encodable primitives (Dart's jsonEncode rejects
// NaN/Infinity doubles). Does not impose Lyricon field/length/word rules;
// Kotlin LyriconDocument validates the LiteMode transport payload.
Object? _jsonSafe(Object? value, [int depth = 0]) {
  if (depth > 8 || value == null || value is bool || value is String) {
    return value;
  }
  if (value is num) return value.isFinite ? value : null;
  if (value is List) {
    return [for (final item in value) _jsonSafe(item, depth + 1)];
  }
  if (value is Map) {
    return <String, Object?>{
      for (final entry in value.entries)
        if (entry.key is String)
          entry.key as String: _jsonSafe(entry.value, depth + 1),
    };
  }
  return null;
}

Map<String, Object?>? _canonicalRow(Object? value) {
  if (value is! Map) return null;
  final row = <String, Object?>{};
  for (final key in const ['startMs', 'endMs', 'text']) {
    if (value.containsKey(key)) {
      row[key] = _jsonSafe(value[key], 2);
    }
  }
  if (value.containsKey('translation')) {
    final tr = _jsonSafe(value['translation'], 2);
    if (tr is! String || tr.length <= 4096) {
      row['translation'] = tr;
    }
  }
  if (value.containsKey('words')) {
    final words = _jsonSafe(value['words'], 2);
    if (words is! List || words.length <= 256) {
      final encoded = jsonEncode(words);
      if (encoded.length <= 16 * 1024) {
        row['words'] = words;
      }
    }
  }
  return row.isEmpty ? null : row;
}

// Serialize canonical v1 timing envelope without Lyricon-specific rules or
// offset mutation. Fast-path encodes directly when within transport budget.
String? _canonicalDocumentJson(Map<String, Object?>? document) {
  if (document == null || document['version'] != 1) return null;
  final timing = document['timing'];
  final lines = document['lines'];
  if (timing is! String ||
      (timing != 'line' && timing != 'word') ||
      lines is! List ||
      lines.isEmpty) {
    return null;
  }
  final header = <String, Object?>{
    'version': 1,
    'timing': timing,
    if (document.containsKey('offsetMs'))
      'offsetMs': _jsonSafe(document['offsetMs'], 1),
  };
  final rawEnvelope = <String, Object?>{...header, 'lines': lines};
  try {
    final full = jsonEncode(rawEnvelope);
    if (full.length <= _maxTransportDocumentChars) return full;
  } on JsonUnsupportedObjectError {
    // Fall through to per-row JSON-safe serialization (e.g. NaN/Infinity fields).
  }
  final prefix = jsonEncode(header);
  final json = StringBuffer(
    '${prefix.substring(0, prefix.length - 1)},"lines":[',
  );
  var first = true;
  for (final source in lines) {
    final row = _canonicalRow(source);
    if (row == null) continue;
    final encoded = jsonEncode(row);
    if (json.length + (first ? 0 : 1) + encoded.length + 2 >
        _maxTransportDocumentChars) {
      if (encoded.length > 16 * 1024) continue;
      break;
    }
    if (!first) json.write(',');
    json.write(encoded);
    first = false;
  }
  return first ? null : (json..write(']}')).toString();
}
