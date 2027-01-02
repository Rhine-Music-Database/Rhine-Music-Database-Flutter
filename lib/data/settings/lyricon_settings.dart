import 'basic_settings_port.dart';

// Owned by LiteMode. Keep the persisted key stable across upgrades.
const String lyriconPreferenceKey = 'lyricon-enabled';
const String lyriconPanelKey =
    '$basicSettingsPreferencePrefix$lyriconPreferenceKey';
const String lyriconSettingsTitle = 'Lyricon 外部歌词';
const String lyriconSettingsDescription =
    '开启后向系统歌词模块发送在播歌曲和歌词，供 HyperLyric 在超级岛显示。';
