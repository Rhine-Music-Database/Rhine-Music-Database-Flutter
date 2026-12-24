import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'lyricon_platform_stub.dart'
    if (dart.library.io) 'dart:io'
    show Platform;
import 'media_session.dart' show mediaSessionMethodChannel;

const _receiptTimeout = Duration(seconds: 3);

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
  Future<void> setEnabled(bool enabled);
  Future<void> setSong(Map<String, Object?>? song);
  Future<void> setPlayback({required bool playing, required int positionMs});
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
  Future<void> setEnabled(bool enabled) => _send('setEnabled', enabled);

  @override
  Future<void> setSong(Map<String, Object?>? song) => _send('setSong', song);

  @override
  Future<void> setPlayback({required bool playing, required int positionMs}) =>
      _send('setPlayback', <String, Object?>{
        'playing': playing,
        'positionMs': positionMs,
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

/// Only one channel call in flight. Keep the latest desired state, not a queue
/// of samples. A receipt means Android accepted the update, not that the
/// remote subscriber has rendered it. Binder retries belong to the native side.
class LyriconPublisher {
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
  bool _sending = false;
  Timer? _retry;
  int _failures = 0;

  void setEnabled(bool enabled) {
    if (_enabled == enabled) return;
    _enabled = enabled;
    _song = null;
    _playback = null;
    _wake();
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
          } else if (!enabled) {
            return;
          } else if (_songUncertain || song != _lastSong) {
            operation = 'setSong';
            await _port
                .setSong(song == null ? null : _payload(song))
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

// Bound before platform encoding as well as on the native side. Never
// slice between a UTF-16 surrogate pair.
String _metadata(String text) {
  if (text.length <= 512) return text;
  final last = text.codeUnitAt(511);
  return text.substring(0, last >= 0xd800 && last <= 0xdbff ? 511 : 512);
}

Map<String, Object?> _payload(_Song song) => {
  'id': _metadata(song.track.id),
  'title': _metadata(song.track.title),
  'artist': _metadata(song.track.artist),
  'durationMs': song.duration,
  'document': _documentJson(song.document, song.offset),
};

Map<String, Object?>? _timedText(Object? value, int maxChars) {
  if (value is! Map) return null;
  final text = value['text'];
  final start = value['startMs'];
  final end = value['endMs'];
  if (start is! num ||
      !start.isFinite ||
      start < 0 ||
      start > _maxMs ||
      (end != null &&
          (end is! num || !end.isFinite || end <= start || end > _maxMs)) ||
      text is! String ||
      text.length > maxChars) {
    return null;
  }
  return {
    'startMs': start,
    if (end is num && end.isFinite) 'endMs': end,
    'text': text,
  };
}

// Match AndroidLyricon.cpp: send complete source rows up to the same UTF-16
// budget. Omit plainText and unrelated fields. Kotlin owns all timeline,
// translation, word and Binder limits for both modes.
String? _documentJson(Map<String, Object?>? document, double offsetMs) {
  if (document == null || document['version'] != 1) return null;
  final timing = document['timing'];
  final lines = document['lines'];
  if (timing is! String ||
      (timing != 'line' && timing != 'word') ||
      lines is! List) {
    return null;
  }
  final base = document['offsetMs'];
  final offset = (base is num ? base.toDouble() : 0.0) + offsetMs;
  if (!offset.isFinite) return null;
  final json = StringBuffer(
    '{"version":1,"timing":"$timing","offsetMs":$offset,"lines":[',
  );
  var first = true;
  for (final source in lines.take(5000)) {
    if (source is! Map) continue;
    final row = _timedText(source, 512);
    if (row == null) continue;
    final translation = source['translation'];
    if (translation is String &&
        translation.isNotEmpty &&
        translation.length <= 512) {
      row['translation'] = translation;
    }
    final tokens = source['words'];
    if (timing == 'word' &&
        tokens is List &&
        tokens.isNotEmpty &&
        tokens.length <= 96) {
      final words = [for (final token in tokens) ?_timedText(token, 128)];
      if (words.length == tokens.length) row['words'] = words;
    }
    final encoded = jsonEncode(row);
    if (json.length + (first ? 0 : 1) + encoded.length + 2 > 512 * 1024) break;
    if (!first) json.write(',');
    json.write(encoded);
    first = false;
  }
  return (json..write(']}')).toString();
}
