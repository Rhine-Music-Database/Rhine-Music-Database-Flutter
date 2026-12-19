import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/core/mode/mode_store.dart';
import 'package:rhine_music_database/entry/entry_app.dart';
import 'package:rhine_music_database/entry/platform_entry.dart';
import 'package:rhine_music_database/platform/linux_full_mode.dart';

class _Store implements ModeStore {
  _Store(this.selection);

  ModeSelection selection;
  final List<RhineMode> writes = <RhineMode>[];

  @override
  Future<ModeSelection> read() async => selection;

  @override
  Future<void> write(RhineMode mode) async {
    writes.add(mode);
    selection = switch (mode) {
      RhineMode.full => ModeSelection.full,
      RhineMode.lite => ModeSelection.lite,
    };
  }
}

class _FullMode implements LinuxFullModePort {
  _FullMode({this.error});

  final Object? error;
  int launches = 0;

  @override
  Future<void> launch() async {
    launches += 1;
    if (error != null) {
      throw error!;
    }
  }
}

Widget _stub(String label) => MaterialApp(home: Text(label));

void main() {
  testWidgets('Android keeps the native mode handoff surface', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(const PlatformEntryApp());
      await tester.pump();
      expect(find.byType(EntryApp), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Linux hands FullMode to the bundled Qt host', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final _Store store = _Store(ModeSelection.missing);
      final _FullMode full = _FullMode();
      bool exited = false;
      await tester.pumpWidget(
        PlatformEntryApp(
          linuxStore: store,
          liteBuilder: (_) => _stub('LITE'),
          fullModePort: full,
          exitApplication: () async {
            exited = true;
          },
        ),
      );
      await tester.pump();
      expect(find.text('选择使用模式'), findsOneWidget);

      await tester.tap(find.byKey(const Key('entry-full')));
      await tester.pump();
      await tester.pump();

      expect(store.writes, <RhineMode>[RhineMode.full]);
      expect(full.launches, 1);
      expect(exited, isTrue);
      expect(find.text('正在启动驻派模式…'), findsOneWidget);
      expect(find.text('LITE'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Linux launches stored FullMode before showing a Flutter app', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final _Store store = _Store(ModeSelection.full);
      final _FullMode full = _FullMode();
      bool exited = false;
      await tester.pumpWidget(
        PlatformEntryApp(
          linuxStore: store,
          liteBuilder: (_) => _stub('LITE'),
          fullModePort: full,
          exitApplication: () async {
            exited = true;
          },
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(store.writes, <RhineMode>[RhineMode.full]);
      expect(full.launches, 1);
      expect(exited, isTrue);
      expect(find.text('选择使用模式'), findsNothing);
      expect(find.text('LITE'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Linux restores a stored Lite selection without prompting', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final _Store store = _Store(ModeSelection.lite);
      await tester.pumpWidget(
        PlatformEntryApp(
          linuxStore: store,
          liteBuilder: (_) => _stub('LITE'),
          fullModePort: _FullMode(),
        ),
      );
      await tester.pumpAndSettle();

      expect(store.writes, <RhineMode>[RhineMode.lite]);
      expect(find.text('LITE'), findsOneWidget);
      expect(find.text('选择使用模式'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Linux surfaces a missing Qt FullMode host', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final _Store store = _Store(ModeSelection.missing);
      final _FullMode full = _FullMode(error: StateError('Qt host missing'));
      await tester.pumpWidget(
        PlatformEntryApp(
          linuxStore: store,
          liteBuilder: (_) => _stub('LITE'),
          fullModePort: full,
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('entry-full')));
      await tester.pump();
      await tester.pump();

      expect(full.launches, 1);
      expect(find.byKey(const Key('entry-error')), findsOneWidget);
      expect(find.textContaining('Qt host missing'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Linux exit crosses the host boundary', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      bool exited = false;
      await tester.pumpWidget(
        PlatformEntryApp(
          linuxStore: _Store(ModeSelection.missing),
          liteBuilder: (_) => _stub('LITE'),
          fullModePort: _FullMode(),
          exitApplication: () async {
            exited = true;
          },
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('entry-exit')));
      await tester.pump();
      expect(exited, isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
