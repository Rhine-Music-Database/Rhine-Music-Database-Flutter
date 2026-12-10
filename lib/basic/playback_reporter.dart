import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;

import 'platform_playback.dart';
import '../provider/provider_gateway.dart';

/// LiteMode 播放生命周期上报器。
///
/// 时长只按 BasicAudioState 的真实播放状态累计；暂停、缓冲、切歌和系统唤醒
/// 不会被当成听歌时间。网络失败只影响上报，不影响播放器。
class BasicPlaybackReporter {
  BasicPlaybackReporter({
    this.startDelayMs = 3000,
    this.progressIntervalMs = 30000,
  });

  final int startDelayMs;
  final int progressIntervalMs;
  bool get canReport => _canReport;
  int get playedMs => _playedMs;
  ProviderGateway? _gateway;
  String _providerId = '';
  Map<String, Object?> _track = const <String, Object?>{};
  String _playId = '';
  String _sessionId = '';
  String _mode = 'all';
  bool _started = false;
  bool _finished = false;
  bool _wasPlaying = false;
  int _playedMs = 0;
  int _sinceProgressMs = 0;
  double _lastNowSeconds = -1;
  int _startedAtMs = 0;
  double _lastPositionMs = 0;
  double _lastDurationMs = 0;

  void attach(ProviderGateway? gateway, String providerId) {
    if (identical(gateway, _gateway) && providerId == _providerId) return;
    finish(reason: 'provider-switched');
    _gateway = gateway;
    _providerId = providerId;
    _sessionId = '';
    debugPrint(
      '[playback-report] attached provider=$providerId '
      'enabled=${_canReport}',
    );
  }

  void tick({
    required Map<String, Object?> track,
    required BasicAudioState audio,
    required double nowSeconds,
    required String mode,
    bool trial = false,
  }) {
    final String id = '${track['id'] ?? ''}'.trim();
    if (id.isEmpty || trial || _gateway == null) {
      finish(reason: 'stopped');
      _lastNowSeconds = nowSeconds;
      return;
    }
    final double now = nowSeconds.isFinite ? nowSeconds : 0;
    if (_track.isNotEmpty && '${_track['id'] ?? ''}' != id) {
      finish(reason: 'switched');
    }
    if (_track.isEmpty) {
      _track = Map<String, Object?>.of(track);
      _track['provider'] = _providerId;
      _track['kind'] = 'song';
      _playId = _newId();
      _finished = false;
      _started = false;
      _wasPlaying = false;
      _playedMs = 0;
      _sinceProgressMs = 0;
      _startedAtMs = 0;
      _lastPositionMs = 0;
      _lastDurationMs = 0;
      _lastNowSeconds = now;
    } else {
      _track = Map<String, Object?>.of(track);
      _track['provider'] = _providerId;
      _track['kind'] = 'song';
    }
    _mode = mode.isEmpty ? 'all' : mode;
    final int deltaMs = _lastNowSeconds < 0
        ? 0
        : math.min(2000, math.max(0, ((now - _lastNowSeconds) * 1000).round()));
    _lastNowSeconds = now;
    if (audio.positionMs >= 0) _lastPositionMs = audio.positionMs;
    if (audio.durationMs > 0) _lastDurationMs = audio.durationMs;
    final bool playing = audio.playing && !audio.buffering && !audio.hasError;
    if (playing) {
      _playedMs += deltaMs;
      _sinceProgressMs += deltaMs;
      _startedAtMs = _startedAtMs == 0
          ? DateTime.now().millisecondsSinceEpoch - deltaMs
          : _startedAtMs;
    }
    if (!_started && playing && _playedMs >= startDelayMs && _canReport) {
      _started = true;
      _sinceProgressMs = 0;
      _send('start', playing: true);
    } else if (_started && _canReport) {
      if (_wasPlaying != playing) {
        _send('state', playing: playing);
      } else if (playing && _sinceProgressMs >= progressIntervalMs) {
        _sinceProgressMs = 0;
        _send('progress', playing: true);
      }
    }
    _wasPlaying = playing;
    if (audio.completed) finish(reason: 'ended');
  }

  void finish({required String reason}) {
    if (_track.isEmpty) return;
    if (!_finished && _canReport && (_started || _playedMs >= 3000)) {
      _finished = true;
      _send('finish', playing: false, reason: reason);
    }
    _track = const <String, Object?>{};
    _playId = '';
    _started = false;
    _wasPlaying = false;
    _playedMs = 0;
    _sinceProgressMs = 0;
    _startedAtMs = 0;
    _lastPositionMs = 0;
    _lastDurationMs = 0;
  }

  bool get _canReport =>
      _gateway != null &&
      _providerId.isNotEmpty &&
      _providerId != 'local' &&
      _gateway!.providerId == _providerId &&
      _gateway!.operation('playbackReport', fallback: false);

  void _send(String event, {required bool playing, String? reason}) {
    final ProviderGateway? gateway = _gateway;
    if (gateway == null || !_canReport) return;
    final String providerId = _providerId;
    final int totalMs = _lastDurationMs > 0
        ? _lastDurationMs.round()
        : (_track['duration'] is num ? (_track['duration'] as num).round() : 0);
    final int totalSeconds = totalMs > 0
        ? math.max(1, (totalMs / 1000).round())
        : 0;
    final int playedSeconds = totalSeconds > 0
        ? math.min(totalSeconds, _playedMs ~/ 1000)
        : _playedMs ~/ 1000;
    final int progressSeconds = totalSeconds > 0
        ? math.min(totalSeconds, math.max(0, _lastPositionMs ~/ 1000))
        : math.max(0, _lastPositionMs ~/ 1000);
    final Map<String, Object?> payload = <String, Object?>{
      'event': event,
      'playId': _playId,
      'sessionId': _sessionId,
      'track': _track,
      'playing': playing,
      'playMode': _mode,
      'progressSeconds': progressSeconds,
      'playedSeconds': playedSeconds,
      'totalSeconds': totalSeconds,
      'startedAtMs': _startedAtMs == 0
          ? DateTime.now().millisecondsSinceEpoch
          : _startedAtMs,
      'eventAtMs': DateTime.now().millisecondsSinceEpoch,
      if (reason != null) 'reason': reason,
    };
    debugPrint(
      '[playback-report] send provider=$providerId event=$event '
      'playedSeconds=$playedSeconds progressSeconds=$progressSeconds '
      'totalSeconds=$totalSeconds${reason == null ? '' : ' reason=$reason'}',
    );
    unawaited(
      gateway
          .playbackReport(payload)
          .then((Map<String, Object?> result) {
            debugPrint(
              '[playback-report] result provider=$providerId event=$event '
              'reported=${result['reported']} skipped=${result['skipped']} '
              'reason=${result['reason']} steps=${result['steps']}',
            );
            final Object? returned = result['sessionId'];
            if (returned is String && returned.isNotEmpty) {
              _sessionId = returned;
            }
          })
          .catchError((Object error) {
            debugPrint(
              '[playback-report] failed provider=$providerId '
              'event=$event errorType=${error.runtimeType}',
            );
          }),
    );
  }

  String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 20)}';
}
