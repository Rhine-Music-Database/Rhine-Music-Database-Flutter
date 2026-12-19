import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/core/mode/mode_store.dart';
import 'package:rhine_music_database/entry/entry_app.dart';

class _Store implements ModeStore {
  _Store(this.selection, {this.readError});

  ModeSelection selection;
  final Object? readError;
  final List<RhineMode> writes = <RhineMode>[];

  @override
  Future<ModeSelection> read() async {
    final Object? error = readError;
    if (error != null) throw error;
    return selection;
  }

  @override
  Future<void> write(RhineMode mode) async {
    writes.add(mode);
    selection = switch (mode) {
      RhineMode.full => ModeSelection.full,
      RhineMode.lite => ModeSelection.lite,
    };
  }
}

class _Launcher implements ModeLauncher {
  final List<RhineMode> starts = <RhineMode>[];
  bool exited = false;
  Object? error;

  @override
  Future<void> start(RhineMode mode) async {
    final Object? failure = error;
    if (failure != null) throw failure;
    starts.add(mode);
  }

  @override
  Future<void> exit() async {
    exited = true;
  }
}

Future<void> _pumpEntry(WidgetTester tester, EntryApp app) async {
  await tester.pumpWidget(app);
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('missing mode presents the Flutter choice screen', (
    WidgetTester tester,
  ) async {
    final _Store store = _Store(ModeSelection.missing);
    final _Launcher launcher = _Launcher();
    await _pumpEntry(
      tester,
      EntryApp(store: store, launcher: launcher),
    );

    expect(find.text('选择使用模式'), findsOneWidget);
    expect(find.byKey(const Key('entry-full')), findsOneWidget);
    expect(find.byKey(const Key('entry-lite')), findsOneWidget);
    final Text heading = tester.widget<Text>(find.text('选择使用模式'));
    expect(heading.style?.color, const Color(0xFFECEEE2));
  });

  testWidgets('Full choice hands off to the native launcher', (
    WidgetTester tester,
  ) async {
    final _Store store = _Store(ModeSelection.missing);
    final _Launcher launcher = _Launcher();
    await _pumpEntry(
      tester,
      EntryApp(store: store, launcher: launcher),
    );

    await tester.tap(find.byKey(const Key('entry-full')));
    await tester.pump();

    expect(launcher.starts, <RhineMode>[RhineMode.full]);
  });

  testWidgets('a stored Lite choice starts without another prompt', (
    WidgetTester tester,
  ) async {
    final _Launcher launcher = _Launcher();
    await _pumpEntry(
      tester,
      EntryApp(store: _Store(ModeSelection.lite), launcher: launcher),
    );

    expect(launcher.starts, <RhineMode>[RhineMode.lite]);
    expect(find.text('选择使用模式'), findsNothing);
  });

  testWidgets('launcher failure stays visible and can be retried', (
    WidgetTester tester,
  ) async {
    final _Store store = _Store(ModeSelection.full);
    final _Launcher launcher = _Launcher()
      ..error = StateError('native start failed');
    await _pumpEntry(
      tester,
      EntryApp(store: store, launcher: launcher),
    );

    expect(find.byKey(const Key('entry-error')), findsOneWidget);
    expect(find.textContaining('native start failed'), findsOneWidget);
    expect(find.byKey(const Key('entry-retry')), findsOneWidget);
  });

  testWidgets('mode store read failure stays at the launch surface', (
    WidgetTester tester,
  ) async {
    final _Launcher launcher = _Launcher();
    await _pumpEntry(
      tester,
      EntryApp(
        store: _Store(
          ModeSelection.missing,
          readError: StateError('mode read failed'),
        ),
        launcher: launcher,
      ),
    );

    expect(launcher.starts, isEmpty);
    expect(find.byKey(const Key('entry-error')), findsOneWidget);
    expect(find.textContaining('mode read failed'), findsOneWidget);
    expect(find.byKey(const Key('entry-retry')), findsOneWidget);
  });

  testWidgets('invalid mode can be retried or exited', (
    WidgetTester tester,
  ) async {
    final _Launcher launcher = _Launcher();
    await _pumpEntry(
      tester,
      EntryApp(store: _Store(ModeSelection.invalid), launcher: launcher),
    );

    expect(find.text('已保存的使用模式无效。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('entry-exit')));
    await tester.pump();
    expect(launcher.exited, isTrue);
  });
}
