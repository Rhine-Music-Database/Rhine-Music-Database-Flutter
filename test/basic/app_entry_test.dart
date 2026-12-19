// 生产组合根保持独立，共用放行后的系统栏和诊断初始化。
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/core/diagnostics/flutter_bootstrap.dart';
import 'package:rhine_music_database/entry/platform_entry.dart';

String _code(String path) =>
    File(path)
        .readAsStringSync()
        .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
        .replaceAll(RegExp(r'^\s*//[^\n]*', multiLine: true), '');

void main() {
  test('Flutter 入口按平台选择宿主，Android 保持原生交接', () {
    final String entry = _code('lib/main.dart');
    expect(entry, contains("import 'entry/platform_entry.dart';"));
    expect(entry, contains('runRhineApp(const PlatformEntryApp())'));
    expect(entry, isNot(contains('BasicApp')));
    expect(entry, isNot(contains('MaterialApp')));
    expect(entry, isNot(contains('ConsentGate')));
    expect(entry, isNot(contains('runApp(')));

    const PlatformEntryApp app = PlatformEntryApp();
    expect(app.linuxStore, isNull);
    expect(app.fullModePort, isNull);
  });

  test('共享启动先准备 binding 与系统栏，再挂载诊断包裹的 root', () {
    final String bootstrap = _code(
      'lib/core/diagnostics/flutter_bootstrap.dart',
    );
    final List<String> calls = <String>[
      'WidgetsFlutterBinding.ensureInitialized()',
      'SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)',
      'SystemChrome.setSystemUIOverlayStyle(',
      'SentryFlutter.init(',
      'appRunner: () => runApp(',
      'SentryWidget(',
      'ClarityWidget(app: root, clarityConfig: config)',
    ];
    int previous = -1;
    for (final String call in calls) {
      final Match match = RegExp(RegExp.escape(call))
          .allMatches(bootstrap)
          .single;
      expect(match.start, greaterThan(previous), reason: call);
      previous = match.start;
    }
    expect(bootstrap, contains('ClarityConfig('));
    expect(bootstrap, isNot(contains('ConsentGate')));
    expect(bootstrap, contains('options.nativeDatabasePath'));
  });

  test('Clarity only mounts on supported mobile targets', () {
    expect(claritySupportedOn(TargetPlatform.android), isTrue);
    expect(claritySupportedOn(TargetPlatform.iOS), isTrue);
    expect(claritySupportedOn(TargetPlatform.linux), isFalse);
    expect(claritySupportedOn(TargetPlatform.windows), isFalse);
    expect(claritySupportedOn(TargetPlatform.macOS), isFalse);
  });

  test('进程内先后进入入口与 Lite 时诊断 SDK 只初始化一次', () {
    final String bootstrap = _code(
      'lib/core/diagnostics/flutter_bootstrap.dart',
    );
    // 第二次只需要换 root：重复 init 会关掉 Sentry 的旧 hub 并重装集成。
    expect(bootstrap, contains('if (_diagnosticsInstalled)'));
    expect(bootstrap, contains('runApp(root)'));
    final int guard = bootstrap.indexOf('if (_diagnosticsInstalled)');
    final int sentry = bootstrap.indexOf('SentryFlutter.init(');
    expect(guard, greaterThanOrEqualTo(0));
    expect(sentry, greaterThan(guard));
  });
}
