// [file] basic_settings_search.dart - 区块索引: [basic-settings-search-hit]
/// 设置检索：把设置面板模型投影成一份扁平命中列表。
///
/// Qt 真值 `Qt/src/NativeHudSettings.cpp`：
///   - `setSettingsSearch()`（:481-495）按输入文本重新过滤；
///   - `settings:search`（:498）只把焦点移进检索框；
///   - `settings:clear-search`（:503）清空检索；
///   - `settings:search-submit`（:507）等价于 `settings:found:0`，即跳到第一条命中。
///
/// Flutter 设置页是 widget 树，命中直接投影成列表交给页面渲染，不复制一份 descriptor。
library;

import '../hud/modals/settings_modal.dart';
import '../hud/widgets/settings_row.dart';
import 'basic_settings.dart';

/// 焦点进检索框（Qt `settings:search`）。
const String basicSettingsSearchFocusAction = 'settings:search';

/// 提交检索 = 打开第一条命中（Qt `settings:search-submit` → `settings:found:0`）。
const String basicSettingsSearchSubmitAction = 'settings:search-submit';

/// 清空检索（Qt `settings:clear-search`）。
const String basicSettingsClearSearchAction = 'settings:clear-search';

// [basic-settings-search-hit] BasicSettingsSearchHit
/// 一条设置命中：所属区块标题 + 行 id + 行标题 + 该行的动作串。
class BasicSettingsSearchHit {
  const BasicSettingsSearchHit({
    required this.sectionTitle,
    required this.rowId,
    required this.title,
    required this.action,
  });

  final String sectionTitle;
  final String rowId;
  final String title;
  final String action;

  @override
  String toString() => 'BasicSettingsSearchHit($rowId, $title)';
}

/// 检索态下的面板模型：只保留命中的行，没有命中的区块整块隐去。
///
/// Qt 的检索结果是扁平命中列表（`settings:found:<i>`），不保留分类外壳；横屏设置
/// 面板按模型排卡片，所以过滤在模型层做，版式代码不用为检索改一套几何。
BasicSettingsPanelModel basicSettingsPanelModelWithQuery(
  BasicSettingsPanelModel model,
  String query,
) {
  final Set<String> keep = <String>{
    for (final BasicSettingsSearchHit hit
        in basicSettingsSearchHits(model, query))
      hit.rowId,
  };
  return BasicSettingsPanelModel(
    sections: <SettingsSectionModel>[
      for (final SettingsSectionModel section in model.sections)
        if (section.rows.any((SettingsRowSpec row) => keep.contains(row.id)))
          SettingsSectionModel(
            spec: section.spec,
            rows: <SettingsRowSpec>[
              for (final SettingsRowSpec row in section.rows)
                if (keep.contains(row.id)) row,
            ],
          ),
    ],
    version: model.version,
    discRotation: model.discRotation,
    quality: model.quality,
    expandedId: model.expandedId,
  );
}

/// 按查询串过滤设置行；查询为空时没有命中（Qt 清空检索即回到分类页）。
///
/// 匹配面：中文标题、英文标题、当前值标签与行 id，忽略大小写与首尾空白——
/// Qt 的检索同样按标题与值文本过滤，用户输「vsync」或「垂直同步」都应命中。
List<BasicSettingsSearchHit> basicSettingsSearchHits(
  BasicSettingsPanelModel model,
  String query,
) {
  final String needle = query.trim().toLowerCase();
  if (needle.isEmpty) {
    return const <BasicSettingsSearchHit>[];
  }
  final List<BasicSettingsSearchHit> hits = <BasicSettingsSearchHit>[];
  for (final SettingsSectionModel section in model.sections) {
    for (final SettingsRowSpec row in section.rows) {
      final String title = row.titleZh.isNotEmpty ? row.titleZh : row.titleEn;
      final String haystack = <String>[
        title,
        row.titleEn,
        row.label,
        row.id,
      ].join('\n').toLowerCase();
      if (!haystack.contains(needle)) {
        continue;
      }
      hits.add(
        BasicSettingsSearchHit(
          sectionTitle: section.spec.titleZh,
          rowId: row.id,
          title: title,
          action: row.action,
        ),
      );
    }
  }
  return hits;
}
