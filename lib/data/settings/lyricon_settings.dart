import 'basic_settings_port.dart';

// A shared Android preference, not part of the frozen Qt settings registry.
const String lyriconPreferenceKey = 'lyricon-enabled';
const String lyriconPanelKey =
    '$basicSettingsPreferencePrefix$lyriconPreferenceKey';
const String lyriconSettingsTitle = 'Lyricon 外部歌词';
const String lyriconSettingsDescription =
    '供 HyperLyric 显示；开启后向系统歌词模块发送在播歌曲及歌词。';
