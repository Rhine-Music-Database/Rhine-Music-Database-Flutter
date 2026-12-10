// [file] lite_flick_audio_port.dart - 区块索引: [lite-flick-audio-port]
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../basic/platform_playback.dart';
import '../../debug/lite_perf.dart';
import '../../flick_bridge/api/audio_api.dart' as rust_audio;
import '../../flick_bridge/audio/source.dart' as rust_source;
import '../lite_audio_ports.dart';
import 'lite_flick_audio_backend.dart';

// [lite-flick-audio-port] LiteFlickAudioPort
class LiteFlickAudioPort implements BasicAudioPort, BasicAudioVolumePort, LiteStreamInfoPort {
  LiteFlickAudioPort({
    LiteFlickAudioBackend? backend,
    this.beforePlay,
    this.pollInterval = const Duration(milliseconds: 100),
  }) : _backend = backend ?? const FlickNativeAudioBackend();

  final LiteFlickAudioBackend _backend;
  final Future<void> Function()? beforePlay;
  final Duration pollInterval;

  final List<void Function(BasicAudioState)> _listeners =
      <void Function(BasicAudioState)>[];

  BasicAudioState _state = BasicAudioState.idle;
  LiteFlickSource? _source;
  int _acceptedGeneration = 0;
  double _pendingPositionMs = 0;
  double _volume = 1;
  double _replaygainDb = 0;
  bool _started = false;
  bool _disposed = false;
  bool _polling = false;
  Timer? _poller;

  @override
  BasicAudioState get state => _state;

  @override
  int? engineSampleRate() => _backend.getSampleRate();

  @override
  int? engineChannels() => _backend.getChannels();

  @override
  int? engineBitDepth() => _backend.getBitDepth();

  @override
  int? engineBitrate() => _backend.getBitrate();

  @override
  void addListener(void Function(BasicAudioState) listener) {
    if (!_disposed) _listeners.add(listener);
  }

  @override
  void removeListener(void Function(BasicAudioState) listener) {
    _listeners.remove(listener);
  }

  @override
  Future<void> prepare(String url, {required int generation}) async {
    if (_disposed) return;
    if (url.trim().isEmpty) {
      _setError('音频地址不可用', generation: generation);
      return;
    }
    _acceptedGeneration = generation;
    _pendingPositionMs = 0;
    _started = false;
    _source = null;
    _publish(
      _state.copyWith(
        playing: false,
        buffering: true,
        completed: false,
        positionMs: 0,
        durationMs: 0,
        generation: generation,
        error: '',
        audioSessionId: generation,
      ),
    );
    try {
      final Stopwatch watch = Stopwatch()..start();
      final LiteFlickAudioBackend backend = _backend;
      if (backend is FlickNativeAudioBackend) {
        _source = await backend.resolveSource(url);
      } else {
        _source = LiteFlickSource.fromUrl(url);
      }
      watch.stop();
      _perfDuration('audio_source_resolve', watch.elapsed);
    } on Object catch (error) {
      _setError('音频地址不可用：$error', generation: generation);
    }
  }

  @override
  Future<void> play({required int generation}) async {
    if (_disposed || generation != _acceptedGeneration) return;
    final LiteFlickSource? source = _source;
    if (source == null) {
      _setError('尚未准备音源', generation: generation);
      return;
    }
    if (_state.error.isNotEmpty) {
      _setError(_state.error, generation: generation);
      return;
    }
    try {
      if (_started && _state.generation == generation) {
        if (_state.positionMs > 0 && !_state.playing) {
          await _backend.resume();
          _publish(_state.copyWith(playing: true, buffering: false));
          _startPolling();
          return;
        }
      }
      final Stopwatch watch = Stopwatch()..start();
      await _backend.prepareEngine();
      await beforePlay?.call();
      final rust_source.SourceIdentity accepted = await _backend.play(
        source,
        positionSecs: _pendingPositionMs > 0
            ? _pendingPositionMs / 1000.0
            : null,
      );
      _started = true;
      _pendingPositionMs = 0;
      watch.stop();
      _perfDuration('audio_engine_start', watch.elapsed);
      _perfEvent('audio_engine_start', <String, Object?>{
        'playbackId': accepted.playbackId.toString(),
        'remote': source.isRemote,
        'sampleRate': _backend.getSampleRate() ?? 0,
        'us': watch.elapsedMicroseconds,
      });
      _publish(
        _state.copyWith(
          playing: true,
          buffering: false,
          completed: false,
          error: '',
        ),
      );
      _startPolling();
    } on Object catch (error) {
      _setError('Flick 音频引擎启动失败：$error', generation: generation);
    }
  }

  @override
  Future<void> pause({required int generation}) async {
    if (_disposed || generation != _acceptedGeneration) return;
    try {
      await _backend.pause();
      _publish(_state.copyWith(playing: false, buffering: false));
      _startPolling();
    } on Object catch (error) {
      _setError('暂停失败：$error', generation: generation);
    }
  }

  @override
  Future<void> seekTo(double positionMs, {required int generation}) async {
    if (_disposed || generation != _acceptedGeneration) return;
    final double target = clampSeekPosition(positionMs, _state.durationMs);
    if (!_started) {
      _pendingPositionMs = target;
      _publish(_state.copyWith(positionMs: target));
      return;
    }
    try {
      await _backend.seek(target / 1000.0);
      _publish(_state.copyWith(positionMs: target));
    } on Object catch (error) {
      _setError('定位失败：$error', generation: generation);
    }
  }

  @override
  Future<void> setVolume(double fraction) async {
    if (_disposed) return;
    _volume = fraction.isFinite ? fraction.clamp(0.0, 2.0) : _volume;
    _publish(_state.copyWith(volume: _volume));
    if (!_started) return;
    try {
      await _backend.setVolume(_volume);
    } on Object catch (error) {
      _setError('音量设置失败：$error', generation: _acceptedGeneration);
    }
  }

  Future<void> setReplaygain(double gainDb) async {
    if (_disposed || !gainDb.isFinite) return;
    _replaygainDb = gainDb.clamp(-60.0, 30.0);
    if (!_started) return;
    await _backend.setReplaygain(_replaygainDb);
  }

  Future<void> applyCurrentTechniques() async {
    if (!_started || _disposed) return;
    await _backend.setVolume(_volume);
    await _backend.setReplaygain(_replaygainDb);
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _stopPolling();
    _started = false;
    _source = null;
    _pendingPositionMs = 0;
    try {
      await _backend.stop();
    } on Object catch (error) {
      _setError('停止失败：$error', generation: _acceptedGeneration);
    }
    _publish(
      _state.copyWith(
        playing: false,
        buffering: false,
        completed: false,
        positionMs: 0,
        durationMs: 0,
        error: '',
      ),
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _stopPolling();
    _listeners.clear();
    try {
      await _backend.shutdown();
    } on Object catch (error) {
      if (kDebugMode) {
        LitePerfMonitor.event('audio_engine_shutdown_error', <String, Object?>{
          'error': error.toString(),
        });
      }
    }
    _state = BasicAudioState.idle;
  }

  void _startPolling() {
    if (_polling || _disposed) return;
    _polling = true;
    _poller = Timer.periodic(pollInterval, (_) => _poll());
  }

  void _stopPolling() {
    _polling = false;
    _poller?.cancel();
    _poller = null;
  }

  void _poll() {
    if (_disposed) return;
    final Stopwatch watch = Stopwatch()..start();
    try {
      rust_audio.AudioProgress? progress = _backend.getProgress();
      String nativeState = _backend.getState();
      bool completed = _state.completed;
      String error = _state.error;
      rust_audio.AudioEventType? event;
      while ((event = _backend.pollEvent()) != null) {
        switch (event!) {
          case rust_audio.AudioEventType_TrackEnded():
            completed = true;
            nativeState = 'stopped';
          case rust_audio.AudioEventType_Error(:final String message):
            error = message;
            nativeState = 'stopped';
          case rust_audio.AudioEventType_Progress(
            :final double positionSecs,
            :final double? durationSecs,
            :final double bufferLevel,
          ):
            progress = rust_audio.AudioProgress(
              positionSecs: positionSecs,
              durationSecs: durationSecs,
              bufferLevel: bufferLevel,
            );
          case rust_audio.AudioEventType_StateChanged(:final String state):
            nativeState = state;
          case rust_audio.AudioEventType_CrossfadeStarted():
          case rust_audio.AudioEventType_NextTrackReady():
            break;
        }
      }
      final bool playing =
          nativeState == 'playing' || nativeState == 'crossfading';
      final bool buffering = nativeState == 'buffering';
      final double positionMs = progress == null
          ? _state.positionMs
          : progress.positionSecs * 1000.0;
      final double durationMs = progress?.durationSecs == null
          ? _state.durationMs
          : progress!.durationSecs! * 1000.0;
      _publish(
        _state.copyWith(
          playing: playing,
          buffering: buffering,
          completed: completed,
          positionMs: positionMs,
          durationMs: durationMs,
          error: error,
        ),
      );
      if (!playing && !buffering && !completed) _stopPolling();
      watch.stop();
      _perfDuration('audio_state_poll', watch.elapsed);
    } on Object catch (error) {
      _stopPolling();
      _setError(
        'Flick 音频状态读取失败：$error',
        generation: _acceptedGeneration,
      );
    }
  }

  void _setError(String message, {required int generation}) {
    _publish(
      _state.copyWith(
        playing: false,
        buffering: false,
        error: message,
        generation: generation,
      ),
    );
  }

  void _publish(BasicAudioState next) {
    if (_disposed || next == _state) return;
    _state = next;
    final List<void Function(BasicAudioState)> listeners =
        List<void Function(BasicAudioState)>.of(_listeners);
    for (final void Function(BasicAudioState) listener in listeners) {
      listener(next);
    }
  }

  void _perfDuration(String name, Duration elapsed) {
    if (kDebugMode) LitePerfMonitor.duration(name, elapsed);
  }

  void _perfEvent(String name, Map<String, Object?> fields) {
    if (kDebugMode) LitePerfMonitor.event(name, fields);
  }
}
