// lite_audio_engine_section.dart - 区块索引: [engine-section] [engine-row]
// 播放引擎选择区：系统托管 / 低延迟 / USB DAC。

import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/lite_theme.dart';
import '../../widgets/lite_controls.dart';
import '../lite_audio_link.dart';
import '../lite_audio_models.dart';
import '../widgets/lite_audio_controls.dart';

// [engine-section]
class LiteEngineSection extends StatelessWidget {
  const LiteEngineSection({
    required this.link,
    required this.config,
    super.key,
  });

  final LiteAudioLink link;
  final LiteAudioConfig config;

  // 引擎选项表：(引擎, 标题, 英文说明, 描述)，UI 文案集中在此便于改写。
  static const List<(LiteAudioEngine, String, String, String)> _engines =
      <(LiteAudioEngine, String, String, String)>[
        (
          LiteAudioEngine.androidManaged,
          '默认',
          'Default / Auto',
          'Flick Rust 解码后经 Oboe 交给 Android 音频混音器，兼容性最好',
        ),
        (
          LiteAudioEngine.lowLatency,
          '低延迟',
          'RUST / AAUDIO LOW LATENCY',
          '优先使用 AAudio，失败时自动回退',
        ),
        (
          LiteAudioEngine.usbDac,
          'DAC',
          'USB DAC / UAC2 ISOCHRONOUS',
          '选择后自动申请 USB 权限并切换',
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final LiteEngineStatus status = link.engineStatus;
    final LiteAudioEngine? errorEngine = status.errorTarget;
    final LiteDspStatus dsp = link.dspStatus;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // const SizedBox(height: 20),
        // LiteAudioStatusLine(
        // text:
        //       '${_engineName(status.engine)} · ${status.lowLatency ? 'AAudio 低延迟' : '自适应输出'}'
        //       '${link.uac2Status.active ? ' · ${link.uac2Status.routeLabel}' : ''}'
        //       '${link.uac2Status.currentFormat == null ? '' : ' · ${link.uac2Status.currentFormat!.label}'}',
        // ),
        if (dsp.active || dsp.skipped.isNotEmpty)
          const LiteSectionHeading(
            index: 'EN',
            title: '播放引擎',
            caption: 'ENGINE',
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: LiteSurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (final (
                      LiteAudioEngine engine,
                      String title,
                      String caption,
                      String description,
                    )
                    in _engines)
                  LiteEngineRow(
                    key: ValueKey<String>('lite-engine-${engine.name}'),
                    engine: engine,
                    title: title,
                    caption: caption,
                    description: description,
                    selected: config.engine == engine,
                    status: config.engine == engine ? status : null,
                    error: errorEngine == engine ? status.error : '',
                    last: engine == _engines.last.$1,
                    onSelect: () => unawaited(link.selectEngine(engine)),
                  ),
              ],
            ),
          ),
        ),
        const LiteSectionHeading(
          index: 'AR',
          title: '音频重构',
          caption: 'SOUNDEX / HIGH-BAND',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: LiteSurfaceCard(
            child: LiteAudioToggleRow(
              key: const ValueKey<String>('lite-audio-restoration-toggle'),
              title: '高频重构',
              subtitle: 'SOUNDEX RECONSTRUCTION',
              description: !link.restorationModelAvailable
                  ? '当前构建未包含音频重构模型，开关已锁定为关闭'
                  : (config.uac2.bitPerfect || config.uac2.rawStream)
                  ? '重建有损音频缺失的 16–24 kHz 频段；Bit-perfect/原始流会旁路软件 DSP'
                  : '重建有损音频缺失的 16–24 kHz 频段；仅在使用 DAC 独占直传且输出不低于 48 kHz/24-bit 时生效',
              value:
                  config.audioRestoration.enabled &&
                  link.restorationModelAvailable,
              enabled: link.restorationModelAvailable,
              last: true,
              onChanged: (bool enabled) {
                if (!link.restorationModelAvailable) return;
                unawaited(
                  link.update(
                    config.copyWith(
                      audioRestoration: config.audioRestoration.copyWith(
                        enabled: enabled,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        const LiteAudioGuide(
          title: 'NOTICE',
          body: '切换输出引擎会立即重建音频链路，并保留当前曲目、播放位置和暂停状态。',
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: LiteTerminalButton(
              key: const ValueKey<String>('lite-audio-reset'),
              label: '恢复默认值',
              onPressed: () => unawaited(_resetAll(context)),
            ),
          ),
        ),
      ],
    );
  }

  // 恢复默认 = 清空 UAC2 路由 + 写回默认配置 + flush 持久化。
  Future<void> _resetAll(BuildContext context) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('恢复高级音频默认值'),
        content: const Text('这会清除所有自定义设置'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await link.routeUac2('');
    await link.update(const LiteAudioConfig());
    await link.flush();
  }
}

// [engine-row]
class LiteEngineRow extends StatelessWidget {
  const LiteEngineRow({
    required this.engine,
    required this.title,
    required this.caption,
    required this.description,
    required this.selected,
    required this.onSelect,
    this.status,
    this.error = '',
    this.last = false,
    super.key,
  });

  final LiteAudioEngine engine;
  final String title;
  final String caption;
  final String description;
  final bool selected;
  final LiteEngineStatus? status;
  final String error;
  final bool last;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return InkWell(
      onTap: onSelect,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 13),
        decoration: BoxDecoration(
          border: Border(
            bottom: last
                ? BorderSide.none
                : BorderSide(color: palette.line, width: .7),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              color: selected ? LitePalette.amber : palette.paper,
              child: Text(
                switch (engine) {
                  LiteAudioEngine.androidManaged => 'DEA',
                  LiteAudioEngine.lowLatency => 'AAL',
                  LiteAudioEngine.usbDac => 'USB',
                },
                style: TextStyle(
                  color: selected ? palette.paper : palette.ink,
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            color: palette.ink,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (selected)
                        Text(
                          status?.sessionId != null
                              ? '已生效'
                              : (status?.active == true ? '已配置' : '当前'),
                          style: TextStyle(color: palette.muted, fontSize: 9),
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    caption,
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 8,
                      letterSpacing: .7,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    description,
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 10,
                      height: 1.45,
                    ),
                  ),
                  if (error.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 6),
                    Text(
                      error,
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
