// lite_audio_settings_page.dart - 区块索引: [page]
// 高级音频设置页外壳：Engine / EQ / Dynamics / FX / Volume 分区切换与 UAC2 入口。
// 各分区实现在同目录 lite_audio_*_section.dart。

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/lite_theme.dart';
import '../../debug/lite_perf.dart';
import '../../widgets/lite_controls.dart';
import '../../widgets/lite_frosted.dart';
import '../lite_audio_link.dart';
import '../lite_audio_models.dart';
import '../widgets/lite_audio_controls.dart';
import 'lite_audio_dynamics_section.dart';
import 'lite_audio_engine_section.dart';
import 'lite_audio_equalizer_section.dart';
import 'lite_audio_fx_section.dart';
import 'lite_audio_volume_section.dart';
import 'lite_uac2_page.dart';

// [page]
class LiteAudioSettingsPage extends StatefulWidget {
  const LiteAudioSettingsPage({super.key, required this.link});

  final LiteAudioLink link;

  @override
  State<LiteAudioSettingsPage> createState() => _LiteAudioSettingsPageState();
}

/// 页面外壳：只负责分区切换与 UAC2 入口，音频参数逻辑在各 section 文件内闭环。
/// link 变化（ListenableBuilder）只重建当前分区，参数写入由 link.update/flush 负责。
class _LiteAudioSettingsPageState extends State<LiteAudioSettingsPage> {
  String _section = 'engine';

  static const List<LiteTabItem> _tabs = <LiteTabItem>[
    LiteTabItem('Engine', 'engine'),
    LiteTabItem('EQ', 'eq'),
    LiteTabItem('Dynamics', 'dynamics'),
    LiteTabItem('FX', 'fx'),
    LiteTabItem('Volume', 'volume'),
  ];

  // 切换分区并记录性能埋点；同分区重复点击不触发重建。
  void _select(Object next) {
    if (next case final String value when value != _section) {
      setState(() => _section = value);
      if (kDebugMode) {
        LitePerfMonitor.count('audio_tab_change');
        LitePerfMonitor.event('audio_tab_change', <String, Object?>{
          'target': value,
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: LitePalette.of(context).paper,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.link,
          builder: (BuildContext context, Widget? child) {
            if (kDebugMode) LitePerfMonitor.count('audio_page_build');
            final LiteAudioConfig config = widget.link.config;
            return ListView(
              key: const PageStorageKey<String>('lite-audio-settings'),
              physics: const AlwaysScrollableScrollPhysics(
                parent: LiteScrollPhysics(),
              ),
              padding: const EdgeInsets.only(bottom: liteDetailBottomInset),
              children: <Widget>[
                const SizedBox(height: 12),
                const LitePageHeading(
                  title: '声学调音和音频链路',
                  index: 'AU',
                  caption: 'AUDIO / 音频链路',
                ),
                LiteAudioGuide(
                  title: '只在当前模式生效',
                  body: '其他模式使用默认音频链路和参数',
                  status: widget.link.dspStatus.active ? '处理中' : '等待',
                  accent: true,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: LiteSegmentedTabs(
                    items: _tabs,
                    selected: _section,
                    onSelected: _select,
                  ),
                ),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  child: KeyedSubtree(
                    key: ValueKey<String>(_section),
                    // 各分区为无状态视图，切换即重建；KeyedSubtree 保证
                    // AnimatedSwitcher 能区分新旧分区做转场。
                    child: switch (_section) {
                      'eq' => LiteEqualizerSection(
                        link: widget.link,
                        config: config,
                      ),
                      'dynamics' => LiteDynamicsSection(
                        link: widget.link,
                        config: config,
                      ),
                      'fx' => LiteFxSection(link: widget.link, config: config),
                      'volume' => LiteVolumeSection(
                        link: widget.link,
                        config: config,
                      ),
                      _ => LiteEngineSection(link: widget.link, config: config),
                    },
                  ),
                ),
                const LiteSectionHeading(
                  index: 'DL',
                  title: 'USB 音频 UAC2',
                  caption: 'DEVICE / FORMAT / ADVANCED',
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: LiteSurfaceCard(
                    accent: widget.link.uac2Status.active,
                    child: LiteSettingRow(
                      key: const ValueKey<String>('lite-uac2-entry'),
                      title: '设备、格式与高级选项',
                      subtitle: widget.link.uac2Status.active
                          ? '当前输出：${widget.link.uac2Status.routeLabel.isEmpty ? widget.link.uac2Status.deviceId : widget.link.uac2Status.routeLabel}'
                          : '连接 USB DAC 后配置、独占、格式、DSD 和恢复策略等',
                      value: widget.link.uac2Status.stateLabel,
                      last: true,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => LiteUac2Page(link: widget.link),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
