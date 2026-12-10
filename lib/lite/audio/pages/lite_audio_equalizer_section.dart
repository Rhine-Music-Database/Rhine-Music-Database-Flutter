// lite_audio_equalizer_section.dart - 区块索引: [eq-section] [tone-slider] [autoeq-dialog]
// 均衡器区：前置放大 / AutoEQ 参数化均衡 / 三段音调 / 10 段图示均衡。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/lite_theme.dart';
import '../../debug/lite_perf.dart';
import '../../widgets/lite_controls.dart';
import '../autoeq/lite_autoeq_catalog.dart';
import '../lite_audio_link.dart';
import '../lite_audio_models.dart';
import '../widgets/lite_audio_controls.dart';
import 'lite_audio_settings_format.dart';

// [eq-section]
class LiteEqualizerSection extends StatelessWidget {
  const LiteEqualizerSection({
    required this.link,
    required this.config,
    super.key,
  });

  final LiteAudioLink link;
  final LiteAudioConfig config;

  // 预设表：(名称, 10 段增益 dB)。应用预设会强制开启 EQ 并清除 AutoEQ。
  static const List<(String, List<double>)> _presets = <(String, List<double>)>[
    ('平直', <double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
    ('低音增强', <double>[6, 5, 4, 2, 0, -1, -2, -2, -2, -2]),
    ('人声', <double>[-2, -2, -1, 1, 3, 4, 3, 1, -1, -2]),
    ('高音增强', <double>[-2, -2, -2, -1, 0, 1, 3, 4, 5, 6]),
    ('柔和', <double>[-.5, -.2, .3, .8, 1.1, .7, .2, .9, 1.2, .8]),
  ];

  Future<void> _applyPreset(List<double> gains) async {
    await link.update(
      config.copyWith(
        eq: config.eq.copyWith(enabled: true, autoEq: null),
        graphicEq: gains,
      ),
    );
    await link.flush();
  }

  Future<void> _reset() async {
    await link.update(
      config.copyWith(
        eq: config.eq.copyWith(
          preampDb: 0,
          tone: const LiteToneControl(),
          autoEq: null,
        ),
        graphicEq: const <double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
      ),
    );
    await link.flush();
  }

  // 互斥规则：任何手动调整（预设/音调/图示段）都会置 autoEq = null，
  // 保证参数化 AutoEQ 与图示 EQ 不同时生效。
  void _setBand(int index, double value) {
    final List<double> gains = List<double>.of(config.graphicEq);
    gains[index] = value;
    unawaited(
      link.update(
        config.copyWith(eq: config.eq.copyWith(autoEq: null), graphicEq: gains),
      ),
    );
  }

  void _setTone(LiteToneControl tone) {
    unawaited(
      link.update(
        config.copyWith(eq: config.eq.copyWith(tone: tone, autoEq: null)),
      ),
    );
  }

  // 弹出搜索对话框；选中即应用，关闭后用 SnackBar 反馈结果。
  Future<void> _chooseAutoEq(BuildContext context) async {
    LiteAutoEqEntry? applied;
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) => LiteAutoEqDialog(
        onSelected: (LiteAutoEqEntry entry) async {
          applied = entry;
          await _applyAutoEq(entry);
        },
      ),
    );
    if (applied == null || !context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已应用 AutoEQ：${applied!.name}')));
  }

  // AutoEQ 应用 = 写入参数化 profile 与前置放大，同时清零图示段避免叠加。
  Future<void> _applyAutoEq(LiteAutoEqEntry selected) async {
    await link.update(
      config.copyWith(
        eq: LiteEqualizerConfig(
          enabled: true,
          preampDb: selected.profile.preampDb,
          autoEq: selected.profile,
        ),
        graphicEq: const <double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
      ),
    );
    await link.flush();
  }

  Future<void> _clearAutoEq() async {
    await link.update(config.copyWith(eq: config.eq.copyWith(autoEq: null)));
    await link.flush();
  }

  @override
  Widget build(BuildContext context) {
    final bool enabled = config.eq.enabled;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const LiteSectionHeading(
          index: 'EQ',
          title: '均衡器',
          caption: 'PREAMP / TONE / GRAPHIC',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: LiteSurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                LiteAudioToggleRow(
                  key: const ValueKey<String>('lite-eq-toggle'),
                  title: '启用均衡器',
                  subtitle: 'EQUALIZER MASTER',
                  // description: '关闭后保留参数但不创建均衡器效果。',
                  value: enabled,
                  onChanged: (bool value) => unawaited(
                    link.update(
                      config.copyWith(eq: config.eq.copyWith(enabled: value)),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '预设',
                        style: TextStyle(
                          color: LitePalette.of(context).ink,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    LiteTerminalButton(
                      key: const ValueKey<String>('lite-eq-reset'),
                      label: '重置',
                      onPressed: () => unawaited(_reset()),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final (String name, List<double> gains) in _presets)
                      LiteTerminalButton(
                        key: ValueKey<String>('lite-eq-preset-$name'),
                        label: name,
                        onPressed: () => unawaited(_applyPreset(gains)),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (config.eq.autoEq == null)
                  LiteAudioEqGraph(
                    gains: config.graphicEq,
                    toneLowDb: config.eq.tone.lowDb,
                    toneMidDb: config.eq.tone.midDb,
                    toneHighDb: config.eq.tone.highDb,
                    enabled: enabled,
                  ),
                const SizedBox(height: 8),
                LiteAudioSliderRow(
                  key: const ValueKey<String>('lite-eq-preamp'),
                  title: '前置放大',
                  // description: '降低可给后续增益留余量；正值会提高削波风险。',
                  valueLabel: formatDb(config.eq.preampDb),
                  value: config.eq.preampDb,
                  min: -24,
                  max: 24,
                  divisions: 48,
                  onChanged: enabled
                      ? (double value) => unawaited(
                          link.update(
                            config.copyWith(
                              eq: config.eq.copyWith(preampDb: value),
                            ),
                          ),
                        )
                      : null,
                  onChangeEnd: (_) => unawaited(link.flush()),
                ),
              ],
            ),
          ),
        ),
        const LiteAudioSectionHeading(
          index: 'AEQ',
          title: 'AutoEQ',
          caption: 'AUTOEQ / PARAMETRIC',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: LiteSurfaceCard(
            accent: config.eq.autoEq != null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        config.eq.autoEq?.name ?? '选择耳机型号',
                        style: TextStyle(
                          color: LitePalette.of(context).ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    LiteTerminalButton(
                      key: const ValueKey<String>('lite-autoeq-entry'),
                      label: config.eq.autoEq == null ? '搜索' : '更换',
                      onPressed: () => unawaited(_chooseAutoEq(context)),
                    ),
                    if (config.eq.autoEq != null) ...<Widget>[
                      const SizedBox(width: 8),
                      LiteTerminalButton(
                        key: const ValueKey<String>('lite-autoeq-clear'),
                        label: '清除',
                        onPressed: () => unawaited(_clearAutoEq()),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  config.eq.autoEq == null
                      ? '在线搜索配置'
                      : '${config.eq.autoEq!.measurementType} · ${config.eq.autoEq!.source} · '
                            '${config.eq.autoEq!.bands.length} 段 · 前置放大 ${formatDb(config.eq.autoEq!.preampDb)}',
                  style: TextStyle(
                    color: LitePalette.of(context).muted,
                    fontSize: 10,
                    height: 1.5,
                  ),
                ),
                if (config.eq.autoEq != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final LiteParametricEqBand band
                          in config.eq.autoEq!.bands.take(8))
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          color: LitePalette.of(context).surface,
                          child: Text(
                            '${formatFrequency(band.frequencyHz)} ${formatDb(band.gainDb)} '
                            'Q${band.q.toStringAsFixed(2)}',
                            style: TextStyle(
                              color: LitePalette.of(context).muted,
                              fontSize: 8,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (config.eq.autoEq!.bands.length > 8)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '另有 ${config.eq.autoEq!.bands.length - 8} 段已写入 PEQ',
                        style: TextStyle(
                          color: LitePalette.of(context).muted,
                          fontSize: 9,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        const LiteSectionHeading(
          index: 'BMT',
          title: '音调控制',
          caption: 'BASS / MID / TREBLE',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: LiteSurfaceCard(
            child: Column(
              children: <Widget>[
                LiteToneSlider(
                  key: const ValueKey<String>('lite-tone-low'),
                  title: '低音',
                  valueLabel: formatDb(config.eq.tone.lowDb),
                  value: config.eq.tone.lowDb,
                  enabled: enabled,
                  onChanged: (double value) =>
                      _setTone(config.eq.tone.copyWith(lowDb: value)),
                  onEnd: (_) => unawaited(link.flush()),
                ),
                LiteToneSlider(
                  key: const ValueKey<String>('lite-tone-mid'),
                  title: '中音',
                  valueLabel: formatDb(config.eq.tone.midDb),
                  value: config.eq.tone.midDb,
                  enabled: enabled,
                  onChanged: (double value) =>
                      _setTone(config.eq.tone.copyWith(midDb: value)),
                  onEnd: (_) => unawaited(link.flush()),
                ),
                LiteToneSlider(
                  key: const ValueKey<String>('lite-tone-high'),
                  title: '高音',
                  valueLabel: formatDb(config.eq.tone.highDb),
                  value: config.eq.tone.highDb,
                  enabled: enabled,
                  onChanged: (double value) =>
                      _setTone(config.eq.tone.copyWith(highDb: value)),
                  onEnd: (_) => unawaited(link.flush()),
                ),
              ],
            ),
          ),
        ),
        const LiteSectionHeading(
          index: 'GEQ',
          title: '图形均衡器',
          caption: '10-BAND / 32 HZ — 16 KHZ',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: LiteSurfaceCard(
            child: Column(
              children: <Widget>[
                for (
                  int index = 0;
                  index < LiteAudioConfig.graphicBandCount;
                  index++
                )
                  LiteAudioSliderRow(
                    key: ValueKey<String>('lite-graphic-eq-$index'),
                    title: formatFrequency(
                      LiteAudioConfig.defaultGraphicFrequenciesHz[index],
                    ),
                    valueLabel: formatDb(config.graphicEq[index]),
                    value: config.graphicEq[index],
                    min: -20,
                    max: 20,
                    divisions: 40,
                    onChanged: enabled
                        ? (double value) => _setBand(index, value)
                        : null,
                    onChangeEnd: (_) => unawaited(link.flush()),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// [tone-slider]
class LiteToneSlider extends StatelessWidget {
  const LiteToneSlider({
    required this.title,
    required this.valueLabel,
    required this.value,
    required this.enabled,
    required this.onChanged,
    required this.onEnd,
    super.key,
  });

  final String title;
  final String valueLabel;
  final double value;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onEnd;

  @override
  Widget build(BuildContext context) => LiteAudioSliderRow(
    title: title,
    valueLabel: valueLabel,
    value: value,
    min: -20,
    max: 20,
    divisions: 40,
    onChanged: enabled ? onChanged : null,
    onChangeEnd: onEnd,
  );
}

// [autoeq-dialog]
class LiteAutoEqDialog extends StatefulWidget {
  const LiteAutoEqDialog({required this.onSelected, super.key});

  final Future<void> Function(LiteAutoEqEntry entry) onSelected;

  @override
  State<LiteAutoEqDialog> createState() => _LiteAutoEqDialogState();
}

class _LiteAutoEqDialogState extends State<LiteAutoEqDialog> {
  final LiteAutoEqCatalog _catalog = LiteAutoEqCatalog.instance;
  final TextEditingController _query = TextEditingController();
  List<LiteAutoEqEntry> _entries = const <LiteAutoEqEntry>[];
  List<String> _brands = const <String>[];
  List<LiteAutoEqSearchResult> _results = const <LiteAutoEqSearchResult>[];
  String? _brand;
  bool _loading = true;
  bool _applying = false;
  bool _searchingOnline = false;
  String _onlineMessage = '';
  bool _onlineFailed = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final Stopwatch watch = Stopwatch()..start();
    try {
      final List<LiteAutoEqEntry> entries = await _catalog.load();
      final List<String> brands = await _catalog.brands();
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _brands = brands;
        _loading = false;
        _results = _catalog.search('', limit: 60);
      });
      watch.stop();
      if (kDebugMode) {
        LitePerfMonitor.duration('autoeq_dialog_load', watch.elapsed);
        LitePerfMonitor.event('autoeq_dialog_load', <String, Object?>{
          'entries': _entries.length,
          'brands': _brands.length,
        });
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'AutoEQ 目录加载失败：$error';
      });
    }
  }

  void _search() {
    if (_entries.isEmpty) return;
    final Stopwatch watch = Stopwatch()..start();
    final List<LiteAutoEqSearchResult> results = _catalog.search(
      _query.text,
      brand: _brand,
      limit: 60,
    );
    setState(() => _results = results);
    watch.stop();
    if (kDebugMode) {
      LitePerfMonitor.duration('autoeq_search', watch.elapsed);
      LitePerfMonitor.event('autoeq_search', <String, Object?>{
        'query': _query.text,
        'brand': _brand ?? '',
        'results': _results.length,
      });
    }
  }

  Future<void> _apply(LiteAutoEqEntry entry) async {
    if (_applying) return;
    setState(() => _applying = true);
    await widget.onSelected(entry);
    if (mounted) Navigator.of(context).pop();
  }

  // 未选品牌时按查询词前缀推断品牌（如 "sennheiser hd600"），再在线检索。
  Future<void> _searchOnline() async {
    if (_searchingOnline) return;
    FocusScope.of(context).unfocus();
    final String query = _query.text.trim();
    if (query.isEmpty) return;
    String brand = _brand ?? '';
    String model = query;
    if (brand.isEmpty) {
      final String known = _brands.firstWhere(
        (String value) => query.toLowerCase().startsWith(value.toLowerCase()),
        orElse: () => '',
      );
      if (known.isNotEmpty) {
        brand = known;
        model = query.substring(known.length).trim();
      }
    }
    setState(() {
      _searchingOnline = true;
      _onlineMessage = '正在查询 AutoEQ 上游固定版本...';
      _onlineFailed = false;
    });
    LiteAutoEqEntry? entry;
    try {
      entry = await _catalog.fetchOnline(brand, model);
    } on Object {
      entry = null;
    }
    if (!mounted) return;
    setState(() {
      _searchingOnline = false;
      if (entry == null) {
        _onlineFailed = true;
        _onlineMessage = '没有找到唯一匹配或网络查询失败';
      } else {
        final LiteAutoEqEntry found = entry;
        _onlineFailed = false;
        _onlineMessage = '找到 ${found.name}';
        _results = <LiteAutoEqSearchResult>[
          LiteAutoEqSearchResult(found, 999),
          ..._results.where(
            (LiteAutoEqSearchResult result) =>
                result.entry.profile.id != found.profile.id,
          ),
        ];
      }
    });
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return Dialog(
      backgroundColor: palette.paper,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: MediaQuery.sizeOf(context).height * .84,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'AutoEQ',
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  LiteTerminalButton(
                    label: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '按品牌或型号检索匹配',
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 9,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey<String>('lite-autoeq-search'),
                controller: _query,
                enabled: !_loading,
                textInputAction: TextInputAction.search,
                onChanged: (_) => _search(),
                decoration: const InputDecoration(
                  labelText: '搜索品牌或型号',
                  hintText: '建议使用英文',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String?>(
                initialValue: _brand,
                // 品牌名比 216px 的可用宽度长时，内部 Row 不会自动收缩（紧凑屏实测
                // 溢出 42–73px）；isExpanded 让选择项按可用宽度布局并省略超出部分。
                isExpanded: true,
                decoration: const InputDecoration(labelText: '品牌筛选'),
                items: <DropdownMenuItem<String?>>[
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('全部品牌'),
                  ),
                  for (final String brand in _brands)
                    DropdownMenuItem<String?>(value: brand, child: Text(brand)),
                ],
                onChanged: _loading
                    ? null
                    : (String? value) {
                        setState(() => _brand = value);
                        _search();
                      },
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  LiteTerminalButton(
                    key: const ValueKey<String>('lite-autoeq-online'),
                    label: _searchingOnline ? '查询中' : '在线搜索',
                    onPressed: _loading || _searchingOnline
                        ? null
                        : () => unawaited(_searchOnline()),
                  ),
                  if (_onlineMessage.isNotEmpty) ...<Widget>[
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _onlineMessage,
                        style: TextStyle(
                          color: _onlineFailed
                              ? LitePalette.amber
                              : palette.muted,
                          fontSize: 9,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error.isNotEmpty
                    ? SingleChildScrollView(
                        child: LiteAudioStatusLine(text: _error, warning: true),
                      )
                    : _results.isEmpty
                    ? Center(
                        child: Text(
                          '没有匹配的 AutoEQ 型号',
                          style: TextStyle(color: palette.muted, fontSize: 11),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _results.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: palette.line),
                        itemBuilder: (BuildContext context, int index) {
                          final LiteAutoEqEntry entry = _results[index].entry;
                          return InkWell(
                            key: ValueKey<String>(
                              'lite-autoeq-result-${entry.profile.id}',
                            ),
                            onTap: _applying
                                ? null
                                : () => unawaited(_apply(entry)),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          entry.name,
                                          style: TextStyle(
                                            color: palette.ink,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${entry.profile.measurementType} · '
                                          '${entry.profile.source} · '
                                          '${entry.profile.bands.length} 段',
                                          style: TextStyle(
                                            color: palette.muted,
                                            fontSize: 8,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    formatDb(entry.profile.preampDb),
                                    style: TextStyle(
                                      color: palette.muted,
                                      fontSize: 9,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  LiteTerminalButton(
                                    key: ValueKey<String>(
                                      'lite-autoeq-apply-${entry.profile.id}',
                                    ),
                                    label: '应用',
                                    onPressed: _applying
                                        ? null
                                        : () => unawaited(_apply(entry)),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
