/// 设置检索：空查询无命中、按标题命中、大小写不敏感、无匹配返回空。
///
/// Qt 真值 `Qt/src/NativeHudSettings.cpp:481-509`（`setSettingsSearch` 过滤、
/// `settings:search-submit` 跳到第一条 `settings:found:0`）。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_settings.dart';
import 'package:rhine_music_database/basic/basic_settings_search.dart';
import 'package:rhine_music_database/hud/modals/settings_modal.dart';
import 'package:rhine_music_database/hud/widgets/settings_row.dart';

const BasicSettingsVersion _version = BasicSettingsVersion(
  version: '0.0.0',
  commitTitle: 'test',
);

BasicSettingsPanelModel _model() => basicSettingsPanelModel(
      context: const SettingsPreferenceContext(
        operatingSystem: SettingsOperatingSystem.windows,
        providerId: 'siren',
        aaMode: 'off',
        musicEnabled: true,
        providerIsLocal: false,
      ),
      snapshot: const SettingsPreferenceSnapshot(),
      version: _version,
    );

void main() {
  test('空查询与纯空白不产生命中（Qt 清空检索即回分类页）', () {
    final BasicSettingsPanelModel model = _model();
    expect(basicSettingsSearchHits(model, ''), isEmpty);
    expect(basicSettingsSearchHits(model, '   '), isEmpty);
  });

  test('按行标题命中，且命中带着该行自己的动作串', () {
    final BasicSettingsPanelModel model = _model();
    final List<String> ids = model.rowIds;
    expect(ids, isNotEmpty, reason: '默认上下文下应当有可检索的设置行');
    final SettingsRowSpec first = model.sections
        .expand((SettingsSectionModel s) => s.rows)
        .firstWhere((SettingsRowSpec r) => r.titleZh.isNotEmpty);

    final List<BasicSettingsSearchHit> hits =
        basicSettingsSearchHits(model, first.titleZh);
    expect(hits.map((BasicSettingsSearchHit h) => h.rowId), contains(first.id));
    final BasicSettingsSearchHit hit =
        hits.firstWhere((BasicSettingsSearchHit h) => h.rowId == first.id);
    expect(hit.action, first.action);
    expect(hit.sectionTitle, isNotEmpty);
  });

  test('大小写不敏感（英文标题同样能命中）', () {
    final BasicSettingsPanelModel model = _model();
    final SettingsRowSpec english = model.sections
        .expand((SettingsSectionModel s) => s.rows)
        .firstWhere((SettingsRowSpec r) => r.titleEn.isNotEmpty && r.titleEn != r.titleZh);
    final String upper = english.titleEn.toUpperCase();
    expect(
      basicSettingsSearchHits(model, upper)
          .map((BasicSettingsSearchHit h) => h.rowId),
      contains(english.id),
    );
  });

  test('没有匹配时返回空列表（页面画「没有匹配的设置项」）', () {
    expect(
      basicSettingsSearchHits(_model(), '这个字符串一定不匹配任何设置项'),
      isEmpty,
    );
  });

  test('检索态模型只留命中行，且只保留含命中的区块（横屏卡片按它排版）', () {
    final BasicSettingsPanelModel model = _model();
    final SettingsRowSpec target = model.sections
        .expand((SettingsSectionModel s) => s.rows)
        .firstWhere((SettingsRowSpec r) => r.titleZh.isNotEmpty);

    final BasicSettingsPanelModel filtered =
        basicSettingsPanelModelWithQuery(model, target.titleZh);
    expect(filtered.rowIds, contains(target.id));
    expect(
      filtered.sections.every((SettingsSectionModel s) => s.rows.isNotEmpty),
      isTrue,
      reason: '空区块在检索态整块隐去',
    );
    expect(filtered.rowIds.length, lessThanOrEqualTo(model.rowIds.length));
    // 版本 / 唱片旋转 / 音质这些非行真值必须原样带过去，卡片头部还要用。
    expect(filtered.version, model.version);
    expect(filtered.discRotation, model.discRotation);
    expect(filtered.quality, model.quality);
  });

  test('无命中时检索态模型为空（横屏只画空面板，不画全部设置）', () {
    final BasicSettingsPanelModel filtered = basicSettingsPanelModelWithQuery(
      _model(),
      '这个字符串一定不匹配任何设置项',
    );
    expect(filtered.isEmpty, isTrue);
  });
}
