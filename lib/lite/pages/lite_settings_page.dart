// [file] lite_settings_page.dart - 区块索引: [settings] [rows] [actions]
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';

import '../../basic/basic_player_preferences.dart';
import '../../basic/siren_controller.dart';
import '../../data/settings/basic_settings_port.dart';
import '../../data/settings/lyricon_settings.dart';
import '../../domain/account/login_controller.dart';
import '../../provider/provider_descriptor.dart';
import '../app/lite_theme.dart';
import '../debug/lite_perf.dart';
import '../widgets/lite_controls.dart';
import '../widgets/lite_frosted.dart';
import '../widgets/lite_mode_setting.dart';

// [settings] 读写共享 settings port；不导入 Full HUD。
class LiteSettingsController extends ChangeNotifier {
  LiteSettingsController({
    required this.port,
    required this.controller,
    this.playerPreferences,
  });

  final BasicSettingsPort port;
  final BasicController controller;
  final BasicPlayerPreferences? playerPreferences;

  BasicSettingsPackageInfo package = BasicSettingsPackageInfo.unknown;
  String quality = '';
  double uiScale = 1;
  bool _lyriconEnabled = false;
  bool? _lyriconReceiver;
  int _lyriconProbe = 0;
  bool loaded = false;
  bool busy = false;
  bool _disposed = false;

  // Saved opt-in stays revocable even when the receiver is no longer present.
  bool get lyriconEnabled => _lyriconEnabled;
  bool get canToggleLyricon => _lyriconEnabled || _lyriconReceiver == true;
  String get lyriconDescription => switch (_lyriconReceiver) {
    true => lyriconSettingsDescription,
    false when _lyriconEnabled => '未检测到可用接收端，已暂停发送。可关闭开关。',
    false => '请安装并启用 HyperLyric 或 Lyricon，再返回此页。',
    null => '正在检查 HyperLyric 或 Lyricon…',
  };

  void _applyLyricon() {
    controller.setLyriconEnabled(_lyriconEnabled && _lyriconReceiver == true);
  }

  Future<bool> refreshLyriconEnvironment() async {
    if (_disposed || !loaded || !controller.lyriconAvailable) return false;
    final int revision = ++_lyriconProbe;
    final bool available = await controller.refreshLyriconEnvironment();
    if (_disposed || revision != _lyriconProbe) return false;
    final bool changed = available != _lyriconReceiver;
    _lyriconReceiver = available;
    _applyLyricon();
    if (changed) notifyListeners();
    return available;
  }

  Future<void> load() async {
    final Map<String, String> raw = await port.readAll();
    final BasicSettingsPackageInfo info = await port.packageInfo();
    if (_disposed) return;
    package = info;
    quality = raw['${basicSettingsPreferencePrefix}quality'] ?? '';
    uiScale = _readUiScale(
      raw['${basicSettingsPreferencePrefix}lite-ui-scale'],
    );
    playerPreferences?.seed(raw);
    controller.resyncPreferences();
    controller.setDark(raw['${basicSettingsPreferencePrefix}theme'] == 'dark');
    controller.setDetailAutoplay(
      raw['${basicSettingsPreferencePrefix}detail-autoplay'] == 'on',
    );
    controller.setSinglePlayAppend(
      raw['${basicSettingsPreferencePrefix}single-play-mode'] == 'append',
    );
    loaded = true;
    if (controller.lyriconAvailable) {
      _lyriconEnabled = raw[lyriconPanelKey] == 'on';
      if (!_lyriconEnabled) _applyLyricon();
      // Never hold up plugin initialization or boot on a package lookup.
      unawaited(refreshLyriconEnvironment());
    }
    notifyListeners();
  }

  Future<bool> setDark(bool dark) => _save('theme', dark ? 'dark' : 'light');

  Future<bool> setLyriconEnabled(bool enabled) => controller.lyriconAvailable
      ? _save(lyriconPreferenceKey, enabled ? 'on' : 'off')
      : Future<bool>.value(false);

  Future<bool> setQuality(ProviderDescriptor descriptor, String value) {
    if (value.isEmpty ||
        !descriptor.qualityOptions.any((option) => option['id'] == value)) {
      return Future<bool>.value(false);
    }
    return _save('quality', value);
  }

  Future<bool> setUiScale(int percent) {
    final int normalized = _normalizeUiScale(percent);
    return _save('lite-ui-scale', '$normalized');
  }

  Future<bool> _save(String key, String value) async {
    if (!loaded || busy || _disposed) return false;
    busy = true;
    notifyListeners();
    try {
      if (key == lyriconPreferenceKey &&
          value == 'on' &&
          !await refreshLyriconEnvironment()) {
        return false;
      }
      final String fullKey = '$basicSettingsPreferencePrefix$key';
      final bool written = await port.write(fullKey, value);
      if (!written || (await port.readAll())[fullKey] != value || _disposed) {
        return false;
      }
      playerPreferences?.seed(<String, String>{fullKey: value});
      if (key == 'theme') {
        controller.setDark(value == 'dark');
      } else if (key == 'lite-ui-scale') {
        uiScale = _readUiScale(value);
      } else if (key == lyriconPreferenceKey) {
        _lyriconEnabled = value == 'on';
        _applyLyricon();
      } else {
        quality = value;
        controller.setRemoteQuality(value);
      }
      return true;
    } on Exception {
      return false;
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  static int _normalizeUiScale(int value) {
    final int clamped = value.clamp(50, 300).toInt();
    return ((clamped - 50 + 12) ~/ 25) * 25 + 50;
  }

  static double _readUiScale(String? raw) {
    final int? value = int.tryParse(raw ?? '');
    return _normalizeUiScale(value ?? 100) / 100;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

// [page] 对应 Full `basic_settings_portrait.dart`。
class LiteSettingsPage extends StatelessWidget {
  const LiteSettingsPage({
    super.key,
    required this.controller,
    required this.descriptor,
    required this.settings,
    required this.onAccount,
    required this.onPlugins,
    required this.onAudioSettings,
    this.onChooseProvider,
    this.onStatusBarLyrics,
    this.statusBarLyricsEnabled = false,
    this.showStatusBarLyrics = true,
    this.login,
    this.variant = '',
    this.accountRestoring = false,
    this.modeControl = const LiteModeSetting(),
  });

  final BasicController controller;
  final ProviderDescriptor? descriptor;
  final LiteSettingsController settings;
  final VoidCallback onAccount;
  final VoidCallback onPlugins;
  final VoidCallback onAudioSettings;
  final VoidCallback? onChooseProvider;
  final VoidCallback? onStatusBarLyrics;
  final bool statusBarLyricsEnabled;
  final bool showStatusBarLyrics;
  final LoginController? login;
  final String variant;
  final bool accountRestoring;
  final Widget? modeControl;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge(<Listenable>[controller, settings]),
    builder: (BuildContext context, Widget? child) {
      if (kDebugMode) LitePerfMonitor.count('settings_page_build');
      final ProviderDescriptor? provider = descriptor;
      final LoginState? account = login?.state;
      final bool cliTerminal = provider?.id == 'cli';
      final bool loginAvailable =
          provider?.capability('account', fallback: false) == true ||
          provider?.capability('login', fallback: false) == true;
      final bool matchingAccount =
          provider != null && account?.provider == provider.id;
      final List<Map<String, Object?>> options =
          provider?.qualityOptions ?? const <Map<String, Object?>>[];
      final String stored = settings.quality;
      final bool supported = options.any((option) => option['id'] == stored);
      final String effective = supported
          ? stored
          : provider?.qualityDefault ?? '';
      final String qualityLabel = switch (options.indexWhere(
        (Map<String, Object?> option) => option['id'] == effective,
      )) {
        final int index when index >= 0 =>
          '${options[index]['label'] ?? effective}',
        _ => effective,
      };
      // busy（保存进行中）不参与行可编辑性：busy 窗口只有几十毫秒，但把 onTap
      // 翻成 null 会让 LiteSettingRow 尾件从「值盒子+箭头」整个换成纯文本，
      // 四行同时闪变、值文本跳位——就是「点设置时列表闪烁位移」的来源。
      // 重入防护放进各 onTap 处理器里静默吞掉，结构保持稳定。
      final bool canEdit = settings.loaded;
      final bool canToggleLyricon = canEdit && settings.canToggleLyricon;
      final BasicSettingsPackageInfo info = settings.package;
      final String version = info.versionName.isEmpty
          ? basicSettingsUnknownVersion
          : '${info.versionName}${info.debuggable ? ' · 开发版' : ''}';
      final String accountValue = cliTerminal
          ? 'Agent 连接器 · MCP 能力桥'
          : switch ((
              loginAvailable,
              accountRestoring,
              matchingAccount && account?.loggedIn == true,
            )) {
              (false, _, _) => '无需登录',
              (_, true, _) => '恢复中',
              (_, _, true) =>
                account!.nickname.isNotEmpty ? account.nickname : account.accountId,
              _ => '未登录',
            };
      return ListView(
        key: const PageStorageKey<String>('lite-settings'),
        physics: const AlwaysScrollableScrollPhysics(
          parent: LiteScrollPhysics(),
        ),
        // [frost] 末行要能滚到磨砂播放条之上。
        padding: const EdgeInsets.only(bottom: liteBottomOverlayInset),
        children: <Widget>[
          const LitePageHeading(
            title: '设置',
            index: '03',
            caption: 'SETTINGS / 终端配置',
          ),
          LiteSectionHeading(
            index: 'AC',
            title: cliTerminal ? 'ACCESS / CLI 终端' : 'ACCESS / 音乐平台',
            caption: 'PROVIDER',
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: LiteSurfaceCard(
              accent: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              provider?.nameForVariant(variant) ?? controller.providerName,
                              style: TextStyle(
                                color: LitePalette.of(context).ink,
                                fontSize: 22,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              provider?.detail ?? '',
                              style: TextStyle(
                                color: LitePalette.of(context).muted,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (onChooseProvider != null)
                        InkWell(
                          onTap: onChooseProvider,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                '切换平台',
                                style: TextStyle(
                                  color: LitePalette.of(context).ink,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(width: 4),
                              LiteIcon(
                                LiteGlyph.swap,
                                size: 16,
                                color: LitePalette.of(context).ink,
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Divider(
                    height: 1,
                    color: LitePalette.of(context).line,
                    thickness: .7,
                  ),
                  const SizedBox(height: 12),
                  InkWell(
                    onTap: onAccount,
                    child: Row(
                      children: <Widget>[
                        LiteIcon(
                          LiteGlyph.person,
                          size: 20,
                          color: LitePalette.of(context).muted,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                cliTerminal ? 'CLI 终端' : '我的',
                                style: TextStyle(
                                  color: LitePalette.of(context).ink,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                accountValue,
                                style: TextStyle(
                                  color: LitePalette.of(context).muted,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          cliTerminal
                              ? '终端'
                              : (loginAvailable ? '账号' : '无需登录'),
                          style: TextStyle(
                            color: LitePalette.of(context).muted,
                            fontSize: 10,
                          ),
                        ),
                        const SizedBox(width: 6),
                        LiteIcon(
                          LiteGlyph.chevronRight,
                          size: 15,
                          color: LitePalette.of(context).muted,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const LiteSectionHeading(
            index: '01',
            title: '终端偏好',
            caption: 'TERMINAL PREFERENCES',
          ),
          LiteSettingRow(
            key: const ValueKey<String>('lite-setting-theme'),
            title: '界面配色',
            value: controller.dark ? '暗色' : '亮色',
            onTap: canEdit
                ? () async {
                    // 保存进行中静默忽略重入（busy 窗口结构不动，见 canEdit 注释）。
                    if (settings.busy) return;
                    final bool ok = await settings.setDark(!controller.dark);
                    if (context.mounted && !ok) _failure(context);
                  }
                : null,
          ),
          LiteSettingRow(
            key: const ValueKey<String>('lite-setting-quality'),
            title: '音质设置',
            subtitle: stored.isNotEmpty && !supported ? '$stored · 不受支持' : '',
            value: options.isEmpty ? '当前平台无可选音质' : qualityLabel,
            onTap: canEdit && provider != null && options.length > 1
                ? () => _chooseQuality(context, provider, options)
                : null,
          ),
          LiteSettingRow(
            key: const ValueKey<String>('lite-setting-ui-scale'),
            title: '界面缩放',
            // subtitle: '50%–300%',
            value: '${(settings.uiScale * 100).round()}%',
            onTap: canEdit ? () => _chooseUiScale(context) : null,
          ),
          LiteSettingRow(
            key: const ValueKey<String>('lite-setting-update'),
            title: '软件更新',
            value: version,
          ),
          LiteSettingRow(
            key: const ValueKey<String>('lite-setting-plugins'),
            title: '插件管理',
            value: 'PLUGINS',
            onTap: onPlugins,
          ),
          LiteSettingRow(
            key: const ValueKey<String>('lite-setting-audio'),
            title: '高级音频设置',
            value: 'AUDIO',
            onTap: onAudioSettings,
          ),
          if (showStatusBarLyrics)
            LiteSettingRow(
              key: const ValueKey<String>('lite-setting-status-bar-lyrics'),
              title: '状态栏歌词',
              subtitle: '悬浮窗显示当前歌词',
              value: statusBarLyricsEnabled ? '已开启' : '已关闭',
              onTap: onStatusBarLyrics,
            ),
          if (controller.lyriconAvailable)
            MergeSemantics(
              child: LiteSettingRow(
                key: const ValueKey<String>('lite-setting-lyricon'),
                title: lyriconSettingsTitle,
                subtitle: settings.lyriconDescription,
                value: '',
                onTap: canToggleLyricon
                    ? () => _setLyricon(context, !settings.lyriconEnabled)
                    : null,
                control: _LiteLyriconToggle(
                  key: const ValueKey<String>('lite-lyricon-toggle'),
                  value: settings.lyriconEnabled,
                  onChanged: canToggleLyricon
                      ? (enabled) => _setLyricon(context, enabled)
                      : null,
                ),
              ),
            ),
          ?modeControl,
          const SizedBox(height: 28),
        ],
      );
    },
  );

  Future<void> _chooseQuality(
    BuildContext context,
    ProviderDescriptor provider,
    List<Map<String, Object?>> options,
  ) async {
    final String? value = await showLiteDialog<String>(
      context: context,
      title: '音质设置',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (final Map<String, Object?> option in options)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: LiteChoiceBox(
                label: '${option['label'] ?? option['id']}',
                selected: '${option['id']}' == settings.quality,
                onTap: () => Navigator.pop(context, '${option['id']}'),
              ),
            ),
        ],
      ),
      actions: const <LiteDialogAction<String>>[
        LiteDialogAction<String>('取消', ''),
      ],
    );
    if (value == null || value.isEmpty || !context.mounted) return;
    final bool ok = await settings.setQuality(provider, value);
    if (context.mounted && !ok) _failure(context);
  }

  Future<void> _chooseUiScale(BuildContext context) async {
    final int? selected = await showLiteDialog<int>(
      context: context,
      title: '界面缩放',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (final int percent in <int>[
            for (int value = 50; value <= 300; value += 25) value,
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: LiteChoiceBox(
                label: '$percent%',
                selected: (settings.uiScale * 100).round() == percent,
                onTap: () => Navigator.pop(context, percent),
              ),
            ),
        ],
      ),
      actions: const <LiteDialogAction<int>>[LiteDialogAction<int>('取消', 0)],
    );
    if (selected == null || selected == 0 || !context.mounted) return;
    final bool ok = await settings.setUiScale(selected);
    if (context.mounted && !ok) _failure(context);
  }

  static void _failure(BuildContext context) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('设置未保存，请重试')));
  }

  Future<void> _setLyricon(BuildContext context, bool enabled) async {
    if (settings.busy) return;
    final bool ok = await settings.setLyriconEnabled(enabled);
    if (context.mounted && !ok) _failure(context);
  }
}

/// Lite 专用的紧凑开关：沿用设置页的纸面、线框和琥珀色，不使用 Material 默认蓝色。
class _LiteLyriconToggle extends StatelessWidget {
  const _LiteLyriconToggle({required this.value, this.onChanged, super.key});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    final bool enabled = onChanged != null;
    final VoidCallback? activate = enabled ? () => onChanged!(!value) : null;

    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      checked: value,
      label: lyriconSettingsTitle,
      value: value ? '开启' : '关闭',
      onTap: activate,
      child: InkWell(
        onTap: activate,
        child: Opacity(
          opacity: enabled ? 1 : .55,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            width: 58,
            height: 30,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: value
                  ? LitePalette.amber.withValues(alpha: .18)
                  : palette.surface,
              border: Border.all(
                color: value ? LitePalette.amber : palette.line,
                width: .8,
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Align(
                  alignment: value
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      value ? 'ON' : 'OFF',
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 8,
                        fontWeight: FontWeight.w700,
                        letterSpacing: .6,
                      ),
                    ),
                  ),
                ),
                AnimatedAlign(
                  alignment: value
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOut,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: value ? palette.ink : palette.muted,
                    ),
                    child: const SizedBox(width: 22, height: 22),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
