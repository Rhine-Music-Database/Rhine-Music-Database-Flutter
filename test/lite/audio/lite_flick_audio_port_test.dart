import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/lite/audio/flick/lite_flick_audio_backend.dart';
import 'package:rhine_music_database/lite/audio/flick/lite_flick_audio_port.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_models.dart';
import 'package:rhine_music_database/lite/flick_bridge/api/audio_api.dart'
    as rust_audio;
import 'package:rhine_music_database/lite/flick_bridge/audio/source.dart'
    as rust_source;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Flick audio port drives the native transport lifecycle', () async {
    final _FakeBackend backend = _FakeBackend();
    int beforePlayCalls = 0;
    int afterPlayCalls = 0;
    final LiteFlickAudioPort port = LiteFlickAudioPort(
      backend: backend,
      pollInterval: const Duration(milliseconds: 10),
      beforePlay: () async {
        beforePlayCalls += 1;
        return null;
      },
      afterPlay: () async {
        afterPlayCalls += 1;
        return null;
      },
    );

    await port.prepare('https://example.test/song.flac', generation: 7);
    expect(port.state.buffering, isTrue);
    expect(port.state.generation, 7);
    expect(port.state.audioSessionId, 7);

    await port.play(generation: 7);
    expect(backend.preparedEngine, isTrue);
    expect(beforePlayCalls, 1);
    expect(afterPlayCalls, 1);
    expect(backend.playedSource?.isRemote, isTrue);
    expect(port.state.playing, isTrue);

    backend.progress = const rust_audio.AudioProgress(
      positionSecs: 12.5,
      durationSecs: 180,
      bufferLevel: .75,
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(port.state.positionMs, 12500);
    expect(port.state.durationMs, 180000);

    backend.state = 'paused';
    backend.events.add(rust_audio.AudioEventType.stateChanged(state: 'paused'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(port.state.playing, isFalse);

    await port.pause(generation: 7);
    expect(backend.pauseCalls, 1);
    await port.seekTo(42000, generation: 7);
    expect(backend.lastSeekSecs, 42);

    backend.events.add(
      rust_audio.AudioEventType.trackEnded(
        source: backend.lastSource!,
        nextPlaybackId: null,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(port.state.completed, isTrue);

    await port.setVolume(.35);
    expect(backend.lastVolume, .35);
    expect(port.state.volume, .35);
    await port.setReplaygain(4.5);
    expect(backend.lastReplaygainDb, 4.5);

    await port.stop();
    expect(backend.stopCalls, 1);
    expect(port.state.playing, isFalse);
    await port.dispose();
    expect(backend.shutdownCalls, 1);
  });

  test(
    'Flick audio port rejects stale generations and missing sources',
    () async {
      final _FakeBackend backend = _FakeBackend();
      final LiteFlickAudioPort port = LiteFlickAudioPort(backend: backend);

      await port.prepare('', generation: 2);
      expect(port.state.error, '音频地址不可用');
      expect(backend.playCalls, 0);

      await port.prepare('/tmp/song.flac', generation: 4);
      await port.play(generation: 3);
      expect(backend.playCalls, 0);

      await port.play(generation: 4);
      expect(backend.playCalls, 1);
      expect(backend.playedSource?.path, '/tmp/song.flac');
      await port.dispose();
    },
  );

  test('applies volume set before playback starts to the native backend', () async {
    final _FakeBackend backend = _FakeBackend();
    final LiteFlickAudioPort port = LiteFlickAudioPort(backend: backend);

    await port.setVolume(.35);
    expect(backend.lastVolume, .35);
    expect(port.state.volume, .35);
    expect(backend.playCalls, 0);

    await port.prepare('/tmp/song.flac', generation: 1);
    await port.play(generation: 1);
    expect(backend.playCalls, 1);
    expect(port.state.playing, isTrue);
    expect(port.state.volume, .35);
    await port.dispose();
  });

  test('source kinds keep local paths and reject file URI decoding gaps', () {
    expect(LiteFlickSource.fromUrl('/music/a.flac').path, '/music/a.flac');
    expect(
      LiteFlickSource.fromUrl('file:///music/a%20b.flac').path,
      '/music/a b.flac',
    );
    expect(
      LiteFlickSource.fromUrl('https://example.test/a.flac').url,
      'https://example.test/a.flac',
    );
  });

  test(
    'a late source resolution cannot replace the latest generation',
    () async {
      final _BlockingResolveBackend backend = _BlockingResolveBackend();
      final LiteFlickAudioPort port = LiteFlickAudioPort(backend: backend);

      final Future<void> first = port.prepare('/tmp/first.flac', generation: 1);
      await backend.firstStarted.future;
      await port.prepare('/tmp/second.flac', generation: 2);
      backend.releaseFirst.complete();
      await first;

      await port.play(generation: 2);
      expect(backend.playedSource?.path, '/tmp/second.flac');
      await port.dispose();
    },
  );

  test('a stale play cannot start after a newer prepare', () async {
    final _FakeBackend backend = _FakeBackend();
    final Completer<void> hookStarted = Completer<void>();
    final Completer<void> releaseHook = Completer<void>();
    final LiteFlickAudioPort port = LiteFlickAudioPort(
      backend: backend,
      beforePlay: () async {
        hookStarted.complete();
        await releaseHook.future;
        return null;
      },
    );

    await port.prepare('/tmp/first.flac', generation: 1);
    final Future<void> stalePlay = port.play(generation: 1);
    await hookStarted.future;
    await port.prepare('/tmp/second.flac', generation: 2);
    releaseHook.complete();
    await stalePlay;

    expect(backend.playCalls, 0);
    expect(port.state.generation, 2);
    expect(port.state.buffering, isTrue);
    await port.dispose();
  });

  test('a stale play cannot stop a queued newer play', () async {
    final Completer<void> playStarted = Completer<void>();
    final Completer<void> playGate = Completer<void>();
    final _FakeBackend backend = _FakeBackend()
      ..playStarted = playStarted
      ..playGate = playGate;
    final LiteFlickAudioPort port = LiteFlickAudioPort(backend: backend);

    await port.prepare('/tmp/first.flac', generation: 1);
    final Future<void> stalePlay = port.play(generation: 1);
    await playStarted.future;
    await port.prepare('/tmp/second.flac', generation: 2);
    final Future<void> currentPlay = port.play(generation: 2);
    playGate.complete();
    await Future.wait(<Future<void>>[stalePlay, currentPlay]);

    expect(backend.playCalls, 2);
    expect(backend.playedSource?.path, '/tmp/second.flac');
    expect(port.state.generation, 2);
    expect(port.state.playing, isTrue);
    await port.dispose();
  });

  test('playing the same generation again is idempotent', () async {
    final _FakeBackend backend = _FakeBackend();
    final LiteFlickAudioPort port = LiteFlickAudioPort(backend: backend);

    await port.prepare('/tmp/song.flac', generation: 1);
    await port.play(generation: 1);
    await port.play(generation: 1);

    expect(backend.playCalls, 1);
    expect(port.state.playing, isTrue);
    await port.dispose();
  });

  test(
    'output reload keeps the playing transport and current position',
    () async {
      final _FakeBackend backend = _FakeBackend()
        ..progress = const rust_audio.AudioProgress(
          positionSecs: 12.5,
          durationSecs: 180,
          bufferLevel: .5,
        );
      final LiteFlickAudioPort port = LiteFlickAudioPort(
        backend: backend,
        pollInterval: const Duration(milliseconds: 10),
      );
      await port.prepare('/tmp/song.flac', generation: 1);
      await port.play(generation: 1);
      await port.setVolume(.35);
      await port.setReplaygain(-3);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      await port.reloadForOutputChange(preferredSampleRate: 48000);

      expect(backend.reloadCalls, 1);
      expect(backend.lastReloadPreferredSampleRate, 48000);
      expect(backend.playCalls, 2);
      expect(backend.playedSource?.path, '/tmp/song.flac');
      expect(backend.lastVolume, .35);
      expect(backend.lastReplaygainDb, -3);
      expect(port.state.playing, isTrue);
      expect(port.state.positionMs, 12500);
      await port.dispose();
    },
  );

  test('output reload preserves a paused transport', () async {
    final _FakeBackend backend = _FakeBackend()
      ..progress = const rust_audio.AudioProgress(
        positionSecs: 42,
        durationSecs: 180,
        bufferLevel: .5,
      );
    final LiteFlickAudioPort port = LiteFlickAudioPort(backend: backend);
    await port.prepare('/tmp/song.flac', generation: 1);
    await port.play(generation: 1);
    await port.pause(generation: 1);

    await port.reloadForOutputChange();

    expect(backend.reloadCalls, 1);
    expect(backend.playCalls, 2);
    expect(backend.pauseCalls, 2);
    expect(port.state.playing, isFalse);
    await port.dispose();
  });

  test(
    'engine switch reload can leave the existing transport paused',
    () async {
      final _FakeBackend backend = _FakeBackend()
        ..progress = const rust_audio.AudioProgress(
          positionSecs: 42,
          durationSecs: 180,
          bufferLevel: .5,
        );
      final LiteFlickAudioPort port = LiteFlickAudioPort(backend: backend);
      await port.prepare('/tmp/song.flac', generation: 1);
      await port.play(generation: 1);

      await port.reloadForOutputChange(resumePlayback: false);

      expect(backend.playCalls, 2);
      expect(backend.pauseCalls, 1);
      expect(port.state.playing, isFalse);
      expect(port.state.positionMs, 42000);
      await port.dispose();
    },
  );

  test('paused output reload pauses before waiting for DSP replay', () async {
    final Completer<void> dspReplayStarted = Completer<void>();
    final Completer<void> releaseDspReplay = Completer<void>();
    int afterPlayCalls = 0;
    int pauseCallsWhenDspReplayStarted = -1;
    final _FakeBackend backend = _FakeBackend()
      ..progress = const rust_audio.AudioProgress(
        positionSecs: 42,
        durationSecs: 180,
        bufferLevel: .5,
      );
    final LiteFlickAudioPort port = LiteFlickAudioPort(
      backend: backend,
      afterPlay: () async {
        afterPlayCalls += 1;
        if (afterPlayCalls == 2) {
          pauseCallsWhenDspReplayStarted = backend.pauseCalls;
          dspReplayStarted.complete();
          await releaseDspReplay.future;
        }
        return null;
      },
    );
    await port.prepare('/tmp/song.flac', generation: 1);
    await port.play(generation: 1);

    final Future<void> reload = port.reloadForOutputChange(
      resumePlayback: false,
    );
    await dspReplayStarted.future;

    expect(backend.pauseCalls, 1);
    expect(pauseCallsWhenDspReplayStarted, 1);
    expect(port.state.playing, isFalse);
    releaseDspReplay.complete();
    await reload;

    expect(backend.pauseCalls, 1);
    expect(port.state.playing, isFalse);
    await port.dispose();
  });

  test('output reload surfaces a native rebuild failure', () async {
    final _FakeBackend backend = _FakeBackend()..failReload = true;
    final LiteFlickAudioPort port = LiteFlickAudioPort(backend: backend);
    await port.prepare('/tmp/song.flac', generation: 1);
    await port.play(generation: 1);

    await expectLater(
      port.reloadForOutputChange(preferredSampleRate: 96000),
      throwsA(isA<StateError>()),
    );

    expect(port.state.error, contains('音频链路重载失败'));
    await port.dispose();
  });

  test('stale pause and seek requests complete after a newer prepare', () async {
    final Completer<void> pauseStarted = Completer<void>();
    final Completer<void> releasePause = Completer<void>();
    final Completer<void> seekStarted = Completer<void>();
    final Completer<void> releaseSeek = Completer<void>();
    final _FakeBackend backend = _FakeBackend()
      ..pauseStarted = pauseStarted
      ..pauseGate = releasePause
      ..seekStarted = seekStarted
      ..seekGate = releaseSeek;
    final LiteFlickAudioPort port = LiteFlickAudioPort(backend: backend);
    await port.prepare('/tmp/first.flac', generation: 1);
    await port.play(generation: 1);

    final Future<void> pause = port.pause(generation: 1);
    await pauseStarted.future;
    await port.prepare('/tmp/second.flac', generation: 2);
    releasePause.complete();
    await pause.timeout(const Duration(milliseconds: 100));

    await port.play(generation: 2);
    final Future<void> seek = port.seekTo(42000, generation: 2);
    await seekStarted.future;
    await port.prepare('/tmp/third.flac', generation: 3);
    releaseSeek.complete();
    await seek.timeout(const Duration(milliseconds: 100));

    expect(port.state.generation, 3);
    expect(port.state.buffering, isTrue);
    await port.dispose();
  });

  test(
    'pause queued during output reload cannot resume a closed engine',
    () async {
      final Completer<void> reloadStarted = Completer<void>();
      final Completer<void> releaseReload = Completer<void>();
      final _FakeBackend backend = _FakeBackend()
        ..reloadStarted = reloadStarted
        ..reloadGate = releaseReload;
      final LiteFlickAudioPort port = LiteFlickAudioPort(backend: backend);
      await port.prepare('/tmp/song.flac', generation: 1);
      await port.play(generation: 1);

      final Future<void> reload = port.reloadForOutputChange(
        preferredSampleRate: 96000,
      );
      await reloadStarted.future;
      final Future<void> pause = port.pause(generation: 1);
      releaseReload.complete();
      await Future.wait(<Future<void>>[reload, pause]);

      expect(backend.playCalls, 2);
      expect(backend.pauseCalls, 1);
      expect(port.state.playing, isFalse);
      await port.dispose();
    },
  );

  test('stop invalidates a play waiting before the native start', () async {
    final _FakeBackend backend = _FakeBackend();
    final Completer<void> hookStarted = Completer<void>();
    final Completer<void> releaseHook = Completer<void>();
    final LiteFlickAudioPort port = LiteFlickAudioPort(
      backend: backend,
      beforePlay: () async {
        hookStarted.complete();
        await releaseHook.future;
        return null;
      },
    );

    await port.prepare('/tmp/song.flac', generation: 1);
    final Future<void> pendingPlay = port.play(generation: 1);
    await hookStarted.future;
    final Future<void> stopping = port.stop();
    releaseHook.complete();
    await pendingPlay;
    await stopping;

    expect(backend.playCalls, 0);
    expect(port.state.playing, isFalse);
    await port.dispose();
  });

  test(
    'dispose waits for a cancelled play hook before shutting down',
    () async {
      final _FakeBackend backend = _FakeBackend();
      final Completer<void> hookStarted = Completer<void>();
      final Completer<void> releaseHook = Completer<void>();
      final LiteFlickAudioPort port = LiteFlickAudioPort(
        backend: backend,
        beforePlay: () async {
          hookStarted.complete();
          await releaseHook.future;
          return null;
        },
      );

      await port.prepare('/tmp/song.flac', generation: 1);
      final Future<void> pendingPlay = port.play(generation: 1);
      await hookStarted.future;
      final Future<void> disposal = port.dispose();
      expect(backend.shutdownCalls, 0);
      releaseHook.complete();
      await pendingPlay;
      await disposal;

      expect(backend.playCalls, 0);
      expect(backend.shutdownCalls, 1);
    },
  );

  test('a stale failed stop cannot fail a newer prepare', () async {
    final Completer<void> stopStarted = Completer<void>();
    final Completer<void> stopGate = Completer<void>();
    final _FakeBackend backend = _FakeBackend()
      ..failStop = true
      ..stopStarted = stopStarted
      ..stopGate = stopGate;
    final LiteFlickAudioPort port = LiteFlickAudioPort(backend: backend);

    await port.prepare('/tmp/first.flac', generation: 1);
    await port.play(generation: 1);
    final Future<void> staleStop = port.stop();
    await stopStarted.future;
    await port.prepare('/tmp/second.flac', generation: 2);
    stopGate.complete();
    await staleStop;

    expect(port.state.generation, 2);
    expect(port.state.buffering, isTrue);
    expect(port.state.error, isEmpty);
    await port.dispose();
  });

  test(
    'a stop overtaken by prepare does not stop the newer transport',
    () async {
      final _FakeBackend backend = _FakeBackend();
      final LiteFlickAudioPort port = LiteFlickAudioPort(backend: backend);

      await port.prepare('/tmp/first.flac', generation: 1);
      await port.play(generation: 1);
      final Future<void> staleStop = port.stop();
      await port.prepare('/tmp/second.flac', generation: 2);
      await port.play(generation: 2);
      await staleStop;

      expect(backend.playCalls, 2);
      expect(backend.stopCalls, 0);
      expect(port.state.playing, isTrue);
      expect(port.state.generation, 2);
      await port.dispose();
    },
  );

  test(
    'post-start DSP failure stops the transport and reaches the link',
    () async {
      final _FakeBackend backend = _FakeBackend();
      LiteDspStatus? published;
      final LiteFlickAudioPort port = LiteFlickAudioPort(
        backend: backend,
        afterPlay: () async =>
            const LiteDspStatus(sessionId: 1, message: 'Flick DSP 应用失败'),
      )..setDspStatusListener((LiteDspStatus status) => published = status);

      await port.prepare('/tmp/song.flac', generation: 9);
      await port.play(generation: 9);

      expect(backend.playCalls, 1);
      expect(backend.stopCalls, 1);
      expect(port.state.playing, isFalse);
      expect(port.state.error, contains('Flick DSP 应用失败'));
      expect(published?.message, 'Flick DSP 应用失败');
      await port.dispose();
    },
  );

  test('a failed native stop keeps the actionable error', () async {
    final _FakeBackend backend = _FakeBackend()..failStop = true;
    final LiteFlickAudioPort port = LiteFlickAudioPort(backend: backend);

    await port.prepare('/tmp/song.flac', generation: 11);
    await port.play(generation: 11);
    await port.stop();

    expect(port.state.playing, isFalse);
    expect(port.state.error, contains('停止失败'));
    expect(port.state.error, contains('native stop failed'));
    await port.dispose();
  });
}

class _FakeBackend implements LiteFlickAudioBackend {
  String state = 'idle';
  rust_audio.AudioProgress? progress;
  final List<rust_audio.AudioEventType> events = <rust_audio.AudioEventType>[];

  bool preparedEngine = false;
  int playCalls = 0;
  int pauseCalls = 0;
  int stopCalls = 0;
  int shutdownCalls = 0;
  int reloadCalls = 0;
  int? lastReloadPreferredSampleRate;
  bool failStop = false;
  bool failReload = false;
  Completer<void>? reloadStarted;
  Completer<void>? reloadGate;
  Completer<void>? pauseStarted;
  Completer<void>? pauseGate;
  Completer<void>? seekStarted;
  Completer<void>? seekGate;
  Completer<void>? playStarted;
  Completer<void>? playGate;
  Completer<void>? stopStarted;
  Completer<void>? stopGate;
  double? lastSeekSecs;
  double? lastVolume;
  double? lastReplaygainDb;
  LiteFlickSource? playedSource;
  rust_source.SourceIdentity? lastSource;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<void> prepareEngine({int? preferredSampleRate}) async {
    preparedEngine = true;
  }

  @override
  Future<rust_source.SourceIdentity> play(
    LiteFlickSource source, {
    double? positionSecs,
  }) async {
    playCalls += 1;
    playStarted?.complete();
    playStarted = null;
    final Completer<void>? gate = playGate;
    playGate = null;
    if (gate != null) await gate.future;
    playedSource = source;
    state = 'playing';
    final rust_source.SourceIdentity accepted = rust_source.SourceIdentity(
      path: source.path ?? source.url ?? '',
      range: const rust_source.PlaybackRange(startSecs: 0),
      playbackId: BigInt.from(playCalls),
    );
    lastSource = accepted;
    return accepted;
  }

  @override
  Future<void> reloadOutput({int? preferredSampleRate}) async {
    reloadCalls += 1;
    lastReloadPreferredSampleRate = preferredSampleRate;
    reloadStarted?.complete();
    reloadStarted = null;
    final Completer<void>? gate = reloadGate;
    reloadGate = null;
    if (gate != null) await gate.future;
    if (failReload) throw StateError('native reload failed');
    state = 'idle';
  }

  @override
  Future<void> pause() async {
    pauseCalls += 1;
    pauseStarted?.complete();
    pauseStarted = null;
    final Completer<void>? gate = pauseGate;
    pauseGate = null;
    if (gate != null) await gate.future;
    state = 'paused';
  }

  @override
  Future<void> resume() async {
    state = 'playing';
  }

  @override
  Future<void> seek(double positionSecs) async {
    seekStarted?.complete();
    seekStarted = null;
    final Completer<void>? gate = seekGate;
    seekGate = null;
    if (gate != null) await gate.future;
    lastSeekSecs = positionSecs;
  }

  @override
  Future<void> setVolume(double volume) async {
    lastVolume = volume;
  }

  @override
  Future<void> setReplaygain(double gainDb) async {
    lastReplaygainDb = gainDb;
  }

  @override
  Future<void> stop() async {
    stopCalls += 1;
    stopStarted?.complete();
    stopStarted = null;
    final Completer<void>? gate = stopGate;
    stopGate = null;
    if (gate != null) await gate.future;
    if (failStop) throw StateError('native stop failed');
    state = 'stopped';
  }

  @override
  Future<void> shutdown() async {
    shutdownCalls += 1;
  }

  @override
  String getState() => state;

  @override
  rust_audio.AudioProgress? getProgress() => progress;

  @override
  rust_audio.AudioEventType? pollEvent() {
    if (events.isEmpty) return null;
    return events.removeAt(0);
  }

  @override
  int? getSampleRate() => 48000;

  @override
  int? getChannels() => 2;

  @override
  int? getBitDepth() => 24;

  @override
  int? getBitrate() => 1411200;
}

class _BlockingResolveBackend extends FlickNativeAudioBackend {
  final Completer<void> firstStarted = Completer<void>();
  final Completer<void> releaseFirst = Completer<void>();
  LiteFlickSource? playedSource;

  @override
  Future<void> prepareEngine({int? preferredSampleRate}) async {}

  @override
  Future<LiteFlickSource> resolveSource(String value) async {
    if (value.endsWith('first.flac')) {
      firstStarted.complete();
      await releaseFirst.future;
    }
    return LiteFlickSource.staged(value);
  }

  @override
  Future<rust_source.SourceIdentity> play(
    LiteFlickSource source, {
    double? positionSecs,
  }) async {
    playedSource = source;
    return rust_source.SourceIdentity(
      path: source.path ?? source.url ?? '',
      range: const rust_source.PlaybackRange(startSecs: 0),
      playbackId: BigInt.one,
    );
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> shutdown() async {}
}
