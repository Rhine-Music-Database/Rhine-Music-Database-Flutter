// [file] lite_flick_audio_port.dart - 区块索引: [lite-flick-audio-port]
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../basic/platform_playback.dart';
import '../../debug/lite_perf.dart';
import '../../flick_bridge/api/audio_api.dart' as rust_audio;
import '../../flick_bridge/audio/source.dart' as rust_source;
import '../lite_audio_models.dart';
import '../lite_audio_ports.dart';
import 'lite_flick_audio_backend.dart';

// [lite-flick-audio-port] LiteFlickAudioPort
class LiteFlickAudioPort
    implements
        BasicAudioPort,
        BasicAudioVolumePort,
        LiteStreamInfoPort,
        LiteDspStatusPort,
        LiteAudioOutputReloadPort {
  LiteFlickAudioPort({
    LiteFlickAudioBackend? backend,
    this.beforePlay,
    this.afterPlay,
    this.pollInterval = const Duration(milliseconds: 100),
  }) : _backend = backend ?? const FlickNativeAudioBackend();

  final LiteFlickAudioBackend _backend;
  final Future<LiteDspStatus?> Function()? beforePlay;
  final Future<LiteDspStatus?> Function()? afterPlay;
  final Duration pollInterval;

  final List<void Function(BasicAudioState)> _listeners =
      <void Function(BasicAudioState)>[];

  BasicAudioState _state = BasicAudioState.idle;
  LiteFlickSource? _source;
  int _acceptedGeneration = 0;
  int _transportEpoch = 0;
  double _pendingPositionMs = 0;
  double _volume = 1;
  double _replaygainDb = 0;
  bool _started = false;
  bool _disposed = false;
  bool _polling = false;
  Timer? _poller;
  Future<void> _playTail = Future<void>.value();
  void Function(LiteDspStatus)? _dspStatusListener;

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
  void setDspStatusListener(void Function(LiteDspStatus)? listener) {
    _dspStatusListener = listener;
  }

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
    _transportEpoch += 1;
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
      final LiteFlickSource resolved;
      if (backend is FlickNativeAudioBackend) {
        resolved = await backend.resolveSource(url);
      } else {
        resolved = LiteFlickSource.fromUrl(url);
      }
      if (_disposed || generation != _acceptedGeneration) return;
      _source = resolved;
      watch.stop();
      _perfDuration('audio_source_resolve', watch.elapsed);
    } on Object catch (error) {
      if (_disposed || generation != _acceptedGeneration) return;
      _setError('音频地址不可用：$error', generation: generation);
    }
  }

  @override
  Future<void> play({required int generation}) {
    if (_disposed || generation != _acceptedGeneration) {
      return Future<void>.value();
    }
    final int transportEpoch = _transportEpoch;
    final Completer<void> completer = Completer<void>();
    _playTail = _playTail.then((_) async {
      try {
        await _play(generation: generation, transportEpoch: transportEpoch);
        completer.complete();
      } on Object catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<void> _play({
    required int generation,
    required int transportEpoch,
  }) async {
    if (!_isCurrentPlay(generation, transportEpoch)) return;
    if (_started && _state.generation == generation && _state.playing) {
      return;
    }
    final LiteFlickSource? source = _source;
    if (source == null) {
      _setError('尚未准备音源', generation: generation);
      return;
    }
    if (_state.error.isNotEmpty) {
      _setError(_state.error, generation: generation);
      return;
    }
    bool nativeStarted = false;
    try {
      if (_started && _state.generation == generation) {
        if (_state.positionMs > 0 && !_state.playing) {
          await _backend.resume();
          if (!_isCurrentPlay(generation, transportEpoch)) return;
          _publish(_state.copyWith(playing: true, buffering: false));
          _startPolling();
          return;
        }
      }
      final Stopwatch watch = Stopwatch()..start();
      await _backend.prepareEngine();
      if (!_isCurrentPlay(generation, transportEpoch)) return;
      final LiteDspStatus? preStatus = await beforePlay?.call();
      if (!_isCurrentPlay(generation, transportEpoch)) return;
      _reportDspStatus(preStatus);
      if (preStatus?.message.isNotEmpty == true) {
        throw StateError(preStatus!.message);
      }
      if (!_isCurrentPlay(generation, transportEpoch)) return;
      final rust_source.SourceIdentity accepted = await _backend.play(
        source,
        positionSecs: _pendingPositionMs > 0
            ? _pendingPositionMs / 1000.0
            : null,
      );
      nativeStarted = true;
      if (!_isCurrentPlay(generation, transportEpoch)) {
        await _stopStaleTransport();
        return;
      }
      // audioPlay 可能按真实曲目采样率关闭预启动引擎并创建新引擎；
      // 新 handle 不继承 compression/FX/convolver 等运行态，必须再次重放。
      final LiteDspStatus? postStatus = await afterPlay?.call();
      if (!_isCurrentPlay(generation, transportEpoch)) {
        await _stopStaleTransport();
        return;
      }
      _reportDspStatus(postStatus);
      if (postStatus?.message.isNotEmpty == true) {
        throw StateError(postStatus!.message);
      }
      if (!_isCurrentPlay(generation, transportEpoch)) {
        await _stopStaleTransport();
        return;
      }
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
      if (nativeStarted && _isCurrentPlay(generation, transportEpoch)) {
        try {
          await _backend.stop();
        } on Object {
          // Preserve the DSP failure as the actionable startup error.
        }
      }
      if (_isCurrentPlay(generation, transportEpoch)) {
        _setError('Flick 音频引擎启动失败：$error', generation: generation);
      }
    }
  }

  @override
  Future<void> pause({required int generation}) {
    if (_disposed || generation != _acceptedGeneration) {
      return Future<void>.value();
    }
    final Completer<void> completer = Completer<void>();
    _playTail = _playTail.then((_) async {
      if (!_isCurrentGeneration(generation) || !_started) {
        completer.complete();
        return;
      }
      _transportEpoch += 1;
      try {
        await _backend.pause();
        if (!_isCurrentGeneration(generation)) {
          completer.complete();
          return;
        }
        _publish(_state.copyWith(playing: false, buffering: false));
        _startPolling();
        completer.complete();
      } on Object catch (error) {
        if (_isCurrentGeneration(generation)) {
          _setError('暂停失败：$error', generation: generation);
        }
        completer.complete();
      }
    });
    return completer.future;
  }

  @override
  Future<void> seekTo(double positionMs, {required int generation}) {
    if (_disposed || generation != _acceptedGeneration) {
      return Future<void>.value();
    }
    final double target = clampSeekPosition(positionMs, _state.durationMs);
    final Completer<void> completer = Completer<void>();
    _playTail = _playTail.then((_) async {
      if (!_isCurrentGeneration(generation)) {
        completer.complete();
        return;
      }
      if (!_started) {
        _pendingPositionMs = target;
        _publish(_state.copyWith(positionMs: target));
        completer.complete();
        return;
      }
      try {
        await _backend.seek(target / 1000.0);
        if (!_isCurrentGeneration(generation)) {
          completer.complete();
          return;
        }
        _publish(_state.copyWith(positionMs: target));
        completer.complete();
      } on Object catch (error) {
        if (_isCurrentGeneration(generation)) {
          _setError('定位失败：$error', generation: generation);
        }
        completer.complete();
      }
    });
    return completer.future;
  }

  @override
  Future<void> setVolume(double fraction) async {
    if (_disposed) return;
    _volume = fraction.isFinite ? fraction.clamp(0.0, 2.0) : _volume;
    _publish(_state.copyWith(volume: _volume));
    try {
      // Rust 会把音量记成 pending/last volume，并在首次创建或重建输出引擎时
      // 回放；这里不能等 _started，否则用户起播前调节的音量会被丢掉。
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
  Future<void> reloadForOutputChange({
    int? preferredSampleRate,
    bool resumePlayback = true,
  }) {
    if (_disposed) {
      return Future<void>.value();
    }
    final int generation = _acceptedGeneration;
    final int transportEpoch = _transportEpoch;
    final Completer<void> completer = Completer<void>();
    _playTail = _playTail.then((_) async {
      try {
        await _reloadOutput(
          generation: generation,
          transportEpoch: transportEpoch,
          preferredSampleRate: preferredSampleRate,
          resumePlayback: resumePlayback,
        );
        completer.complete();
      } on Object catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<void> _reloadOutput({
    required int generation,
    required int transportEpoch,
    required int? preferredSampleRate,
    required bool resumePlayback,
  }) async {
    if (!_isCurrentPlay(generation, transportEpoch)) return;
    final LiteFlickSource? source = _source;
    final bool hasActiveSource = _started && source != null;
    final rust_audio.AudioProgress? progress = hasActiveSource
        ? _backend.getProgress()
        : null;
    final double positionSecs =
        progress?.positionSecs ?? (_state.positionMs / 1000.0);
    final bool wasPlaying =
        resumePlayback &&
        hasActiveSource &&
        (_state.playing || _state.buffering);
    bool nativeRestarted = false;
    try {
      await _backend.reloadOutput(preferredSampleRate: preferredSampleRate);
      if (!_isCurrentPlay(generation, transportEpoch)) return;
      // With no active source there is nothing to replay, but rebuilding the
      // output is still required so the next start uses the new geometry.
      if (!hasActiveSource) return;
      final LiteFlickSource activeSource = source;
      final rust_source.SourceIdentity accepted = await _backend.play(
        activeSource,
        positionSecs: positionSecs,
      );
      nativeRestarted = true;
      if (!_isCurrentPlay(generation, transportEpoch)) {
        await _stopStaleTransport();
        return;
      }
      // A managed engine selected from an exclusive DAC must remain paused.
      // Pause as soon as the new source has been installed, before replaying
      // DSP state, which can take long enough to make the managed route audible.
      if (!wasPlaying) {
        await _backend.pause();
        if (!_isCurrentPlay(generation, transportEpoch)) return;
        _publish(_state.copyWith(playing: false, buffering: false));
        _stopPolling();
      }
      final LiteDspStatus? postStatus = await afterPlay?.call();
      if (!_isCurrentPlay(generation, transportEpoch)) {
        await _stopStaleTransport();
        return;
      }
      _reportDspStatus(postStatus);
      if (postStatus?.message.isNotEmpty == true) {
        throw StateError(postStatus!.message);
      }
      // A newly created engine does not inherit application volume/ReplayGain
      // setters. Reapply the values held by the transport before publishing
      // the preserved state.
      await applyCurrentTechniques();
      _publish(
        _state.copyWith(
          playing: wasPlaying,
          buffering: false,
          completed: false,
          positionMs: positionSecs * 1000.0,
          error: '',
          audioSessionId: accepted.playbackId.toInt(),
        ),
      );
      if (wasPlaying) {
        _startPolling();
      } else {
        _stopPolling();
      }
    } on Object catch (error) {
      if (_isCurrentPlay(generation, transportEpoch)) {
        _setError('音频链路重载失败：$error', generation: generation);
      }
      if (nativeRestarted) {
        try {
          await _backend.stop();
        } on Object {
          // Preserve the reload failure as the actionable error.
        }
      }
      rethrow;
    }
  }

  @override
  Future<void> stop() {
    if (_disposed) return Future<void>.value();
    // Stop is an intent boundary: invalidate a play/reload that has not
    // reached its native step yet, while the actual stop still runs behind the
    // serialized transport queue.
    _transportEpoch += 1;
    final int stopEpoch = _transportEpoch;
    _stopPolling();
    _started = false;
    _source = null;
    _pendingPositionMs = 0;
    final Completer<void> completer = Completer<void>();
    _playTail = _playTail.then((_) async {
      if (_disposed || !_isCurrentTransport(stopEpoch)) {
        completer.complete();
        return;
      }
      try {
        await _backend.stop();
        if (!_isCurrentTransport(stopEpoch)) {
          completer.complete();
          return;
        }
      } on Object catch (error) {
        if (_isCurrentTransport(stopEpoch)) {
          _setError('停止失败：$error', generation: _acceptedGeneration);
        }
        completer.complete();
        return;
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
      completer.complete();
    });
    return completer.future;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _transportEpoch += 1;
    _stopPolling();
    _listeners.clear();
    try {
      await _playTail.timeout(const Duration(seconds: 2));
    } on Object {
      // A native call that never returns must not make disposal hang forever.
    }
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
      _setError('Flick 音频状态读取失败：$error', generation: _acceptedGeneration);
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

  void _reportDspStatus(LiteDspStatus? status) {
    if (_disposed || status == null) return;
    _dspStatusListener?.call(status);
  }

  bool _isCurrentGeneration(int generation) =>
      !_disposed && generation == _acceptedGeneration;

  bool _isCurrentPlay(int generation, int transportEpoch) =>
      _isCurrentGeneration(generation) && transportEpoch == _transportEpoch;

  bool _isCurrentTransport(int transportEpoch) =>
      !_disposed && transportEpoch == _transportEpoch;

  Future<void> _stopStaleTransport() async {
    try {
      await _backend.stop();
    } on Object {
      // The newer generation owns error reporting for the shared transport.
    }
  }

  void _perfDuration(String name, Duration elapsed) {
    if (kDebugMode) LitePerfMonitor.duration(name, elapsed);
  }

  void _perfEvent(String name, Map<String, Object?> fields) {
    if (kDebugMode) LitePerfMonitor.event(name, fields);
  }
}
