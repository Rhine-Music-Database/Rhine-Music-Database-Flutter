import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/core/mode/mode_store.dart';
import 'package:rhine_music_database/platform/linux_mode_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('rhine-linux-mode-');
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  test('resolves the shared XDG configuration path', () {
    expect(
      resolveLinuxModePath(
        environment: <String, String>{
          'XDG_CONFIG_HOME': '/tmp/custom-config',
          'HOME': '/tmp/home',
        },
      ),
      '/tmp/custom-config/rhine-music-database/mode',
    );
    expect(
      resolveLinuxModePath(environment: <String, String>{'HOME': '/tmp/home'}),
      '/tmp/home/.config/rhine-music-database/mode',
    );
  });

  test('round-trips Full and Lite through the shared mode file', () async {
    final String path = '${temp.path}/config/rhine-music-database/mode';
    final LinuxModeStore store = LinuxModeStore(path: path);

    expect(await store.read(), ModeSelection.missing);
    await store.write(RhineMode.full);
    expect((await File(path).readAsString()).trim(), 'full');
    expect(await store.read(), ModeSelection.full);
    await store.write(RhineMode.lite);
    expect(await store.read(), ModeSelection.lite);
  });

  test('rejects an invalid shared mode value', () async {
    final String path = '${temp.path}/mode';
    await File(path).writeAsString('invalid\n');
    expect(await LinuxModeStore(path: path).read(), ModeSelection.invalid);
  });

  test('migrates the legacy SharedPreferences mode once', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'rhine.mode': 'lite',
    });
    final String path = '${temp.path}/mode';
    final LinuxModeStore store = LinuxModeStore(path: path);

    expect(await store.read(), ModeSelection.lite);
    expect((await File(path).readAsString()).trim(), 'lite');

    await File(path).writeAsString('full\n');
    expect(await store.read(), ModeSelection.full);
  });
}
