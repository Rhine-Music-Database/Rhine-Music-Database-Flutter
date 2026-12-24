// [file] lite_audio_models.dart - 区块索引: [lite-audio-engine] [lite-tone-control] [lite-auto-eq-profile] [lite-equalizer-config] [lite-compressor-config] [lite-limiter-config]
library;

const Object _unset = Object();
const bool kLiteAudioRestorationModelAvailable = bool.fromEnvironment(
  'RHINE_SOUNDEX_MODEL_AVAILABLE',
  defaultValue: false,
);

// [lite-audio-engine] LiteAudioEngine
enum LiteAudioEngine { androidManaged, lowLatency, usbDac }

class LiteEngineStatus {
  const LiteEngineStatus({
    this.engine = LiteAudioEngine.androidManaged,
    this.active = false,
    this.deviceId = '',
    this.sessionId,
    this.lowLatency = false,
    this.error = '',
    this.errorEngine,
  });

  final LiteAudioEngine engine;
  final bool active;
  final String deviceId;
  final int? sessionId;
  final bool lowLatency;
  final String error;
  final LiteAudioEngine? errorEngine;

  LiteAudioEngine? get errorTarget =>
      error.isEmpty ? null : (errorEngine ?? engine);

  factory LiteEngineStatus.fromMap(Object? value) {
    final Map<String, Object?> map = _map(value);
    return LiteEngineStatus(
      engine: LiteAudioEngine.values.firstWhere(
        (LiteAudioEngine engine) => engine.name == map['engine'],
        orElse: () => LiteAudioEngine.androidManaged,
      ),
      active: map['active'] == true,
      deviceId: _text(map['deviceId']),
      sessionId: map['sessionId'] is num
          ? (map['sessionId']! as num).toInt()
          : null,
      lowLatency: map['lowLatency'] == true,
      error: _text(map['error']),
    );
  }
}

class LiteDspStatus {
  const LiteDspStatus({
    this.sessionId,
    this.applied = const <String>[],
    this.skipped = const <String>[],
    this.message = '',
    this.retained = false,
  });

  final int? sessionId;
  final List<String> applied;
  final List<String> skipped;
  final String message;
  final bool retained;

  bool get active => applied.isNotEmpty || retained;

  factory LiteDspStatus.fromMap(Object? value) {
    final Map<String, Object?> map = _map(value);
    return LiteDspStatus(
      sessionId: map['sessionId'] is num
          ? (map['sessionId']! as num).toInt()
          : null,
      applied: _strings(map['applied']),
      skipped: _strings(map['skipped']),
      message: _text(map['message']),
      retained: map['retained'] == true,
    );
  }
}

// [lite-tone-control] LiteToneControl
class LiteToneControl {
  const LiteToneControl({this.lowDb = 0, this.midDb = 0, this.highDb = 0});

  final double lowDb;
  final double midDb;
  final double highDb;

  LiteToneControl copyWith({double? lowDb, double? midDb, double? highDb}) =>
      LiteToneControl(
        lowDb: _gain(lowDb ?? this.lowDb),
        midDb: _gain(midDb ?? this.midDb),
        highDb: _gain(highDb ?? this.highDb),
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'lowDb': lowDb,
    'midDb': midDb,
    'highDb': highDb,
  };

  factory LiteToneControl.fromJson(Map<String, Object?> map) => LiteToneControl(
    lowDb: _db(map['lowDb']),
    midDb: _db(map['midDb']),
    highDb: _db(map['highDb']),
  );

  @override
  bool operator ==(Object other) =>
      other is LiteToneControl &&
      other.lowDb == lowDb &&
      other.midDb == midDb &&
      other.highDb == highDb;

  @override
  int get hashCode => Object.hash(lowDb, midDb, highDb);
}

enum LiteEqBandType { peaking, lowShelf, highShelf }

class LiteParametricEqBand {
  const LiteParametricEqBand({
    required this.frequencyHz,
    required this.gainDb,
    required this.q,
    this.type = LiteEqBandType.peaking,
  });

  final double frequencyHz;
  final double gainDb;
  final double q;
  final LiteEqBandType type;

  factory LiteParametricEqBand.fromJson(Object? value) {
    final Map<String, Object?> map = _map(value);
    return LiteParametricEqBand(
      frequencyHz: _clamp(_db(map['frequencyHz']), 10, 24000),
      gainDb: _clamp(_db(map['gainDb']), -24, 24),
      q: _clamp(_db(map['q']), .1, 20),
      type: _enum(LiteEqBandType.values, map['type'], LiteEqBandType.peaking),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'frequencyHz': frequencyHz,
    'gainDb': gainDb,
    'q': q,
    'type': type.name,
  };

  @override
  bool operator ==(Object other) =>
      other is LiteParametricEqBand &&
      other.frequencyHz == frequencyHz &&
      other.gainDb == gainDb &&
      other.q == q &&
      other.type == type;

  @override
  int get hashCode => Object.hash(frequencyHz, gainDb, q, type);
}

// [lite-auto-eq-profile] LiteAutoEqProfile
class LiteAutoEqProfile {
  const LiteAutoEqProfile({
    required this.id,
    required this.brand,
    required this.model,
    required this.measurementType,
    required this.source,
    required this.preampDb,
    required this.bands,
    this.displayName = '',
  });

  final String id;
  final String brand;
  final String model;
  final String measurementType;
  final String source;
  final double preampDb;
  final List<LiteParametricEqBand> bands;
  final String displayName;

  String get name => displayName.isEmpty ? '$brand $model'.trim() : displayName;

  factory LiteAutoEqProfile.fromJson(Object? value) {
    final Map<String, Object?> map = _map(value);
    final List<LiteParametricEqBand> parsedBands = <LiteParametricEqBand>[
      if (map['bands'] is List)
        for (final Object? item in map['bands']! as List)
          if (item is Map) LiteParametricEqBand.fromJson(item),
    ];
    return LiteAutoEqProfile(
      id: _text(map['id']),
      brand: _text(map['brand']),
      model: _text(map['model']),
      measurementType: _text(map['measurementType']),
      source: _text(map['source']),
      preampDb: _preamp(_db(map['preampDb'])),
      bands: List<LiteParametricEqBand>.unmodifiable(parsedBands.take(31)),
      displayName: _text(map['displayName']),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'brand': brand,
    'model': model,
    'measurementType': measurementType,
    'source': source,
    'preampDb': preampDb,
    'bands': <Map<String, Object?>>[
      for (final LiteParametricEqBand band in bands) band.toJson(),
    ],
    'displayName': displayName,
  };

  @override
  bool operator ==(Object other) =>
      other is LiteAutoEqProfile &&
      other.id == id &&
      other.brand == brand &&
      other.model == model &&
      other.measurementType == measurementType &&
      other.source == source &&
      other.preampDb == preampDb &&
      other.displayName == displayName &&
      other.bands.length == bands.length &&
      other.bands.asMap().entries.every(
        (MapEntry<int, LiteParametricEqBand> entry) =>
            entry.value == bands[entry.key],
      );

  @override
  int get hashCode => Object.hash(
    id,
    brand,
    model,
    measurementType,
    source,
    preampDb,
    displayName,
    Object.hashAll(bands),
  );
}

// [lite-equalizer-config] LiteEqualizerConfig
class LiteEqualizerConfig {
  const LiteEqualizerConfig({
    this.enabled = false,
    this.preampDb = 0,
    this.tone = const LiteToneControl(),
    this.autoEq,
  });

  final bool enabled;
  final double preampDb;
  final LiteToneControl tone;
  final LiteAutoEqProfile? autoEq;

  LiteEqualizerConfig copyWith({
    bool? enabled,
    double? preampDb,
    LiteToneControl? tone,
    Object? autoEq = _unset,
  }) => LiteEqualizerConfig(
    enabled: enabled ?? this.enabled,
    preampDb: _preamp(preampDb ?? this.preampDb),
    tone: tone ?? this.tone,
    autoEq: identical(autoEq, _unset)
        ? this.autoEq
        : autoEq as LiteAutoEqProfile?,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'preampDb': preampDb,
    'tone': tone.toJson(),
    'autoEq': autoEq?.toJson(),
  };

  factory LiteEqualizerConfig.fromJson(Object? value) {
    final Map<String, Object?> map = _map(value);
    return LiteEqualizerConfig(
      enabled: map['enabled'] == true,
      preampDb: _preamp(_db(map['preampDb'])),
      tone: LiteToneControl.fromJson(_map(map['tone'])),
      autoEq: map['autoEq'] is Map
          ? LiteAutoEqProfile.fromJson(map['autoEq'])
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LiteEqualizerConfig &&
      other.enabled == enabled &&
      other.preampDb == preampDb &&
      other.tone == tone &&
      other.autoEq == autoEq;

  @override
  int get hashCode => Object.hash(enabled, preampDb, tone, autoEq);
}

// [lite-compressor-config] LiteCompressorConfig
class LiteCompressorConfig {
  const LiteCompressorConfig({
    this.enabled = false,
    this.thresholdDb = -18,
    this.ratio = 3,
    this.attackMs = 12,
    this.releaseMs = 140,
    this.makeupGainDb = 0,
  });

  final bool enabled;
  final double thresholdDb;
  final double ratio;
  final double attackMs;
  final double releaseMs;
  final double makeupGainDb;

  LiteCompressorConfig copyWith({
    bool? enabled,
    double? thresholdDb,
    double? ratio,
    double? attackMs,
    double? releaseMs,
    double? makeupGainDb,
  }) => LiteCompressorConfig(
    enabled: enabled ?? this.enabled,
    thresholdDb: _clamp(thresholdDb ?? this.thresholdDb, -36, 0),
    ratio: _clamp(ratio ?? this.ratio, 1, 12),
    attackMs: _clamp(attackMs ?? this.attackMs, 1, 100),
    releaseMs: _clamp(releaseMs ?? this.releaseMs, 20, 500),
    makeupGainDb: _clamp(makeupGainDb ?? this.makeupGainDb, -12, 12),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'thresholdDb': thresholdDb,
    'ratio': ratio,
    'attackMs': attackMs,
    'releaseMs': releaseMs,
    'makeupGainDb': makeupGainDb,
  };

  factory LiteCompressorConfig.fromJson(Object? value) {
    final Map<String, Object?> map = _map(value);
    return LiteCompressorConfig(
      enabled: map['enabled'] == true,
      thresholdDb: _clamp(
        map['thresholdDb'] is num ? _db(map['thresholdDb']) : -18,
        -36,
        0,
      ),
      ratio: _clamp(map['ratio'] is num ? _db(map['ratio']) : 3, 1, 12),
      attackMs: _clamp(
        map['attackMs'] is num ? _db(map['attackMs']) : 12,
        1,
        100,
      ),
      releaseMs: _clamp(
        map['releaseMs'] is num ? _db(map['releaseMs']) : 140,
        20,
        500,
      ),
      makeupGainDb: _clamp(_db(map['makeupGainDb']), -12, 12),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LiteCompressorConfig &&
      other.enabled == enabled &&
      other.thresholdDb == thresholdDb &&
      other.ratio == ratio &&
      other.attackMs == attackMs &&
      other.releaseMs == releaseMs &&
      other.makeupGainDb == makeupGainDb;

  @override
  int get hashCode => Object.hash(
    enabled,
    thresholdDb,
    ratio,
    attackMs,
    releaseMs,
    makeupGainDb,
  );
}

// [lite-limiter-config] LiteLimiterConfig
class LiteLimiterConfig {
  const LiteLimiterConfig({
    this.enabled = false,
    this.inputGainDb = 0,
    this.ceilingDb = -0.8,
    this.releaseMs = 80,
  });

  final bool enabled;
  final double inputGainDb;
  final double ceilingDb;
  final double releaseMs;

  LiteLimiterConfig copyWith({
    bool? enabled,
    double? inputGainDb,
    double? ceilingDb,
    double? releaseMs,
  }) => LiteLimiterConfig(
    enabled: enabled ?? this.enabled,
    inputGainDb: _clamp(inputGainDb ?? this.inputGainDb, 0, 12),
    ceilingDb: _clamp(ceilingDb ?? this.ceilingDb, -12, -0.1),
    releaseMs: _clamp(releaseMs ?? this.releaseMs, 20, 300),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'inputGainDb': inputGainDb,
    'ceilingDb': ceilingDb,
    'releaseMs': releaseMs,
  };

  factory LiteLimiterConfig.fromJson(Object? value) {
    final Map<String, Object?> map = _map(value);
    return LiteLimiterConfig(
      enabled: map['enabled'] == true,
      inputGainDb: _clamp(_db(map['inputGainDb']), 0, 12),
      ceilingDb: _clamp(
        map['ceilingDb'] is num ? _db(map['ceilingDb']) : -.8,
        -12,
        -0.1,
      ),
      releaseMs: _clamp(
        map['releaseMs'] is num ? _db(map['releaseMs']) : 80,
        20,
        300,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LiteLimiterConfig &&
      other.enabled == enabled &&
      other.inputGainDb == inputGainDb &&
      other.ceilingDb == ceilingDb &&
      other.releaseMs == releaseMs;

  @override
  int get hashCode => Object.hash(enabled, inputGainDb, ceilingDb, releaseMs);
}

class LiteFxConfig {
  const LiteFxConfig({
    this.enabled = false,
    this.balance = 0,
    this.tempo = 1,
    this.damp = .35,
    this.filterHz = 6800,
    this.delayMs = 240,
    this.size = .55,
    this.mix = .25,
    this.feedback = .35,
    this.width = 1,
  });

  final bool enabled;
  final double balance;
  final double tempo;
  final double damp;
  final double filterHz;
  final double delayMs;
  final double size;
  final double mix;
  final double feedback;
  final double width;

  LiteFxConfig copyWith({
    bool? enabled,
    double? balance,
    double? tempo,
    double? damp,
    double? filterHz,
    double? delayMs,
    double? size,
    double? mix,
    double? feedback,
    double? width,
  }) => LiteFxConfig(
    enabled: enabled ?? this.enabled,
    balance: _clamp(balance ?? this.balance, -1, 1),
    tempo: _clamp(tempo ?? this.tempo, .5, 2),
    damp: _clamp(damp ?? this.damp, 0, 1),
    filterHz: _clamp(filterHz ?? this.filterHz, 200, 18000),
    delayMs: _clamp(delayMs ?? this.delayMs, 10, 1600),
    size: _clamp(size ?? this.size, 0, 1),
    mix: _clamp(mix ?? this.mix, 0, 1),
    feedback: _clamp(feedback ?? this.feedback, 0, .95),
    width: _clamp(width ?? this.width, 0, 2),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'balance': balance,
    'tempo': tempo,
    'damp': damp,
    'filterHz': filterHz,
    'delayMs': delayMs,
    'size': size,
    'mix': mix,
    'feedback': feedback,
    'width': width,
  };

  factory LiteFxConfig.fromJson(Object? value) {
    final Map<String, Object?> map = _map(value);
    return LiteFxConfig(
      enabled: map['enabled'] == true,
      balance: _clamp(_db(map['balance']), -1, 1),
      tempo: _clamp(map['tempo'] is num ? _db(map['tempo']) : 1, .5, 2),
      damp: _clamp(map['damp'] is num ? _db(map['damp']) : .35, 0, 1),
      filterHz: _clamp(
        map['filterHz'] is num ? _db(map['filterHz']) : 6800,
        200,
        18000,
      ),
      delayMs: _clamp(
        map['delayMs'] is num ? _db(map['delayMs']) : 240,
        10,
        1600,
      ),
      size: _clamp(map['size'] is num ? _db(map['size']) : .55, 0, 1),
      mix: _clamp(map['mix'] is num ? _db(map['mix']) : .25, 0, 1),
      feedback: _clamp(
        map['feedback'] is num ? _db(map['feedback']) : .35,
        0,
        .95,
      ),
      width: _clamp(map['width'] is num ? _db(map['width']) : 1, 0, 2),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LiteFxConfig &&
      other.enabled == enabled &&
      other.balance == balance &&
      other.tempo == tempo &&
      other.damp == damp &&
      other.filterHz == filterHz &&
      other.delayMs == delayMs &&
      other.size == size &&
      other.mix == mix &&
      other.feedback == feedback &&
      other.width == width;

  @override
  int get hashCode => Object.hash(
    enabled,
    balance,
    tempo,
    damp,
    filterHz,
    delayMs,
    size,
    mix,
    feedback,
    width,
  );
}

class LiteConvolverConfig {
  const LiteConvolverConfig({
    this.enabled = false,
    this.path = '',
    this.displayName = '',
    this.mix = 1,
  });

  final bool enabled;
  final String path;
  final String displayName;
  final double mix;

  LiteConvolverConfig copyWith({
    bool? enabled,
    String? path,
    String? displayName,
    double? mix,
  }) => LiteConvolverConfig(
    enabled: enabled ?? this.enabled,
    path: path ?? this.path,
    displayName: displayName ?? this.displayName,
    mix: _clamp(mix ?? this.mix, 0, 1),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'path': path,
    'displayName': displayName,
    'mix': mix,
  };

  factory LiteConvolverConfig.fromJson(Object? value) {
    final Map<String, Object?> map = _map(value);
    return LiteConvolverConfig(
      enabled: map['enabled'] == true,
      path: _text(map['path']),
      displayName: _text(map['displayName']),
      mix: _clamp(map['mix'] is num ? _db(map['mix']) : 1, 0, 1),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LiteConvolverConfig &&
      other.enabled == enabled &&
      other.path == path &&
      other.displayName == displayName &&
      other.mix == mix;

  @override
  int get hashCode => Object.hash(enabled, path, displayName, mix);
}

class LiteFadeConfig {
  const LiteFadeConfig({this.durationMs = 240});

  final int durationMs;

  LiteFadeConfig copyWith({int? durationMs}) => LiteFadeConfig(
    durationMs: (durationMs ?? this.durationMs).clamp(0, 1000),
  );

  Map<String, Object?> toJson() => <String, Object?>{'durationMs': durationMs};

  factory LiteFadeConfig.fromJson(Object? value) => LiteFadeConfig(
    durationMs: _int(_map(value)['durationMs'], 240).clamp(0, 1000),
  );

  @override
  bool operator ==(Object other) =>
      other is LiteFadeConfig && other.durationMs == durationMs;

  @override
  int get hashCode => durationMs.hashCode;
}

class LiteAudioRestorationConfig {
  const LiteAudioRestorationConfig({this.enabled = false});

  final bool enabled;

  LiteAudioRestorationConfig copyWith({bool? enabled}) =>
      LiteAudioRestorationConfig(enabled: enabled ?? this.enabled);

  Map<String, Object?> toJson() => <String, Object?>{'enabled': enabled};

  factory LiteAudioRestorationConfig.fromJson(Object? value) =>
      LiteAudioRestorationConfig(enabled: _map(value)['enabled'] == true);

  @override
  bool operator ==(Object other) =>
      other is LiteAudioRestorationConfig && other.enabled == enabled;

  @override
  int get hashCode => enabled.hashCode;
}

enum LiteUac2FormatPreference { highestQuality, compatibility, custom }

enum LiteDsdOutputMode { auto, forcePcm, forceDop, native }

enum LiteDsdByteOrder { auto, littleEndian, bigEndian }

enum LiteDsdWireVariant { auto, beMsb, leMsb, beLsb, leLsb }

enum LiteDsdWireGrouping { auto, u32, u16, u8 }

enum LiteUac2State { idle, connecting, connected, streaming, error }

enum LiteUac2VolumeMode { system, hardware, software, unavailable }

class LiteUac2AudioFormat {
  const LiteUac2AudioFormat({
    required this.sampleRate,
    required this.bitDepth,
    required this.channels,
    this.isDop = false,
    this.isNativeDsd = false,
  });

  final int sampleRate;
  final int bitDepth;
  final int channels;
  final bool isDop;
  final bool isNativeDsd;

  bool get isDsd => isDop || isNativeDsd;

  int get dsdBitRateHz => isNativeDsd
      ? sampleRate * 8
      : isDop
      ? sampleRate * 16
      : sampleRate;

  String get dsdRateLabel {
    final int rate = dsdBitRateHz;
    if (rate >= 90316800) return 'DSD2048';
    if (rate >= 45158400) return 'DSD1024';
    if (rate >= 22579200) return 'DSD512';
    if (rate >= 11289600) return 'DSD256';
    if (rate >= 5644800) return 'DSD128';
    if (rate >= 2822400) return 'DSD64';
    return 'DSD';
  }

  String get rateLabel => isDsd
      ? '${(dsdBitRateHz / 1000000).toStringAsFixed(1)} MHz · $dsdRateLabel'
      : '${sampleRate ~/ 1000} kHz';

  String get bitDepthLabel => isDsd ? '1-bit' : '$bitDepth-bit';

  String get channelLabel => channels == 1 ? '单声道' : '$channels 声道';

  String get label => '$rateLabel · $bitDepthLabel · $channelLabel';

  factory LiteUac2AudioFormat.fromMap(Object? value) {
    final Map<String, Object?> map = _map(value);
    final bool isDop = map['isDop'] == true;
    final bool isNativeDsd = map['isNativeDsd'] == true;
    final int sampleRate = _int(map['sampleRate'], 48000);
    return LiteUac2AudioFormat(
      // DSD transports use their carrier/byte rate, which exceeds the PCM
      // 768 kHz ceiling (DoP DSD2048 = 5.6448 MHz, native = 11.2896 MHz).
      sampleRate: isDop || isNativeDsd
          ? sampleRate.clamp(8000, 11289600)
          : sampleRate.clamp(8000, 768000),
      bitDepth: _int(map['bitDepth'], 24).clamp(1, 64),
      channels: _int(map['channels'], 2).clamp(1, 32),
      isDop: isDop,
      isNativeDsd: isNativeDsd,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'sampleRate': sampleRate,
    'bitDepth': bitDepth,
    'channels': channels,
    'isDop': isDop,
    'isNativeDsd': isNativeDsd,
  };

  @override
  bool operator ==(Object other) =>
      other is LiteUac2AudioFormat &&
      other.sampleRate == sampleRate &&
      other.bitDepth == bitDepth &&
      other.channels == channels &&
      other.isDop == isDop &&
      other.isNativeDsd == isNativeDsd;

  @override
  int get hashCode =>
      Object.hash(sampleRate, bitDepth, channels, isDop, isNativeDsd);
}

class LiteUac2Settings {
  const LiteUac2Settings({
    this.formatPreference = LiteUac2FormatPreference.highestQuality,
    this.customSampleRate = 48000,
    this.customBitDepth = 24,
    this.customChannels = 2,
    this.customIsDop = false,
    this.customIsNativeDsd = false,
    this.bitPerfect = false,
    this.rawStream = false,
    this.dsdOutputMode = LiteDsdOutputMode.auto,
    this.dsdByteOrder = LiteDsdByteOrder.auto,
    this.dsdWireVariant = LiteDsdWireVariant.auto,
    this.dsdWireGrouping = LiteDsdWireGrouping.auto,
    this.dsdSubslotOverride = 0,
    this.tuning432Hz = false,
    this.experimental = false,
    this.autoEngageUsbDac = true,
    this.autoReconnect = true,
    this.killUsbOnQuit = true,
    this.developerDiagnostics = false,
  });

  final LiteUac2FormatPreference formatPreference;
  final int customSampleRate;
  final int customBitDepth;
  final int customChannels;
  final bool customIsDop;
  final bool customIsNativeDsd;
  final bool bitPerfect;
  final bool rawStream;
  final LiteDsdOutputMode dsdOutputMode;
  final LiteDsdByteOrder dsdByteOrder;
  final LiteDsdWireVariant dsdWireVariant;
  final LiteDsdWireGrouping dsdWireGrouping;
  final int dsdSubslotOverride;
  final bool tuning432Hz;
  final bool experimental;
  final bool autoEngageUsbDac;
  final bool autoReconnect;
  final bool killUsbOnQuit;
  final bool developerDiagnostics;

  bool get advancedDspControlsEnabled => experimental || developerDiagnostics;

  LiteUac2Settings get effectiveDspSettings {
    final LiteUac2Settings normalized = bitPerfect && rawStream
        ? copyWith(rawStream: false)
        : this;
    if (!advancedDspControlsEnabled) {
      return normalized.copyWith(
        dsdOutputMode: LiteDsdOutputMode.auto,
        dsdByteOrder: LiteDsdByteOrder.auto,
        dsdWireVariant: LiteDsdWireVariant.auto,
        dsdWireGrouping: LiteDsdWireGrouping.auto,
        dsdSubslotOverride: 0,
        tuning432Hz: false,
      );
    }
    // Developer diagnostics may unlock transport-level overrides, but it must
    // not override the user-facing experimental master switch.
    if (!experimental) {
      return normalized.copyWith(
        dsdOutputMode: LiteDsdOutputMode.auto,
        tuning432Hz: false,
      );
    }
    if (!tuning432Hz) return normalized;
    // 432 Hz 必须走软件重采样；它和两种 passthrough 策略及 DSD 线传
    // 不能同时成立，因此固定为 PCM decimation。
    return normalized.copyWith(
      bitPerfect: false,
      rawStream: false,
      dsdOutputMode: LiteDsdOutputMode.forcePcm,
    );
  }

  LiteUac2AudioFormat get customFormat => LiteUac2AudioFormat(
    sampleRate: customSampleRate,
    bitDepth: _pcmBitDepth(customBitDepth),
    channels: customChannels,
    // Legacy DSD flags remain readable for stored-schema compatibility, but
    // custom PCM formatting and DSD transport now have separate owners.
    isDop: false,
    isNativeDsd: false,
  );

  /// Settings that cannot change on an already-open native stream. DSP,
  /// passthrough and 432 Hz are omitted because their runtime setters already
  /// take effect without rebuilding the engine.
  String get outputConfigKey {
    final LiteUac2Settings effective = effectiveDspSettings;
    return <String>[
      formatPreference.name,
      if (formatPreference == LiteUac2FormatPreference.custom) ...<String>[
        customSampleRate.toString(),
        customFormat.bitDepth.toString(),
        customChannels.toString(),
      ],
      effective.dsdOutputMode.name,
      effective.dsdByteOrder.name,
      effective.dsdWireVariant.name,
      effective.dsdWireGrouping.name,
      effective.dsdSubslotOverride.toString(),
    ].join('|');
  }

  bool requiresOutputReloadFrom(LiteUac2Settings previous) =>
      outputConfigKey != previous.outputConfigKey;

  LiteUac2Settings copyWith({
    LiteUac2FormatPreference? formatPreference,
    int? customSampleRate,
    int? customBitDepth,
    int? customChannels,
    bool? customIsDop,
    bool? customIsNativeDsd,
    bool? bitPerfect,
    bool? rawStream,
    LiteDsdOutputMode? dsdOutputMode,
    LiteDsdByteOrder? dsdByteOrder,
    LiteDsdWireVariant? dsdWireVariant,
    LiteDsdWireGrouping? dsdWireGrouping,
    int? dsdSubslotOverride,
    bool? tuning432Hz,
    bool? experimental,
    bool? autoEngageUsbDac,
    bool? autoReconnect,
    bool? killUsbOnQuit,
    bool? developerDiagnostics,
  }) => LiteUac2Settings(
    formatPreference: formatPreference ?? this.formatPreference,
    customSampleRate: (customSampleRate ?? this.customSampleRate).clamp(
      8000,
      768000,
    ),
    customBitDepth: _pcmBitDepth(customBitDepth ?? this.customBitDepth),
    customChannels: (customChannels ?? this.customChannels).clamp(1, 32),
    customIsDop: customIsDop ?? this.customIsDop,
    customIsNativeDsd: customIsNativeDsd ?? this.customIsNativeDsd,
    bitPerfect: bitPerfect ?? this.bitPerfect,
    rawStream: rawStream ?? this.rawStream,
    dsdOutputMode: dsdOutputMode ?? this.dsdOutputMode,
    dsdByteOrder: dsdByteOrder ?? this.dsdByteOrder,
    dsdWireVariant: dsdWireVariant ?? this.dsdWireVariant,
    dsdWireGrouping: dsdWireGrouping ?? this.dsdWireGrouping,
    dsdSubslotOverride: (dsdSubslotOverride ?? this.dsdSubslotOverride).clamp(
      0,
      4,
    ),
    tuning432Hz: tuning432Hz ?? this.tuning432Hz,
    experimental: experimental ?? this.experimental,
    autoEngageUsbDac: autoEngageUsbDac ?? this.autoEngageUsbDac,
    autoReconnect: autoReconnect ?? this.autoReconnect,
    killUsbOnQuit: killUsbOnQuit ?? this.killUsbOnQuit,
    developerDiagnostics: developerDiagnostics ?? this.developerDiagnostics,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'formatPreference': formatPreference.name,
    'customSampleRate': customSampleRate,
    'customBitDepth': customBitDepth,
    'customChannels': customChannels,
    'customIsDop': customIsDop,
    'customIsNativeDsd': customIsNativeDsd,
    'bitPerfect': bitPerfect,
    'rawStream': rawStream,
    'dsdOutputMode': dsdOutputMode.name,
    'dsdByteOrder': dsdByteOrder.name,
    'dsdWireVariant': dsdWireVariant.name,
    'dsdWireGrouping': dsdWireGrouping.name,
    'dsdSubslotOverride': dsdSubslotOverride,
    'tuning432Hz': tuning432Hz,
    'experimental': experimental,
    'autoEngageUsbDac': autoEngageUsbDac,
    'autoReconnect': autoReconnect,
    'killUsbOnQuit': killUsbOnQuit,
    'developerDiagnostics': developerDiagnostics,
  };

  factory LiteUac2Settings.fromJson(Object? value) {
    final Map<String, Object?> map = _map(value);
    return LiteUac2Settings(
      formatPreference: LiteUac2FormatPreference.values.firstWhere(
        (LiteUac2FormatPreference preference) =>
            preference.name == map['formatPreference'],
        orElse: () => LiteUac2FormatPreference.highestQuality,
      ),
      customSampleRate: _int(
        map['customSampleRate'],
        48000,
      ).clamp(8000, 768000),
      customBitDepth: _pcmBitDepth(_int(map['customBitDepth'], 24)),
      customChannels: _int(map['customChannels'], 2).clamp(1, 32),
      customIsDop: map['customIsDop'] == true,
      customIsNativeDsd: map['customIsNativeDsd'] == true,
      bitPerfect: map['bitPerfect'] == true,
      rawStream: map['rawStream'] == true,
      dsdOutputMode: _enum(
        LiteDsdOutputMode.values,
        map['dsdOutputMode'],
        LiteDsdOutputMode.auto,
      ),
      dsdByteOrder: _enum(
        LiteDsdByteOrder.values,
        map['dsdByteOrder'],
        LiteDsdByteOrder.auto,
      ),
      dsdWireVariant: _enum(
        LiteDsdWireVariant.values,
        map['dsdWireVariant'],
        LiteDsdWireVariant.auto,
      ),
      dsdWireGrouping: _enum(
        LiteDsdWireGrouping.values,
        map['dsdWireGrouping'],
        LiteDsdWireGrouping.auto,
      ),
      dsdSubslotOverride: _int(map['dsdSubslotOverride'], 0).clamp(0, 4),
      tuning432Hz: map['tuning432Hz'] == true,
      experimental: map['experimental'] == true,
      autoEngageUsbDac: map['autoEngageUsbDac'] != false,
      autoReconnect: map['autoReconnect'] != false,
      killUsbOnQuit: map['killUsbOnQuit'] != false,
      developerDiagnostics: map['developerDiagnostics'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LiteUac2Settings &&
      other.formatPreference == formatPreference &&
      other.customSampleRate == customSampleRate &&
      other.customBitDepth == customBitDepth &&
      other.customChannels == customChannels &&
      other.customIsDop == customIsDop &&
      other.customIsNativeDsd == customIsNativeDsd &&
      other.bitPerfect == bitPerfect &&
      other.rawStream == rawStream &&
      other.dsdOutputMode == dsdOutputMode &&
      other.dsdByteOrder == dsdByteOrder &&
      other.dsdWireVariant == dsdWireVariant &&
      other.dsdWireGrouping == dsdWireGrouping &&
      other.dsdSubslotOverride == dsdSubslotOverride &&
      other.tuning432Hz == tuning432Hz &&
      other.experimental == experimental &&
      other.autoEngageUsbDac == autoEngageUsbDac &&
      other.autoReconnect == autoReconnect &&
      other.killUsbOnQuit == killUsbOnQuit &&
      other.developerDiagnostics == developerDiagnostics;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    formatPreference,
    customSampleRate,
    customBitDepth,
    customChannels,
    customIsDop,
    customIsNativeDsd,
    bitPerfect,
    rawStream,
    dsdOutputMode,
    dsdByteOrder,
    dsdWireVariant,
    dsdWireGrouping,
    dsdSubslotOverride,
    tuning432Hz,
    experimental,
    autoEngageUsbDac,
    autoReconnect,
    killUsbOnQuit,
    developerDiagnostics,
  ]);
}

class LiteAudioConfig {
  static const int schemaVersion = 4;
  static const int _legacyDefaultsSchemaVersion = 2;
  static const int graphicBandCount = 10;
  static const List<double> defaultGraphicFrequenciesHz = <double>[
    32,
    64,
    125,
    250,
    500,
    1000,
    2000,
    4000,
    8000,
    16000,
  ];

  const LiteAudioConfig({
    this.engine = LiteAudioEngine.androidManaged,
    this.eq = const LiteEqualizerConfig(),
    this.graphicEq = const <double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.compressor = const LiteCompressorConfig(),
    this.limiter = const LiteLimiterConfig(),
    this.fx = const LiteFxConfig(),
    this.convolver = const LiteConvolverConfig(),
    this.extendedVolume = 1,
    this.antlClip = false,
    this.fade = const LiteFadeConfig(),
    this.audioRestoration = const LiteAudioRestorationConfig(),
    this.uac2 = const LiteUac2Settings(),
  });

  final LiteAudioEngine engine;
  final LiteEqualizerConfig eq;
  final List<double> graphicEq;
  final LiteCompressorConfig compressor;
  final LiteLimiterConfig limiter;
  final LiteFxConfig fx;
  final LiteConvolverConfig convolver;
  final double extendedVolume;
  final bool antlClip;
  final LiteFadeConfig fade;
  final LiteAudioRestorationConfig audioRestoration;
  final LiteUac2Settings uac2;

  /// Engine API choice and DAC stream geometry require a native output rebuild.
  /// EQ, dynamics, FX, passthrough and tuning remain real-time setters.
  bool requiresOutputReloadFrom(LiteAudioConfig previous) =>
      engine != previous.engine || uac2.requiresOutputReloadFrom(previous.uac2);

  LiteAudioConfig copyWith({
    LiteAudioEngine? engine,
    LiteEqualizerConfig? eq,
    List<double>? graphicEq,
    LiteCompressorConfig? compressor,
    LiteLimiterConfig? limiter,
    LiteFxConfig? fx,
    LiteConvolverConfig? convolver,
    double? extendedVolume,
    bool? antlClip,
    LiteFadeConfig? fade,
    LiteAudioRestorationConfig? audioRestoration,
    LiteUac2Settings? uac2,
  }) => LiteAudioConfig(
    engine: engine ?? this.engine,
    eq: eq == null
        ? this.eq
        : LiteEqualizerConfig(
            enabled: eq.enabled,
            preampDb: _preamp(eq.preampDb),
            tone: LiteToneControl(
              lowDb: _gain(eq.tone.lowDb),
              midDb: _gain(eq.tone.midDb),
              highDb: _gain(eq.tone.highDb),
            ),
            autoEq: eq.autoEq,
          ),
    graphicEq: _graphicBands(graphicEq ?? this.graphicEq),
    compressor: compressor == null
        ? this.compressor
        : LiteCompressorConfig(
            enabled: compressor.enabled,
            thresholdDb: _clamp(compressor.thresholdDb, -36, 0),
            ratio: _clamp(compressor.ratio, 1, 12),
            attackMs: _clamp(compressor.attackMs, 1, 100),
            releaseMs: _clamp(compressor.releaseMs, 20, 500),
            makeupGainDb: _clamp(compressor.makeupGainDb, -12, 12),
          ),
    limiter: limiter == null
        ? this.limiter
        : LiteLimiterConfig(
            enabled: limiter.enabled,
            inputGainDb: _clamp(limiter.inputGainDb, 0, 12),
            ceilingDb: _clamp(limiter.ceilingDb, -12, -0.1),
            releaseMs: _clamp(limiter.releaseMs, 20, 300),
          ),
    fx: fx == null
        ? this.fx
        : LiteFxConfig(
            enabled: fx.enabled,
            balance: _clamp(fx.balance, -1, 1),
            tempo: _clamp(fx.tempo, .5, 2),
            damp: _clamp(fx.damp, 0, 1),
            filterHz: _clamp(fx.filterHz, 200, 18000),
            delayMs: _clamp(fx.delayMs, 10, 1600),
            size: _clamp(fx.size, 0, 1),
            mix: _clamp(fx.mix, 0, 1),
            feedback: _clamp(fx.feedback, 0, .95),
            width: _clamp(fx.width, 0, 2),
          ),
    convolver: convolver == null
        ? this.convolver
        : LiteConvolverConfig(
            enabled: convolver.enabled,
            path: convolver.path,
            displayName: convolver.displayName,
            mix: _clamp(convolver.mix, 0, 1),
          ),
    extendedVolume: _clamp(extendedVolume ?? this.extendedVolume, 1, 2),
    antlClip: antlClip ?? this.antlClip,
    fade: fade == null
        ? this.fade
        : LiteFadeConfig(durationMs: fade.durationMs.clamp(0, 1000)),
    audioRestoration: audioRestoration ?? this.audioRestoration,
    uac2: LiteUac2Settings.fromJson((uac2 ?? this.uac2).toJson()),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': schemaVersion,
    'engine': engine.name,
    'eq': eq.toJson(),
    'graphicEq': graphicEq,
    'compressor': compressor.toJson(),
    'limiter': limiter.toJson(),
    'fx': fx.toJson(),
    'convolver': convolver.toJson(),
    'extendedVolume': extendedVolume,
    'antiClip': antlClip,
    'fade': fade.toJson(),
    'audioRestoration': audioRestoration.toJson(),
    'uac2': uac2.toJson(),
  };

  factory LiteAudioConfig.fromJson(Object? value) {
    final Map<String, Object?> map = _map(value);
    final int version = _int(map['schemaVersion'], 0);
    final LiteCompressorConfig compressor = LiteCompressorConfig.fromJson(
      map['compressor'],
    );
    final LiteLimiterConfig limiter = LiteLimiterConfig.fromJson(
      map['limiter'],
    );
    final LiteFxConfig fx = LiteFxConfig.fromJson(map['fx']);
    final LiteConvolverConfig convolver = LiteConvolverConfig.fromJson(
      map['convolver'],
    );
    return LiteAudioConfig(
      engine: LiteAudioEngine.values.firstWhere(
        (LiteAudioEngine engine) => engine.name == map['engine'],
        orElse: () => LiteAudioEngine.androidManaged,
      ),
      eq: LiteEqualizerConfig.fromJson(map['eq']),
      graphicEq: _graphicBands(<double>[
        for (final Object? item
            in (map['graphicEq'] as List<Object?>? ?? <Object?>[]))
          _db(item),
      ]),
      compressor:
          version < _legacyDefaultsSchemaVersion &&
              _legacyCompressor(compressor)
          ? const LiteCompressorConfig()
          : compressor,
      limiter: version < _legacyDefaultsSchemaVersion && _legacyLimiter(limiter)
          ? const LiteLimiterConfig()
          : limiter,
      fx: version < _legacyDefaultsSchemaVersion && _legacyFx(fx)
          ? const LiteFxConfig()
          : fx,
      convolver:
          version < _legacyDefaultsSchemaVersion && _legacyConvolver(convolver)
          ? const LiteConvolverConfig()
          : convolver,
      extendedVolume: _clamp(_db(map['extendedVolume']), 1, 2),
      antlClip: map['antiClip'] == true,
      fade: LiteFadeConfig.fromJson(map['fade']),
      audioRestoration: LiteAudioRestorationConfig.fromJson(
        map['audioRestoration'],
      ),
      uac2: LiteUac2Settings.fromJson(map['uac2']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LiteAudioConfig &&
      other.engine == engine &&
      other.eq == eq &&
      other.graphicEq.length == graphicEq.length &&
      other.compressor == compressor &&
      other.limiter == limiter &&
      other.fx == fx &&
      other.convolver == convolver &&
      other.extendedVolume == extendedVolume &&
      other.antlClip == antlClip &&
      other.fade == fade &&
      other.audioRestoration == audioRestoration &&
      other.uac2 == uac2 &&
      other.graphicEq.asMap().entries.every(
        (MapEntry<int, double> entry) => entry.value == graphicEq[entry.key],
      );

  @override
  int get hashCode => Object.hash(
    engine,
    eq,
    Object.hashAll(graphicEq),
    compressor,
    limiter,
    fx,
    convolver,
    extendedVolume,
    antlClip,
    fade,
    audioRestoration,
    uac2,
  );
}

class LiteUac2Device {
  const LiteUac2Device({
    required this.id,
    this.name = '',
    this.manufacturer = '',
    this.productName = '',
    this.serial = '',
    this.vendorId = 0,
    this.productId = 0,
    this.sampleRates = const <int>[],
    this.bitDepths = const <int>[],
    this.channels = 2,
    this.formats = const <LiteUac2AudioFormat>[],
    this.deviceType = 'USB',
    this.isExternal = true,
    this.volumeFraction,
    this.volumeMode = LiteUac2VolumeMode.unavailable,
    this.muted = false,
    this.hasPermission = false,
    this.active = false,
  });

  final String id;
  final String name;
  final String manufacturer;
  final String productName;
  final String serial;
  final int vendorId;
  final int productId;
  final List<int> sampleRates;
  final List<int> bitDepths;
  final int channels;
  final List<LiteUac2AudioFormat> formats;
  final String deviceType;
  final bool isExternal;
  final double? volumeFraction;
  final LiteUac2VolumeMode volumeMode;
  final bool muted;
  final bool hasPermission;
  final bool active;

  factory LiteUac2Device.fromMap(Object? value) {
    if (value is LiteUac2Device) return value;
    final Map<String, Object?> map = _map(value);
    final List<LiteUac2AudioFormat> parsedFormats = <LiteUac2AudioFormat>[
      if (map['formats'] is List)
        for (final Object? item in map['formats']! as List)
          if (item is Map) LiteUac2AudioFormat.fromMap(item),
    ];
    final List<int> rates = _ints(map['sampleRates']);
    final List<int> depths = _ints(map['bitDepths']);
    final int parsedChannels = _int(map['channels'], 2).clamp(1, 32);
    final List<LiteUac2AudioFormat> fallbackFormats = parsedFormats.isEmpty
        ? <LiteUac2AudioFormat>[
            for (final int rate in rates.isEmpty ? const <int>[48000] : rates)
              for (final int depth in depths.isEmpty ? const <int>[24] : depths)
                LiteUac2AudioFormat(
                  sampleRate: rate,
                  bitDepth: depth,
                  channels: parsedChannels,
                ),
          ]
        : parsedFormats;
    return LiteUac2Device(
      id: _text(map['id']),
      name: _text(map['name']),
      manufacturer: _text(map['manufacturer']),
      productName: _text(map['productName']),
      serial: _text(map['serial']),
      vendorId: _int(map['vendorId'], 0),
      productId: _int(map['productId'], 0),
      sampleRates: rates,
      bitDepths: depths,
      channels: parsedChannels,
      formats: fallbackFormats,
      deviceType: _textOr(map['deviceType'], 'USB'),
      isExternal: map['isExternal'] != false,
      volumeFraction: _optionalFraction(map['volumeFraction']),
      volumeMode: _enum(
        LiteUac2VolumeMode.values,
        map['volumeMode'],
        LiteUac2VolumeMode.unavailable,
      ),
      muted: map['muted'] == true,
      hasPermission: map['hasPermission'] == true,
      active: map['active'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LiteUac2Device &&
      other.id == id &&
      other.name == name &&
      other.manufacturer == manufacturer &&
      other.productName == productName &&
      other.serial == serial &&
      other.vendorId == vendorId &&
      other.productId == productId &&
      other.sampleRates.length == sampleRates.length &&
      other.bitDepths.length == bitDepths.length &&
      other.channels == channels &&
      other.formats.length == formats.length &&
      other.deviceType == deviceType &&
      other.isExternal == isExternal &&
      other.volumeFraction == volumeFraction &&
      other.volumeMode == volumeMode &&
      other.muted == muted &&
      other.hasPermission == hasPermission &&
      other.active == active &&
      other.sampleRates.asMap().entries.every(
        (MapEntry<int, int> entry) => entry.value == sampleRates[entry.key],
      ) &&
      other.bitDepths.asMap().entries.every(
        (MapEntry<int, int> entry) => entry.value == bitDepths[entry.key],
      ) &&
      other.formats.asMap().entries.every(
        (MapEntry<int, LiteUac2AudioFormat> entry) =>
            entry.value == formats[entry.key],
      );

  @override
  int get hashCode => Object.hash(
    id,
    name,
    manufacturer,
    productName,
    serial,
    vendorId,
    productId,
    Object.hashAll(sampleRates),
    Object.hashAll(bitDepths),
    channels,
    Object.hashAll(formats),
    deviceType,
    isExternal,
    volumeFraction,
    volumeMode,
    muted,
    hasPermission,
    active,
  );
}

class LiteUac2Status {
  const LiteUac2Status({
    this.deviceId = '',
    this.connected = false,
    this.active = false,
    this.error = '',
    this.state = LiteUac2State.idle,
    this.routeLabel = '',
    this.warning = '',
    this.compatibilityNotice = '',
    this.currentFormat,
    this.volumeMode = LiteUac2VolumeMode.unavailable,
    this.hasVolumeControl = false,
    this.volumeControlWritable = false,
    this.volumeFraction,
    this.muted,
    this.directUsbRegistered = false,
    this.usbInterfaceClaimed = false,
    this.externalRoute = false,
  });

  static const LiteUac2Status disconnected = LiteUac2Status();

  LiteUac2Status copyWith({
    String? deviceId,
    bool? connected,
    bool? active,
    String? error,
    LiteUac2State? state,
    String? routeLabel,
    String? warning,
    String? compatibilityNotice,
    LiteUac2AudioFormat? currentFormat,
    LiteUac2VolumeMode? volumeMode,
    bool? hasVolumeControl,
    bool? volumeControlWritable,
    double? volumeFraction,
    bool? muted,
    bool? directUsbRegistered,
    bool? usbInterfaceClaimed,
    bool? externalRoute,
  }) => LiteUac2Status(
    deviceId: deviceId ?? this.deviceId,
    connected: connected ?? this.connected,
    active: active ?? this.active,
    error: error ?? this.error,
    state: state ?? this.state,
    routeLabel: routeLabel ?? this.routeLabel,
    warning: warning ?? this.warning,
    compatibilityNotice: compatibilityNotice ?? this.compatibilityNotice,
    currentFormat: currentFormat ?? this.currentFormat,
    volumeMode: volumeMode ?? this.volumeMode,
    hasVolumeControl: hasVolumeControl ?? this.hasVolumeControl,
    volumeControlWritable: volumeControlWritable ?? this.volumeControlWritable,
    volumeFraction: volumeFraction ?? this.volumeFraction,
    muted: muted ?? this.muted,
    directUsbRegistered: directUsbRegistered ?? this.directUsbRegistered,
    usbInterfaceClaimed: usbInterfaceClaimed ?? this.usbInterfaceClaimed,
    externalRoute: externalRoute ?? this.externalRoute,
  );

  final String deviceId;
  final bool connected;
  final bool active;
  final String error;
  final LiteUac2State state;
  final String routeLabel;
  final String warning;
  final String compatibilityNotice;
  final LiteUac2AudioFormat? currentFormat;
  final LiteUac2VolumeMode volumeMode;
  final bool hasVolumeControl;
  final bool volumeControlWritable;
  final double? volumeFraction;
  final bool? muted;
  final bool directUsbRegistered;
  final bool usbInterfaceClaimed;
  final bool externalRoute;

  /// The direct route still owns resources even when its health is error/fallback.
  bool get routeHeld =>
      active || directUsbRegistered || usbInterfaceClaimed || externalRoute;

  factory LiteUac2Status.fromMap(Object? value) {
    final Map<String, Object?> map = _map(value);
    final bool active = map['active'] == true;
    final bool connected = map['connected'] == true;
    return LiteUac2Status(
      deviceId: _text(map['deviceId']),
      connected: connected,
      active: active,
      error: _text(map['error']),
      state: _enum(
        LiteUac2State.values,
        map['state'],
        active
            ? LiteUac2State.streaming
            : connected
            ? LiteUac2State.connected
            : LiteUac2State.idle,
      ),
      routeLabel: _text(map['routeLabel']),
      warning: _text(map['warning']),
      compatibilityNotice: _text(map['compatibilityNotice']),
      currentFormat: map['currentFormat'] is Map
          ? LiteUac2AudioFormat.fromMap(map['currentFormat'])
          : null,
      volumeMode: _enum(
        LiteUac2VolumeMode.values,
        map['volumeMode'],
        LiteUac2VolumeMode.unavailable,
      ),
      hasVolumeControl: map['hasVolumeControl'] == true,
      volumeControlWritable: map['volumeControlWritable'] == true,
      volumeFraction: _optionalFraction(map['volumeFraction']),
      muted: map['muted'] is bool ? map['muted']! as bool : null,
      directUsbRegistered: map['directUsbRegistered'] == true,
      usbInterfaceClaimed: map['usbInterfaceClaimed'] == true,
      externalRoute: map['externalRoute'] == true,
    );
  }

  String get stateLabel => switch (state) {
    LiteUac2State.idle => '未连接',
    LiteUac2State.connecting => '连接中',
    LiteUac2State.connected => '已连接',
    LiteUac2State.streaming => '输出中',
    LiteUac2State.error => '错误',
  };

  @override
  bool operator ==(Object other) =>
      other is LiteUac2Status &&
      other.deviceId == deviceId &&
      other.connected == connected &&
      other.active == active &&
      other.error == error &&
      other.state == state &&
      other.routeLabel == routeLabel &&
      other.warning == warning &&
      other.compatibilityNotice == compatibilityNotice &&
      other.currentFormat == currentFormat &&
      other.volumeMode == volumeMode &&
      other.hasVolumeControl == hasVolumeControl &&
      other.volumeControlWritable == volumeControlWritable &&
      other.volumeFraction == volumeFraction &&
      other.muted == muted &&
      other.directUsbRegistered == directUsbRegistered &&
      other.usbInterfaceClaimed == usbInterfaceClaimed &&
      other.externalRoute == externalRoute;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    deviceId,
    connected,
    active,
    error,
    state,
    routeLabel,
    warning,
    compatibilityNotice,
    currentFormat,
    volumeMode,
    hasVolumeControl,
    volumeControlWritable,
    volumeFraction,
    muted,
    directUsbRegistered,
    usbInterfaceClaimed,
    externalRoute,
  ]);
}

double _db(Object? value) => value is num ? value.toDouble() : 0;

/// PCM DAC formats accepted by the Android direct path. Keep the model's
/// persisted value executable instead of accepting 1..64 and letting the
/// native layer silently rewrite it to a different depth.
int _pcmBitDepth(int value) {
  const List<int> valid = <int>[16, 24, 32];
  if (valid.contains(value)) return value;
  return valid.reduce((int best, int candidate) {
    final int bestDistance = (value - best).abs();
    final int candidateDistance = (value - candidate).abs();
    if (candidateDistance < bestDistance) return candidate;
    if (candidateDistance == bestDistance && candidate < best) return candidate;
    return best;
  });
}

double _clamp(double value, double min, double max) =>
    value.clamp(min, max).toDouble();

double _gain(double value) => _clamp(value, -20, 20);

double _preamp(double value) => _clamp(value, -24, 24);

List<double> _graphicBands(List<double> values) => List<double>.generate(
  LiteAudioConfig.graphicBandCount,
  (int index) => index < values.length ? _gain(values[index]) : 0,
  growable: false,
);

int _int(Object? value, int fallback) =>
    value is num ? value.toInt() : fallback;

double? _optionalFraction(Object? value) =>
    value is num ? _clamp(value.toDouble(), 0, 1) : null;

List<int> _ints(Object? value) => <int>[
  if (value is List)
    for (final Object? item in value)
      if (item is num) item.toInt(),
];

List<String> _strings(Object? value) => <String>[
  if (value is List)
    for (final Object? item in value)
      if (item is String && item.isNotEmpty) item,
];

String _text(Object? value) => value is String ? value : '';

String _textOr(Object? value, String fallback) =>
    value is String && value.isNotEmpty ? value : fallback;

bool _legacyCompressor(LiteCompressorConfig value) =>
    !value.enabled &&
    value.thresholdDb == 0 &&
    value.ratio == 1 &&
    value.attackMs == 1 &&
    value.releaseMs == 20 &&
    value.makeupGainDb == 0;

bool _legacyLimiter(LiteLimiterConfig value) =>
    !value.enabled &&
    value.inputGainDb == 0 &&
    value.ceilingDb == -.1 &&
    value.releaseMs == 20;

bool _legacyFx(LiteFxConfig value) =>
    !value.enabled &&
    value.balance == 0 &&
    value.tempo == .5 &&
    value.damp == 0 &&
    value.filterHz == 200 &&
    value.delayMs == 10 &&
    value.size == 0 &&
    value.mix == 0 &&
    value.feedback == 0 &&
    value.width == 0;

bool _legacyConvolver(LiteConvolverConfig value) =>
    !value.enabled &&
    value.path.isEmpty &&
    value.displayName.isEmpty &&
    value.mix == 0;

T _enum<T extends Enum>(List<T> values, Object? value, T fallback) {
  for (final T item in values) {
    if (item.name == value) return item;
  }
  return fallback;
}

Map<String, Object?> _map(Object? value) => value is Map
    ? <String, Object?>{
        for (final MapEntry<Object?, Object?> entry in value.entries)
          if (entry.key is String) entry.key! as String: entry.value,
      }
    : <String, Object?>{};
