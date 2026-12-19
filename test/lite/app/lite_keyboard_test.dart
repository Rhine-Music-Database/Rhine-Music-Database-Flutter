// [file] lite_keyboard_test.dart - 区块索引: [bindings] [focus]
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/lite/app/lite_keyboard.dart';
import 'package:rhine_music_database/lite/app/lite_theme.dart';

KeyDownEvent _down(LogicalKeyboardKey key) => KeyDownEvent(
  physicalKey: PhysicalKeyboardKey.keyA,
  logicalKey: key,
  timeStamp: Duration.zero,
);

void main() {
  test('key bindings are platform-independent and cover transport keys', () {
    expect(liteKeyBindings[LogicalKeyboardKey.space], LiteKeyAction.togglePlay);
    expect(
      liteKeyBindings[LogicalKeyboardKey.mediaPlayPause],
      LiteKeyAction.togglePlay,
    );
    expect(
      liteKeyBindings[LogicalKeyboardKey.arrowRight],
      LiteKeyAction.nextTrack,
    );
    expect(
      liteKeyBindings[LogicalKeyboardKey.arrowLeft],
      LiteKeyAction.previousTrack,
    );
    expect(liteKeyBindings[LogicalKeyboardKey.arrowUp], LiteKeyAction.volumeUp);
    expect(
      liteKeyBindings[LogicalKeyboardKey.arrowDown],
      LiteKeyAction.volumeDown,
    );
    expect(liteKeyBindings[LogicalKeyboardKey.keyJ], LiteKeyAction.seekBack);
    expect(liteKeyBindings[LogicalKeyboardKey.keyL], LiteKeyAction.seekForward);
    expect(liteKeyBindings[LogicalKeyboardKey.keyQ], LiteKeyAction.openQueue);
    expect(liteKeyBindings[LogicalKeyboardKey.escape], LiteKeyAction.back);
    expect(
      liteKeyBindings[LogicalKeyboardKey.digit1],
      LiteKeyAction.archiveTab,
    );
    expect(liteKeyBindings[LogicalKeyboardKey.digit2], LiteKeyAction.searchTab);
    expect(
      liteKeyBindings[LogicalKeyboardKey.digit3],
      LiteKeyAction.discoverTab,
    );
    expect(
      liteKeyBindings[LogicalKeyboardKey.digit4],
      LiteKeyAction.settingsTab,
    );
    expect(
      liteKeyBindings[LogicalKeyboardKey.pageUp],
      LiteKeyAction.previousPage,
    );
    expect(
      liteKeyBindings[LogicalKeyboardKey.pageDown],
      LiteKeyAction.nextPage,
    );
    expect(
      liteKeyBindings[LogicalKeyboardKey.numpad1],
      LiteKeyAction.archiveTab,
    );
    expect(
      liteKeyBindings[LogicalKeyboardKey.numpad2],
      LiteKeyAction.searchTab,
    );
  });

  test('keyup and modified combinations are not stolen', () {
    expect(
      liteKeyActionFor(
        KeyUpEvent(
          physicalKey: PhysicalKeyboardKey.space,
          logicalKey: LogicalKeyboardKey.space,
          timeStamp: Duration.zero,
        ),
      ),
      isNull,
    );
    expect(liteKeyActionFor(_down(LogicalKeyboardKey.keyZ)), isNull);

    HardwareKeyboard.instance.handleKeyEvent(
      KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.controlLeft,
        logicalKey: LogicalKeyboardKey.controlLeft,
        timeStamp: Duration.zero,
      ),
    );
    expect(liteKeyActionFor(_down(LogicalKeyboardKey.space)), isNull);
    HardwareKeyboard.instance.handleKeyEvent(
      KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.controlLeft,
        logicalKey: LogicalKeyboardKey.controlLeft,
        timeStamp: Duration.zero,
      ),
    );
  });

  testWidgets(
    'keyboard actions fire outside text fields and stay out of them',
    (tester) async {
      final actions = <LiteKeyAction>[];
      final focus = FocusNode(debugLabel: 'field');
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LiteKeyboard(
              onAction: actions.add,
              child: Material(
                child: Column(
                  children: <Widget>[
                    TextField(focusNode: focus),
                    const SizedBox(height: 40),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(actions, <LiteKeyAction>[
        LiteKeyAction.togglePlay,
        LiteKeyAction.back,
      ]);

      actions.clear();
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(
        actions,
        isEmpty,
        reason:
            'text field owns Space and arrows; shell must not toggle playback',
      );

      // Esc 始终表示返回，即使焦点在输入框里。
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(actions, <LiteKeyAction>[LiteKeyAction.back]);
    },
  );

  test('Lite scroll behavior accepts mouse and stylus dragging', () {
    const LiteScrollBehavior behavior = LiteScrollBehavior();
    expect(
      behavior.dragDevices,
      containsAll(<PointerDeviceKind>[
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.stylus,
        PointerDeviceKind.trackpad,
      ]),
    );
  });

  testWidgets(
    'mouse press and drag scrolls a Lite list without needing a wheel',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          scrollBehavior: const LiteScrollBehavior(),
          home: Scaffold(
            body: ListView(
              children: <Widget>[
                for (int i = 0; i < 60; i++)
                  SizedBox(height: 48, child: Text('row $i')),
              ],
            ),
          ),
        ),
      );
      final ScrollPosition position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      expect(position.pixels, 0);

      final TestGesture gesture = await tester.startGesture(
        const Offset(200, 400),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, -240));
      await tester.pump();
      expect(
        position.pixels,
        greaterThan(0),
        reason: 'mouse drag must scroll the Lite list on Linux desktop',
      );
      await gesture.up();
      await tester.pumpAndSettle();
    },
  );

  testWidgets('shell recovers keyboard focus after tapping the list', (
    tester,
  ) async {
    final actions = <LiteKeyAction>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiteKeyboard(
            onAction: actions.add,
            child: ListView(
              children: <Widget>[
                for (int i = 0; i < 10; i++)
                  SizedBox(height: 50, child: Text('item $i')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 点一下列表：鼠标按下会把主焦点清掉（Flutter 的点击路由会 unfocus），
    // 随后的键盘按键必须仍然能落到壳层。
    await tester.tap(find.text('item 2'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(actions, contains(LiteKeyAction.togglePlay));
  });
}
