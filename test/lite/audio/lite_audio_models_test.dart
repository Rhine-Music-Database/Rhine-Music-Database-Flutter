import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_models.dart';

void main() {
  group('LiteAudioConfig', () {
    test('uses upstream-compatible defaults', () {
      const LiteAudioConfig config = LiteAudioConfig();
      expect(config.engine, LiteAudioEngine.androidManaged);
      expect(config.eq.enabled, isFalse);
      expect(config.eq.preampDb, 0);
      expect(config.eq.tone, const LiteToneControl());
      expect(config.graphicEq, List<double>.filled(10, 0));
      expect(config.compressor.thresholdDb, -18);
      expect(config.compressor.ratio, 3);
      expect(config.compressor.attackMs, 12);
      expect(config.compressor.releaseMs, 140);
      expect(config.limiter.ceilingDb, -0.8);
      expect(config.fx.tempo, 1);
      expect(config.fx.damp, 0.35);
      expect(config.fx.filterHz, 6800);
      expect(config.fx.delayMs, 240);
      expect(config.fx.size, 0.55);
      expect(config.fx.mix, 0.25);
      expect(config.fx.feedback, 0.35);
      expect(config.fx.width, 1);
      expect(config.convolver.mix, 1);
      expect(config.fade.durationMs, 240);
      expect(config.audioRestoration.enabled, isFalse);
      expect(config.uac2.customSampleRate, 48000);
      expect(config.uac2.customBitDepth, 24);
      expect(config.uac2.customChannels, 2);
      expect(config.uac2.dsdOutputMode, LiteDsdOutputMode.auto);
      expect(config.uac2.autoEngageUsbDac, isTrue);
    });

    test('clamps every editable range', () {
      final LiteAudioConfig config = const LiteAudioConfig().copyWith(
        eq: const LiteEqualizerConfig(
          enabled: true,
          preampDb: 99,
          tone: LiteToneControl(lowDb: -99, midDb: 99, highDb: -99),
        ),
        graphicEq: const <double>[99, -99, 0, 1, 2, 3, 4, 5, 6, 7],
        compressor: const LiteCompressorConfig(
          thresholdDb: -99,
          ratio: 99,
          attackMs: -1,
          releaseMs: 5000,
          makeupGainDb: 99,
        ),
        limiter: const LiteLimiterConfig(
          inputGainDb: 99,
          ceilingDb: 9,
          releaseMs: -5,
        ),
        fx: const LiteFxConfig(
          balance: 9,
          tempo: -1,
          filterHz: 1,
          delayMs: 9999,
          mix: 9,
          feedback: 9,
          width: 9,
        ),
        convolver: const LiteConvolverConfig(mix: 9),
        extendedVolume: 9,
        fade: const LiteFadeConfig(durationMs: 9999),
        uac2: const LiteUac2Settings(
          customSampleRate: 999999,
          customBitDepth: 99,
          customChannels: 0,
          dsdSubslotOverride: 99,
        ),
      );
      expect(config.eq.preampDb, 24);
      expect(config.eq.tone.lowDb, -20);
      expect(config.eq.tone.midDb, 20);
      expect(config.graphicEq, <double>[20, -20, 0, 1, 2, 3, 4, 5, 6, 7]);
      expect(config.compressor.thresholdDb, -36);
      expect(config.compressor.ratio, 12);
      expect(config.compressor.attackMs, 1);
      expect(config.compressor.releaseMs, 500);
      expect(config.compressor.makeupGainDb, 12);
      expect(config.limiter.inputGainDb, 12);
      expect(config.limiter.ceilingDb, -0.1);
      expect(config.limiter.releaseMs, 20);
      expect(config.fx.tempo, 0.5);
      expect(config.fx.filterHz, 200);
      expect(config.fx.delayMs, 1600);
      expect(config.fx.feedback, 0.95);
      expect(config.fx.width, 2);
      expect(config.convolver.mix, 1);
      expect(config.extendedVolume, 2);
      expect(config.fade.durationMs, 1000);
      expect(config.uac2.customSampleRate, 768000);
      expect(config.uac2.customBitDepth, 32);
      expect(config.uac2.customChannels, 1);
      expect(config.uac2.dsdSubslotOverride, 4);
    });

    test('round trips every persisted field', () {
      const LiteAudioConfig source = LiteAudioConfig(
        engine: LiteAudioEngine.usbDac,
        eq: LiteEqualizerConfig(
          enabled: true,
          preampDb: -3,
          tone: LiteToneControl(lowDb: 2, midDb: -1, highDb: 3),
          autoEq: LiteAutoEqProfile(
            id: 'autoeq_demo',
            brand: 'Demo',
            model: 'Headphone',
            measurementType: 'over-ear',
            source: 'AutoEQ',
            preampDb: -6,
            displayName: 'Demo Headphone',
            bands: <LiteParametricEqBand>[
              LiteParametricEqBand(
                frequencyHz: 105,
                gainDb: -2,
                q: .7,
                type: LiteEqBandType.lowShelf,
              ),
              LiteParametricEqBand(
                frequencyHz: 3200,
                gainDb: 3,
                q: 1.2,
                type: LiteEqBandType.peaking,
              ),
            ],
          ),
        ),
        graphicEq: <double>[1, -2, 3, 4, 5, 6, 7, 8, 9, 10],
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
          inputGainDb: 2,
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
        convolver: LiteConvolverConfig(
          enabled: true,
          path: '/tmp/room.wav',
          displayName: 'Room',
          mix: .8,
        ),
        extendedVolume: 1.4,
        antlClip: true,
        fade: LiteFadeConfig(durationMs: 320),
        audioRestoration: LiteAudioRestorationConfig(enabled: true),
        uac2: LiteUac2Settings(
          formatPreference: LiteUac2FormatPreference.custom,
          customSampleRate: 96000,
          customBitDepth: 32,
          customChannels: 2,
          customIsDop: true,
          bitPerfect: true,
          rawStream: true,
          dsdOutputMode: LiteDsdOutputMode.native,
          dsdByteOrder: LiteDsdByteOrder.bigEndian,
          dsdWireVariant: LiteDsdWireVariant.beMsb,
          dsdWireGrouping: LiteDsdWireGrouping.u32,
          dsdSubslotOverride: 4,
          tuning432Hz: true,
          experimental: true,
          autoEngageUsbDac: false,
          autoReconnect: false,
          killUsbOnQuit: false,
          developerDiagnostics: true,
        ),
      );
      expect(LiteAudioConfig.fromJson(source.toJson()), source);
    });

    test('clearing AutoEQ preserves the remaining EQ parameters', () {
      final LiteEqualizerConfig config = const LiteEqualizerConfig(
        preampDb: -4,
        autoEq: LiteAutoEqProfile(
          id: 'autoeq_demo',
          brand: 'Demo',
          model: 'Headphone',
          measurementType: 'over-ear',
          source: 'AutoEQ',
          preampDb: -6,
          bands: <LiteParametricEqBand>[],
        ),
      );
      final LiteEqualizerConfig cleared = config.copyWith(autoEq: null);
      expect(cleared.autoEq, isNull);
      expect(cleared.preampDb, -4);
    });

    test('experimental DSD controls require the experimental gate', () {
      const LiteUac2Settings gated = LiteUac2Settings(
        dsdOutputMode: LiteDsdOutputMode.native,
        dsdByteOrder: LiteDsdByteOrder.bigEndian,
        dsdWireVariant: LiteDsdWireVariant.leLsb,
        dsdWireGrouping: LiteDsdWireGrouping.u32,
        dsdSubslotOverride: 4,
        tuning432Hz: true,
      );
      final LiteUac2Settings effective = gated.effectiveDspSettings;
      expect(effective.dsdOutputMode, LiteDsdOutputMode.auto);
      expect(effective.dsdByteOrder, LiteDsdByteOrder.auto);
      expect(effective.dsdWireVariant, LiteDsdWireVariant.auto);
      expect(effective.dsdWireGrouping, LiteDsdWireGrouping.auto);
      expect(effective.dsdSubslotOverride, 0);
      expect(effective.bitPerfect, isFalse);
      expect(effective.rawStream, isFalse);
      expect(effective.tuning432Hz, isFalse);
      expect(
        gated
            .copyWith(bitPerfect: true, rawStream: true)
            .effectiveDspSettings
            .bitPerfect,
        isTrue,
      );

      final LiteUac2Settings experimental = gated
          .copyWith(experimental: true)
          .effectiveDspSettings;
      expect(experimental.dsdByteOrder, LiteDsdByteOrder.bigEndian);
      expect(experimental.dsdWireVariant, LiteDsdWireVariant.leLsb);
      expect(experimental.dsdWireGrouping, LiteDsdWireGrouping.u32);
      expect(experimental.dsdSubslotOverride, 4);
      expect(experimental.tuning432Hz, isTrue);
      expect(experimental.dsdOutputMode, LiteDsdOutputMode.forcePcm);

      final LiteUac2Settings diagnosticsOnly = gated
          .copyWith(developerDiagnostics: true)
          .effectiveDspSettings;
      expect(diagnosticsOnly.dsdByteOrder, LiteDsdByteOrder.bigEndian);
      expect(diagnosticsOnly.dsdWireVariant, LiteDsdWireVariant.leLsb);
      expect(diagnosticsOnly.dsdWireGrouping, LiteDsdWireGrouping.u32);
      expect(diagnosticsOnly.dsdSubslotOverride, 4);
      expect(
        diagnosticsOnly.tuning432Hz,
        isFalse,
        reason: 'developer diagnostics must not bypass the experimental master',
      );
      expect(
        diagnosticsOnly.dsdOutputMode,
        LiteDsdOutputMode.auto,
        reason:
            'developer diagnostics is not the experimental output-mode gate',
      );
    });

    test('432 Hz tuning takes precedence over passthrough requests', () {
      const LiteUac2Settings settings = LiteUac2Settings(
        experimental: true,
        tuning432Hz: true,
        bitPerfect: true,
        rawStream: true,
        dsdOutputMode: LiteDsdOutputMode.native,
      );
      final LiteUac2Settings effective = settings.effectiveDspSettings;
      expect(effective.tuning432Hz, isTrue);
      expect(effective.bitPerfect, isFalse);
      expect(effective.rawStream, isFalse);
      expect(effective.dsdOutputMode, LiteDsdOutputMode.forcePcm);
    });

    test('bit-perfect takes precedence over raw DSP bypass', () {
      const LiteUac2Settings settings = LiteUac2Settings(
        bitPerfect: true,
        rawStream: true,
      );
      final LiteUac2Settings effective = settings.effectiveDspSettings;
      expect(effective.bitPerfect, isTrue);
      expect(effective.rawStream, isFalse);
    });

    test('legacy partial JSON falls back to safe defaults', () {
      final LiteAudioConfig parsed = LiteAudioConfig.fromJson(<String, Object?>{
        'engine': 'lowLatency',
      });
      expect(parsed.engine, LiteAudioEngine.lowLatency);
      expect(parsed.graphicEq, List<double>.filled(10, 0));
      expect(parsed.limiter.ceilingDb, -.8);
      expect(parsed.fx.tempo, 1);
      expect(parsed.uac2.customSampleRate, 48000);
      expect(parsed.uac2.autoEngageUsbDac, isTrue);
    });

    test('migrates legacy minimum-value dynamics and FX maps', () {
      final LiteAudioConfig parsed = LiteAudioConfig.fromJson(<String, Object?>{
        'engine': 'androidManaged',
        'compressor': <String, Object?>{
          'enabled': false,
          'thresholdDb': 0,
          'ratio': 1,
          'attackMs': 1,
          'releaseMs': 20,
          'makeupGainDb': 0,
        },
        'limiter': <String, Object?>{
          'enabled': false,
          'inputGainDb': 0,
          'ceilingDb': -.1,
          'releaseMs': 20,
        },
        'fx': <String, Object?>{
          'enabled': false,
          'balance': 0,
          'tempo': .5,
          'damp': 0,
          'filterHz': 200,
          'delayMs': 10,
          'size': 0,
          'mix': 0,
          'feedback': 0,
          'width': 0,
        },
        'convolver': <String, Object?>{
          'enabled': false,
          'path': '',
          'displayName': '',
          'mix': 0,
        },
      });
      expect(parsed.compressor, const LiteCompressorConfig());
      expect(parsed.limiter, const LiteLimiterConfig());
      expect(parsed.fx, const LiteFxConfig());
      expect(parsed.convolver, const LiteConvolverConfig());
    });

    test('schema v2 preserves deliberately edited minimum values', () {
      final LiteAudioConfig parsed = LiteAudioConfig.fromJson(<String, Object?>{
        'schemaVersion': LiteAudioConfig.schemaVersion,
        'compressor': const LiteCompressorConfig(
          thresholdDb: 0,
          ratio: 1,
          attackMs: 1,
          releaseMs: 20,
        ).toJson(),
      });
      expect(parsed.compressor.thresholdDb, 0);
      expect(parsed.compressor.ratio, 1);
    });

    test('copyWith only replaces supplied values', () {
      const LiteAudioConfig source = LiteAudioConfig(
        engine: LiteAudioEngine.usbDac,
        fade: LiteFadeConfig(durationMs: 320),
      );
      final LiteAudioConfig changed = source.copyWith(antlClip: true);
      expect(changed.engine, LiteAudioEngine.usbDac);
      expect(changed.antlClip, isTrue);
      expect(changed.fade.durationMs, 320);
    });
  });

  group('UAC2 models', () {
    test('parses full device information and formats', () {
      final LiteUac2Device device = LiteUac2Device.fromMap(<String, Object?>{
        'id': 'dac',
        'name': 'Rhine DAC',
        'manufacturer': 'Rhine',
        'productName': 'DAC',
        'serial': '123',
        'vendorId': 0x1234,
        'productId': 0x5678,
        'sampleRates': <int>[44100, 96000],
        'bitDepths': <int>[16, 24],
        'channels': 2,
        'formats': <Map<String, Object?>>[
          <String, Object?>{'sampleRate': 96000, 'bitDepth': 24, 'channels': 2},
        ],
        'deviceType': 'USB DAC',
        'isExternal': true,
        'volumeFraction': 0.75,
        'volumeMode': 'system',
        'muted': false,
        'active': true,
      });
      expect(device.id, 'dac');
      expect(device.manufacturer, 'Rhine');
      expect(device.serial, '123');
      expect(device.formats.single.label, contains('96 kHz'));
      expect(device.formats.single.label, contains('24-bit'));
      expect(device.volumeMode, LiteUac2VolumeMode.system);
      expect(device.active, isTrue);
    });

    test('DSD format labels use one-bit and SACD rates', () {
      const LiteUac2AudioFormat native = LiteUac2AudioFormat(
        sampleRate: 1411200,
        bitDepth: 1,
        channels: 2,
        isNativeDsd: true,
      );
      const LiteUac2AudioFormat dop = LiteUac2AudioFormat(
        sampleRate: 352800,
        bitDepth: 24,
        channels: 2,
        isDop: true,
      );
      expect(native.rateLabel, contains('DSD256'));
      expect(native.bitDepthLabel, '1-bit');
      expect(dop.rateLabel, contains('DSD128'));
    });

    test('legacy custom DSD flags do not affect the PCM format display', () {
      const LiteUac2Settings legacy = LiteUac2Settings(
        formatPreference: LiteUac2FormatPreference.custom,
        customSampleRate: 96000,
        customBitDepth: 24,
        customChannels: 2,
        customIsDop: true,
      );
      expect(legacy.customFormat.isDop, isFalse);
      expect(legacy.customFormat.isNativeDsd, isFalse);
      expect(legacy.customFormat.sampleRate, 96000);
      expect(legacy.customFormat.bitDepth, 24);
    });

    test('DSD carrier rates are not clamped to the PCM ceiling', () {
      final LiteUac2AudioFormat nativeDsd = LiteUac2AudioFormat.fromMap(
        const <String, Object?>{
          'sampleRate': 1411200,
          'bitDepth': 1,
          'channels': 2,
          'isNativeDsd': true,
        },
      );
      final LiteUac2AudioFormat dopDsd = LiteUac2AudioFormat.fromMap(
        const <String, Object?>{
          'sampleRate': 5644800,
          'bitDepth': 24,
          'channels': 2,
          'isDop': true,
        },
      );
      final LiteUac2AudioFormat pcm = LiteUac2AudioFormat.fromMap(
        const <String, Object?>{
          'sampleRate': 1536000,
          'bitDepth': 24,
          'channels': 2,
        },
      );

      expect(nativeDsd.sampleRate, 1411200);
      expect(nativeDsd.dsdRateLabel, 'DSD256');
      expect(dopDsd.sampleRate, 5644800);
      expect(dopDsd.dsdRateLabel, 'DSD2048');
      expect(pcm.sampleRate, 768000);
    });

    test('status keeps route, volume and direct-pass state', () {
      final LiteUac2Status status = LiteUac2Status.fromMap(<String, Object?>{
        'deviceId': 'dac',
        'connected': true,
        'active': true,
        'state': 'streaming',
        'routeLabel': '系统首选 USB 路由',
        'error': 'permission denied',
        'warning': '系统混音器路径',
        'compatibilityNotice': '直通未注册',
        'currentFormat': <String, Object?>{
          'sampleRate': 96000,
          'bitDepth': 24,
          'channels': 2,
        },
        'volumeMode': 'hardware',
        'hasVolumeControl': true,
        'volumeControlWritable': false,
        'volumeFraction': .5,
        'muted': false,
        'directUsbRegistered': false,
        'usbInterfaceClaimed': false,
        'externalRoute': true,
      });
      expect(status.state, LiteUac2State.streaming);
      expect(status.routeLabel, '系统首选 USB 路由');
      expect(status.error, 'permission denied');
      expect(status.currentFormat?.label, contains('96 kHz'));
      expect(status.volumeMode, LiteUac2VolumeMode.hardware);
      expect(status.directUsbRegistered, isFalse);
      expect(status.externalRoute, isTrue);
    });

    test('engine and DSP status parse platform failures', () {
      final LiteEngineStatus engine = LiteEngineStatus.fromMap(
        <String, Object?>{
          'engine': 'lowLatency',
          'active': true,
          'lowLatency': true,
          'sessionId': 12,
        },
      );
      expect(engine.engine, LiteAudioEngine.lowLatency);
      expect(engine.sessionId, 12);
      final LiteDspStatus dsp = LiteDspStatus.fromMap(<String, Object?>{
        'sessionId': 12,
        'applied': <String>['均衡器', '限制器'],
        'skipped': <String>['卷积'],
        'message': '',
      });
      expect(dsp.active, isTrue);
      expect(dsp.applied, hasLength(2));
      expect(dsp.skipped, contains('卷积'));

      final LiteDspStatus retained = LiteDspStatus.fromMap(<String, Object?>{
        'retained': true,
      });
      expect(retained.active, isTrue);
    });
  });
}
