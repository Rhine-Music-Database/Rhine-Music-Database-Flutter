import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_dsp.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_models.dart';

void main() {
  test('disabled DSP becomes bypass payload', () {
    final LiteAudioPayload payload = buildLiteAudioPayload(
      const LiteAudioConfig(),
      audioSessionId: 42,
    );
    expect(payload.enabled, isFalse);
    expect(payload.audioSessionId, 42);
    expect(payload.extendedVolumeMb, 0);
    expect(payload.eq['enabled'], isFalse);
    expect(payload.graphicEq, hasLength(10));
  });

  test('tone controls stay separate from all ten graphic bands', () {
    final LiteAudioPayload payload = buildLiteAudioPayload(
      const LiteAudioConfig(
        eq: LiteEqualizerConfig(
          enabled: true,
          preampDb: -2,
          tone: LiteToneControl(lowDb: 3, midDb: -2, highDb: 1),
        ),
        graphicEq: <double>[0, 4, -4, 1, 2, 3, 4, 5, 6, 7],
      ),
      audioSessionId: 1,
    );
    expect(payload.enabled, isTrue);
    expect(payload.eq['preampDb'], -2);
    expect(
      payload.graphicEq,
      <double>[0, 4, -4, 1, 2, 3, 4, 5, 6, 7],
    );
  });

  test('preamp alone activates the dynamics/equalizer chain', () {
    final LiteAudioPayload payload = buildLiteAudioPayload(
      const LiteAudioConfig(
        eq: LiteEqualizerConfig(enabled: true, preampDb: -6),
      ),
      audioSessionId: 2,
    );
    expect(payload.enabled, isTrue);
    expect(payload.eq['enabled'], isTrue);
  });

  test('narrow stereo width activates dry-only FX', () {
    final LiteAudioPayload payload = buildLiteAudioPayload(
      const LiteAudioConfig(
        fx: LiteFxConfig(enabled: true, width: .5, mix: 0),
      ),
      audioSessionId: 3,
    );
    expect(payload.enabled, isTrue);
    expect(payload.fx['enabled'], isTrue);
    expect(payload.fx['width'], .5);
  });

  test('all compressor, limiter and FX values reach the backend payload', () {
    const LiteAudioConfig config = LiteAudioConfig(
      eq: LiteEqualizerConfig(enabled: true, preampDb: -3),
      compressor: LiteCompressorConfig(
        enabled: true,
        thresholdDb: -20,
        ratio: 4.5,
        attackMs: 10,
        releaseMs: 120,
        makeupGainDb: 2,
      ),
      limiter: LiteLimiterConfig(
        enabled: true,
        inputGainDb: 3,
        ceilingDb: -1,
        releaseMs: 60,
      ),
      fx: LiteFxConfig(
        enabled: true,
        balance: .2,
        tempo: 1.1,
        damp: .4,
        filterHz: 7200,
        delayMs: 300,
        size: .6,
        mix: .3,
        feedback: .4,
        width: 1.2,
      ),
    );
    final LiteAudioPayload payload = buildLiteAudioPayload(
      config,
      audioSessionId: 7,
    );
    expect(payload.compressor['thresholdDb'], -20);
    expect(payload.compressor['ratio'], 4.5);
    expect(payload.compressor['attackMs'], 10);
    expect(payload.compressor['releaseMs'], 120);
    expect(payload.compressor['makeupGainDb'], 2);
    expect(payload.limiter['inputGainDb'], 3);
    expect(payload.limiter['ceilingDb'], -1);
    expect(payload.limiter['releaseMs'], 60);
    expect(payload.fx['tempo'], 1.1);
    expect(payload.fx['filterHz'], 7200);
    expect(payload.fx['delayMs'], 300);
    expect(payload.fx['size'], .6);
    expect(payload.fx['feedback'], .4);
    expect(payload.fx['width'], 1.2);
  });

  test('extended volume and anti-clipping share one session', () {
    final LiteAudioPayload payload = buildLiteAudioPayload(
      const LiteAudioConfig(extendedVolume: 2, antlClip: true),
      audioSessionId: null,
    );
    expect(payload.requiresSession, isTrue);
    expect(payload.extendedVolumeMb, 602);
    expect(payload.limiter['enabled'], isTrue);
    expect(payload.audioSessionId, isNull);
  });

  test('convolution request requires a session even when EQ is off', () {
    final LiteAudioPayload payload = buildLiteAudioPayload(
      const LiteAudioConfig(
        convolver: LiteConvolverConfig(
          enabled: true,
          path: '/tmp/room.wav',
          displayName: 'Room',
        ),
      ),
      audioSessionId: null,
    );
    expect(payload.enabled, isTrue);
    expect(payload.requiresSession, isTrue);
    expect(payload.convolver['path'], '/tmp/room.wav');
    expect(payload.convolver['enabled'], isTrue);
  });

  test('audio restoration alone activates the payload and requires a session', () {
    final LiteAudioPayload payload = buildLiteAudioPayload(
      const LiteAudioConfig(
        audioRestoration: LiteAudioRestorationConfig(enabled: true),
      ),
      audioSessionId: null,
    );
    expect(payload.enabled, isTrue);
    expect(payload.requiresSession, isTrue);
    expect(payload.audioRestorationEnabled, isTrue);
    expect(payload.toJson()['audioRestorationEnabled'], isTrue);
  });
}
