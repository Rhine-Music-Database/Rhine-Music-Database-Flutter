import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/bridge/node_runtime.dart';
import 'package:rhine_music_database/platform/linux_plugin_bridge.dart';
import 'package:rhine_music_database/provider/plugin_bridge.dart';

Future<void> _writeBridgeFixture(Directory resourcesRoot) async {
  final Directory bridge = Directory(
    '${resourcesRoot.path}/MusicBridge',
  )..createSync(recursive: true);
  await File('MusicBridge/ios-runtime.cjs').copy('${bridge.path}/ios-runtime.cjs');
  File('${bridge.path}/worker.cjs').writeAsStringSync(r'''
const readline = require('node:readline');
readline.createInterface({ input: process.stdin }).on('line', (line) => {
  let message;
  try {
    message = JSON.parse(line);
  } catch {
    return;
  }
  if (!message || typeof message.id !== 'number') {
    return;
  }
  if (message.route === '/native/fixture/fail') {
    process.stdout.write(JSON.stringify({
      id: message.id,
      body: { code: 400, message: 'fixture failure', errorKey: 'fixture.bad' },
      cookies: ['sid=failed'],
    }) + '\n');
    return;
  }
  process.stdout.write(JSON.stringify({
    id: message.id,
    body: {
      code: 200,
      value: {
        args: message.params?.args ?? [],
        env: message.env ?? {},
        cookies: message.cookies ?? {},
      },
    },
    cookies: ['sid=abc'],
    sessionSecret: { token: 'secret' },
    undeclared: 'discard',
  }) + '\n');
});
''');
}

void main() {
  test('bridge paths prefer the staged bundle and follow XDG roots', () async {
    final Directory temp =
        await Directory.systemTemp.createTemp('rhine-linux-paths-');
    addTearDown(() async {
      if (await temp.exists()) {
        await temp.delete(recursive: true);
      }
    });
    final Directory bundle = Directory('${temp.path}/bundle')..createSync();
    final File executable = File('${bundle.path}/rhine_music_database')
      ..writeAsStringSync('');
    final Directory bridge =
        Directory('${bundle.path}/data/music_bridge/MusicBridge')
          ..createSync(recursive: true);
    File('${bridge.path}/ios-runtime.cjs').writeAsStringSync('');
    File('${bridge.path}/worker.cjs').writeAsStringSync('');
    File('${bridge.path}/node').writeAsStringSync('');

    final String? root = findLinuxMusicBridgeRoot(
      executablePath: executable.path,
      environment: const <String, String>{},
      workingDirectory: temp.path,
    );
    expect(root, '${bundle.path}/data/music_bridge');
    expect(
      resolveLinuxNodeExecutable(resourcesRoot: root),
      '${bridge.path}/node',
    );
    expect(
      resolveLinuxDataRoot(
        environment: const <String, String>{
          'XDG_DATA_HOME': '/var/lib/rhine-test',
          'HOME': '/home/ignored',
        },
      ),
      '/var/lib/rhine-test/$linuxApplicationId',
    );
    expect(
      resolveLinuxCacheRoot(
        environment: const <String, String>{'HOME': '/home/rhine'},
      ),
      '/home/rhine/.cache/$linuxApplicationId',
    );
  });

  test('Linux plugin bridge spawns Node and proxies the worker protocol',
      () async {
    final Directory temp =
        await Directory.systemTemp.createTemp('rhine-linux-bridge-');
    addTearDown(() async {
      if (await temp.exists()) {
        await temp.delete(recursive: true);
      }
    });
    final Directory resources = Directory('${temp.path}/resources');
    final Directory data = Directory('${temp.path}/data');
    final Directory cache = Directory('${temp.path}/cache');
    await _writeBridgeFixture(resources);

    final LinuxPluginBridgeBackend backend = LinuxPluginBridgeBackend(
      resourcesRoot: resources.path,
      dataRoot: data.path,
      cacheRoot: cache.path,
      nodeExecutable: 'node',
      runtime: NodeRuntime.createIsolatedForTest(),
    );
    addTearDown(backend.dispose);

    final reply = await backend.request(
      'fixture',
      'echo',
      <Object?>['one'],
      <String, Object?>{'cookie': 'yes'},
      <String, String>{'RHINE_TEST_DATA': r'$dataDir/state.json'},
      <String>['sessionSecret', 'missing'],
    );

    expect(reply.ok, isTrue);
    expect(reply.map['args'], <Object?>['one']);
    expect(reply.map['cookies'], <String, Object?>{'cookie': 'yes'});
    final Map<String, Object?> environment =
        reply.map['env']! as Map<String, Object?>;
    final String statePath = environment['RHINE_TEST_DATA']! as String;
    expect(statePath.endsWith('/plugin-data/fixture/state.json'), isTrue);
    expect(Directory(File(statePath).parent.path).existsSync(), isTrue);
    expect(reply.cookies, <String>['sid=abc']);
    expect(reply.secrets, <String, Object?>{
      'sessionSecret': <String, Object?>{'token': 'secret'},
    });

    final PluginBridgeStatus status = await backend.status();
    expect(status.running, isTrue);
    expect(status.resources, resources.path);
    expect(status.plugins, '${data.path}/plugins');
    expect(status.worker, isTrue);
    expect(await backend.filesDir(), data.path);

    final failure = await backend.request('fixture', 'fail');
    expect(failure.ok, isFalse);
    expect(failure.error, 'fixture failure');
    expect(failure.cookies, <String>['sid=failed']);

    await backend.restart();
    final restarted = await backend.request(
      'fixture',
      'echo',
      <Object?>['two'],
    );
    expect(restarted.ok, isTrue);
    expect(restarted.map['args'], <Object?>['two']);
  });
}
