// [file] lite_audio_dsp.dart - 区块索引: [lite-audio-payload] [volume-boost-mb]
library;

import 'dart:math' as math;

import 'lite_audio_models.dart';

// [lite-audio-payload] LiteAudioPayload
class LiteAudioPayload {
  const LiteAudioPayload({
    required this.enabled,
    required this.audioSessionId,
    required this.eq,
    required this.graphicEq,
    required this.parametricEq,
    required this.compressor,
    required this.limiter,
    required this.fx,
    required this.convolver,
    required this.extendedVolumeMb,
    required this.audioRestorationEnabled,
  });

  final bool enabled;
  final int? audioSessionId;
  final Map<String, Object?> eq;
  final List<double> graphicEq;
  final List<Map<String, Object?>> parametricEq;
  final Map<String, Object?> compressor;
  final Map<String, Object?> limiter;
  final Map<String, Object?> fx;
  final Map<String, Object?> convolver;
  final int extendedVolumeMb;
  final bool audioRestorationEnabled;

  bool get requiresSession =>
      enabled ||
      extendedVolumeMb > 0 ||
      audioRestorationEnabled ||
      convolver['enabled'] == true;

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'audioSessionId': audioSessionId,
    'eq': eq,
    'graphicEq': graphicEq,
    'parametricEq': parametricEq,
    'compressor': compressor,
    'limiter': limiter,
    'fx': fx,
    'convolver': convolver,
    'extendedVolumeMb': extendedVolumeMb,
    'audioRestorationEnabled': audioRestorationEnabled,
  };
}

LiteAudioPayload buildLiteAudioPayload(
  LiteAudioConfig config, {
  required int? audioSessionId,
}) {
  final bool eqActive = config.eq.enabled;
  final bool hasGraphicBands = config.graphicEq.any(
    (double gain) => gain.abs() > .01,
  );
  final bool hasTone =
      config.eq.tone.lowDb.abs() > .01 ||
      config.eq.tone.midDb.abs() > .01 ||
      config.eq.tone.highDb.abs() > .01;
  final bool hasPreamp = config.eq.preampDb.abs() > .01;
  final LiteAutoEqProfile? autoEq = config.eq.autoEq;
  final bool eqEnabled =
      eqActive &&
      (hasGraphicBands ||
          hasTone ||
          hasPreamp ||
          autoEq?.bands.isNotEmpty == true);
  final bool dynamics = config.compressor.enabled || config.limiter.enabled;
  final bool fxEnabled =
      config.fx.enabled &&
      (config.fx.balance.abs() > .01 ||
          config.fx.mix > .01 ||
          (config.fx.width - 1).abs() > .01);
  final bool enabled =
      eqEnabled ||
      dynamics ||
      fxEnabled ||
      config.convolver.enabled ||
      config.antlClip ||
      config.extendedVolume > 1 ||
      config.audioRestoration.enabled;
  final LiteLimiterConfig limiter = config.antlClip
      ? config.limiter.copyWith(enabled: true)
      : config.limiter;

  return LiteAudioPayload(
    enabled: enabled,
    audioSessionId: audioSessionId,
    eq: config.eq.copyWith(enabled: eqEnabled).toJson(),
    // tone 已完整保存在 eq.tone 中，由 DSP 端统一映射到 80/1k/12k；
    // graphicEq 必须保持原始 10 段顺序，否则频段索引会整体错位。
    graphicEq: config.graphicEq,
    parametricEq: <Map<String, Object?>>[
      if (autoEq != null)
        for (final LiteParametricEqBand band in autoEq.bands) band.toJson(),
    ],
    compressor: config.compressor.toJson(),
    limiter: limiter.toJson(),
    fx: config.fx.toJson(),
    convolver: config.convolver.toJson(),
    extendedVolumeMb: volumeBoostMb(config.extendedVolume),
    audioRestorationEnabled: config.audioRestoration.enabled,
  );
}

// [volume-boost-mb] volumeBoostMb
int volumeBoostMb(double volume) {
  if (volume <= 1) return 0;
  final double db = 20 * math.log(volume.clamp(1, 2)) / math.ln10;
  return (db * 100).round();
}
