// [file] lite_keyboard.dart - 区块索引: [lite-key-bindings] [lite-keyboard]
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// [lite-key-bindings] LiteKeyAction
/// 行动模式的固定键位。键位与平台无关：桌面键盘、Android 外接键盘、电视遥控器
/// 的按键都按 `LogicalKeyboardKey` 解释，不读 platform，也不做 Ctrl 前缀。
enum LiteKeyAction {
  togglePlay,
  nextTrack,
  previousTrack,
  volumeUp,
  volumeDown,
  seekBack,
  seekForward,
  openQueue,
  back,
  archiveTab,
  searchTab,
  discoverTab,
  settingsTab,
  previousPage,
  nextPage,
}

final Map<LogicalKeyboardKey, LiteKeyAction> liteKeyBindings =
    <LogicalKeyboardKey, LiteKeyAction>{
      LogicalKeyboardKey.space: LiteKeyAction.togglePlay,
      LogicalKeyboardKey.mediaPlayPause: LiteKeyAction.togglePlay,
      LogicalKeyboardKey.mediaPlay: LiteKeyAction.togglePlay,
      LogicalKeyboardKey.mediaPause: LiteKeyAction.togglePlay,
      LogicalKeyboardKey.arrowRight: LiteKeyAction.nextTrack,
      LogicalKeyboardKey.mediaTrackNext: LiteKeyAction.nextTrack,
      LogicalKeyboardKey.arrowLeft: LiteKeyAction.previousTrack,
      LogicalKeyboardKey.mediaTrackPrevious: LiteKeyAction.previousTrack,
      LogicalKeyboardKey.arrowUp: LiteKeyAction.volumeUp,
      LogicalKeyboardKey.arrowDown: LiteKeyAction.volumeDown,
      LogicalKeyboardKey.keyJ: LiteKeyAction.seekBack,
      LogicalKeyboardKey.keyL: LiteKeyAction.seekForward,
      LogicalKeyboardKey.keyQ: LiteKeyAction.openQueue,
      LogicalKeyboardKey.escape: LiteKeyAction.back,
      LogicalKeyboardKey.browserBack: LiteKeyAction.back,
      LogicalKeyboardKey.goBack: LiteKeyAction.back,
      LogicalKeyboardKey.digit1: LiteKeyAction.archiveTab,
      LogicalKeyboardKey.digit2: LiteKeyAction.searchTab,
      LogicalKeyboardKey.digit3: LiteKeyAction.discoverTab,
      LogicalKeyboardKey.digit4: LiteKeyAction.settingsTab,
      // 小键盘的 Tab 快捷同样落到 1–4；NumLock 关闭时部分键盘会报
      // End/Down/PageDown等布局键，那些仍按原有含义处理，不混进底栏切换。
      LogicalKeyboardKey.numpad1: LiteKeyAction.archiveTab,
      LogicalKeyboardKey.numpad2: LiteKeyAction.searchTab,
      LogicalKeyboardKey.numpad3: LiteKeyAction.discoverTab,
      LogicalKeyboardKey.numpad4: LiteKeyAction.settingsTab,
      LogicalKeyboardKey.pageUp: LiteKeyAction.previousPage,
      LogicalKeyboardKey.pageDown: LiteKeyAction.nextPage,
    };

/// 输入框里敲任意键（含空格、方向键、Esc 之外的按键）都交给 TextEditingController。
/// 只有 Esc 例外：它永远表示"返回上一级"，不能被困在输入框里。
///
/// 把密钥事件转成 [LiteKeyAction]；带修饰键的组合一律不抢（留给输入法与系统）。
LiteKeyAction? liteKeyActionFor(KeyEvent event) {
  if (event is! KeyDownEvent && event is! KeyRepeatEvent) return null;
  final HardwareKeyboard keyboard = HardwareKeyboard.instance;
  final bool modified =
      keyboard.isControlPressed ||
      keyboard.isAltPressed ||
      keyboard.isMetaPressed ||
      keyboard.isShiftPressed;
  if (modified) return null;
  return liteKeyBindings[event.logicalKey];
}

// [lite-keyboard] LiteKeyboard
/// 包住整个行动模式壳层，消费固定键位；未命中的键原样放行，底部导航、焦点
/// 遍历与各页面自己的控件都保持现有行为。
class LiteKeyboard extends StatefulWidget {
  const LiteKeyboard({super.key, required this.onAction, required this.child});

  final ValueChanged<LiteKeyAction> onAction;
  final Widget child;

  @override
  State<LiteKeyboard> createState() => _LiteKeyboardState();
}

class _LiteKeyboardState extends State<LiteKeyboard> {
  final FocusNode _focus = FocusNode(
    debugLabel: 'lite-keyboard',
    skipTraversal: true,
  );
  bool _focusAttached = false;

  @override
  void initState() {
    super.initState();
    // 和 Full 的 HUD 焦点层同一做法：壳层先拿焦点，锁定输入框以外的地方都能
    // 收到方向键；输入框被点中后焦点移走，规则在 _onKeyEvent 里按祖先判断。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_focus.hasFocus) _focus.requestFocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 冷启动时壳层子树还没建好，postFrame 那次请求也会丢；依赖变化（首帧
    // 主题/媒体查询到位）时再要一次焦点，确保桌面键盘开箱就有接收者。
    if (!_focusAttached) {
      _focusAttached = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_focus.hasFocus) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    final LiteKeyAction? action = liteKeyActionFor(event);
    if (action == null) return KeyEventResult.ignored;
    if (action != LiteKeyAction.back && _focusIsInTextField()) {
      return KeyEventResult.ignored;
    }
    widget.onAction(action);
    return KeyEventResult.handled;
  }

  /// TextField 的 `FocusNode` 属于 `EditableText` 内部的 `Focus`；焦点元素
  /// 本身就是 `EditableTextState.build` 的产物，因此沿元素的祖先链一定能
  /// 找到 `EditableTextState`（`_Editable` 只是更深一层，不能靠渲染对象判定）。
  bool _focusIsInTextField() {
    final FocusNode? focus = FocusManager.instance.primaryFocus;
    if (focus == null) return false;
    final BuildContext? context = focus.context;
    if (context == null) return false;
    return context.findAncestorStateOfType<EditableTextState>() != null;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _focus,
    autofocus: true,
    onKeyEvent: _onKeyEvent,
    child: widget.child,
  );
}
