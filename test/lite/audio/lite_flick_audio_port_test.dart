import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/lite/audio/flick/lite_flick_audio_backend.dart';
import 'package:rhine_music_database/lite/audio/flick/lite_flick_audio_port.dart';
import 'package:rhine_music_database/lite/flick_bridge/api/audio_api.dart'
    as rust_audio;
import 'package:rhine_music_database/lite/flick_bridge/audio/source.dart'
    as rust_source;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Flick audio port drives the native transport lifecycle', () async {
    final _FakeBackend backend = _FakeBackend();
    int beforePlayCalls = 0;
    final LiteFlickAudioPort port = LiteFlickAudioPort(
      backend: backend,
      pollInterval: const Duration(milliseconds: 10),
      beforePlay: () async => beforePlayCalls += 1,
    );

    await port.prepare('https://example.test/song.flac', generation: 7);
    expect(port.state.buffering, isTrue);
    expect(port.state.generation, 7);
    expect(port.state.audioSessionId, 7);

    await port.play(generation: 7);
    expect(backend.preparedEngine, isTrue);
    expect(beforePlayCalls, 1);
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

  test('Flick audio port rejects stale generations and missing sources', () async {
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
  });

  test('source kinds keep local paths and reject file URI decoding gaps', () {
    expect(
      LiteFlickSource.fromUrl('/music/a.flac').path,
      '/music/a.flac',
    );
    expect(
      LiteFlickSource.fromUrl('file:///music/a%20b.flac').path,
      Uri.file('/music/a b.flac').toFilePath(),
    );
    expect(
      LiteFlickSource.fromUrl('https://example.test/a.flac').url,
      'https://example.test/a.flac',
    );
  });
}

class _FakeBackend implements LiteFlickAudioBackend {
  String state = 'idle';
  rust_audio.AudioProgress? progress;
  final List<rust_audio.AudioEventType> events =
      <rust_audio.AudioEventType>[];

  bool preparedEngine = false;
  int playCalls = 0;
  int pauseCalls = 0;
  int stopCalls = 0;
  int shutdownCalls = 0;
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
  Future<void> pause() async {
    pauseCalls += 1;
    state = 'paused';
  }

  @override
  Future<void> resume() async {
    state = 'playing';
  }

  @override
  Future<void> seek(double positionSecs) async {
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
}
