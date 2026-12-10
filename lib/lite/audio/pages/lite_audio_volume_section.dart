// lite_audio_volume_section.dart - 区块索引: [volume-section]
// 扩展音量与防削波、暂停淡入淡出区。

import 'dart:async';

import 'package:flutter/material.dart';

import '../../widgets/lite_controls.dart';
import '../lite_audio_dsp.dart';
import '../lite_audio_link.dart';
import '../lite_audio_models.dart';
import '../widgets/lite_audio_controls.dart';

// [volume-section]
class LiteVolumeSection extends StatelessWidget {
  const LiteVolumeSection({
    required this.link,
    required this.config,
    super.key,
  });

  final LiteAudioLink link;
  final LiteAudioConfig config;

  @override
  Widget build(BuildContext context) {
    // extendedVolume 是源级增益（1.0-2.0），boostMb 由 dsp 层换算毫贝分。
    final int boostMb = volumeBoostMb(config.extendedVolume);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const LiteSectionHeading(
          index: 'VL',
          title: '扩展',
          caption: 'GAIN / ANTI-CLIP',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: LiteSurfaceCard(
            child: Column(
              children: <Widget>[
                LiteAudioSliderRow(
                  key: const ValueKey<String>('lite-extended-volume'),
                  title: '音量增强',
                  valueLabel:
                      '${(config.extendedVolume * 100).round()}% · +${(boostMb / 100).toStringAsFixed(1)} dB',
                  value: config.extendedVolume,
                  min: 1,
                  max: 2,
                  divisions: 20,
                  onChanged: (double value) => unawaited(
                    link.update(config.copyWith(extendedVolume: value)),
                  ),
                  onChangeEnd: (_) => unawaited(link.flush()),
                ),
                LiteAudioToggleRow(
                  key: const ValueKey<String>('lite-anti-clip'),
                  title: '防止削波',
                  subtitle: 'ANTI-CLIPPING',
                  value: config.antlClip,
                  last: true,
                  onChanged: (bool value) =>
                      unawaited(link.update(config.copyWith(antlClip: value))),
                ),
              ],
            ),
          ),
        ),
        // 淡入淡出仅响应播放页/播放条的手动暂停与继续，
        // 切歌、起播和系统媒体控制不触发；0 ms 等同关闭。
        const LiteSectionHeading(
          index: 'FD',
          title: '暂停时淡入淡出',
          caption: 'MANUAL PAUSE / RESUME ONLY',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: LiteSurfaceCard(
            child: LiteAudioSliderRow(
              key: const ValueKey<String>('lite-fade-duration'),
              title: '淡入淡出时长',
              valueLabel: '${config.fade.durationMs} ms',
              value: config.fade.durationMs.toDouble(),
              min: 0,
              max: 1000,
              divisions: 40,
              onChanged: (double value) => unawaited(
                link.update(
                  config.copyWith(
                    fade: config.fade.copyWith(durationMs: value.round()),
                  ),
                ),
              ),
              onChangeEnd: (_) => unawaited(link.flush()),
            ),
          ),
        ),
      ],
    );
  }
}
