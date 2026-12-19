// [file] basic_mode_setting.dart - 区块索引: [basic-mode-setting]
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/mode/mode_settings_controller.dart';
import '../core/mode/mode_store.dart';

// [basic-mode-setting] BasicModeSetting
/// Full counterpart: `lib/lite/widgets/lite_mode_setting.dart`.
class BasicModeSetting extends StatefulWidget {
  const BasicModeSetting({
    required this.foreground,
    required this.background,
    this.store = const AndroidModeStore(),
    super.key,
  });

  final Color foreground;
  final Color background;
  final ModeStore store;

  @override
  State<BasicModeSetting> createState() => _BasicModeSettingState();
}

class _BasicModeSettingState extends State<BasicModeSetting> {
  late final ModeSettingsController _settings;

  @override
  void initState() {
    super.initState();
    _settings = ModeSettingsController(
      runningMode: RhineMode.full,
      store: widget.store,
    );
    unawaited(_settings.load());
  }

  @override
  void dispose() {
    _settings.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final RhineMode? mode = await showDialog<RhineMode>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('模式切换'),
        children: <Widget>[
          for (final RhineMode mode in RhineMode.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, mode),
              child: Text(modeLabel(mode)),
            ),
        ],
      ),
    );
    if (mode == null || !mounted) return;
    final bool saved = await _settings.select(mode);
    if (!mounted || (saved && !_settings.restartNeeded)) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(saved ? modeRestartHint : '未保存模式，请重试。')),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _settings,
    builder: (context, _) {
      final RhineMode? stored = _settings.storedMode;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Material(
          color: widget.background,
          child: ListTile(
        textColor: widget.foreground,
        iconColor: widget.foreground,
        title: const Text('模式切换'),
        subtitle: Text(
          _settings.retryRead
              ? '无法读取模式。点击重试。'
              : _settings.busy
              ? '正在读取或保存模式…'
              : _settings.restartNeeded
              ? '下次启动：${modeLabel(stored!)}\n$modeRestartHint'
              : modeLabel(stored ?? RhineMode.full),
        ),
        trailing: _settings.busy
            ? null
            : Icon(
                _settings.retryRead
                    ? LucideIcons.refreshCw
                    : LucideIcons.chevronRight,
              ),
        onTap: _settings.busy
            ? null
            : _settings.retryRead
            ? _settings.load
            : _settings.canChoose
            ? _choose
            : null,
          ),
        ),
      );
    },
  );
}
