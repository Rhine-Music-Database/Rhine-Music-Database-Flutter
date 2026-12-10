import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:rhine_music_database/provider/plugin_bridge.dart';
import 'package:rhine_music_database/provider/plugin_gateway.dart';
import 'package:rhine_music_database/provider/provider_descriptor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('plugin session restores declared secrets for the selected variant', () async {
    const channel = MethodChannel('test/plugin-session');
    final bridge = PluginBridgeClient(channel: channel);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final saved = <String, String>{'edition-preference': 'second'};
    final descriptor = ProviderDescriptor.parse(<String, Object?>{
      'schemaVersion': 2,
      'id': 'fixture',
      'display': <String, Object?>{},
      'capabilities': <String, Object?>{'login': true},
      'variants': [{'id': 'legacy'}],
      'credentials': {
        'variants': [{'id': 'first'}, {'id': 'second'}],
        'variantPreference': 'edition-preference',
        'responseSecrets': {'sessionState': r'$variant.session'},
        'inject': {'session': {'secret': r'$variant.session', 'object': true}},
      },
      'runtime': {'env': {'EDITION': r'$variant', 'DEVICE': r'$dataDir/device.json'}},
    });
    PluginGateway create({String? variant}) => PluginGateway.withPreferences(
      descriptor: descriptor,
      bridge: bridge,
      variant: variant,
      read: (key) => saved[key] ?? '',
      write: (key, value) => saved[key] = value,
    );
    final calls = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map<Object?, Object?>;
      calls.add(args);
      return <String, Object?>{
        'ok': true,
        if (args['operation'] == 'loginPoll') ...{
          'value': {'status': 'confirmed'},
          'cookies': ['sessionCookie=opaque'],
          'secrets': {'sessionState': {'token': 'fixture'}, 'undeclared': 'discard'},
        },
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final gateway = create();
    expect(gateway.variant, 'second');
    await gateway.pollLogin('qr-token');
    expect(calls.last['responseSecretKeys'], ['sessionState']);
    expect(calls.last['environment'], {'EDITION': 'second', 'DEVICE': r'$dataDir/device.json'});
    await create().account();
    expect(calls.last['cookies'], {'sessionCookie': 'opaque', 'session': {'token': 'fixture'}});
    await create(variant: 'first').account();
    expect(calls.last['cookies'], isEmpty);
    await create().logout();
    await create().account();
    expect(calls.last['cookies'], isEmpty);
  });
  test('responses arriving after logout cannot restore credentials', () async {
    const channel = MethodChannel('test/plugin-session-late');
    final bridge = PluginBridgeClient(channel: channel);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final pending = Completer<Map<String, Object?>>();
    final saved = <String, String>{};
    final descriptor = ProviderDescriptor.parse(<String, Object?>{
      'schemaVersion': 2,
      'id': 'fixture',
      'display': <String, Object?>{},
      'capabilities': <String, Object?>{'account': true},
      'credentials': {
        'responseSecrets': {'sessionState': 'session'},
      },
    });
    final gateway = PluginGateway.withPreferences(
      descriptor: descriptor,
      bridge: bridge,
      read: (key) => saved[key] ?? '',
      write: (key, value) => saved[key] = value,
    );
    messenger.setMockMethodCallHandler(channel, (_) => pending.future);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final accountRequest = gateway.account();
    await Future<void>.delayed(Duration.zero);
    await gateway.logout();
    pending.complete(<String, Object?>{
      'ok': true,
      'value': {'id': 'late-account'},
      'cookies': ['late=credential'],
      'secrets': {'sessionState': {'token': 'late'}},
    });
    await accountRequest;
    expect(saved, isEmpty);
  });
  test(
    'concurrent discover calls with the same page share one bridge request',
    () async {
      final _Bridge bridge = _Bridge();
      final PluginGateway gateway = PluginGateway(
        descriptor: ProviderDescriptor.parse(<String, Object?>{
          'schemaVersion': 2,
          'id': 'fake',
          'display': <String, Object?>{'name': '测试来源'},
          'capabilities': <String, Object?>{},
        }),
        bridge: bridge,
      );

      final Future<Map<String, Object?>> first = gateway.discover(
        tab: 'playlists',
        start: 0,
      );
      final Future<Map<String, Object?>> second = gateway.discover(
        tab: 'playlists',
        start: 0,
      );
      await Future<void>.delayed(Duration.zero);
      expect(bridge.requests, 1);

      bridge.complete(<String, Object?>{
        'items': <Object?>[
          <String, Object?>{'id': 'one'},
        ],
      });
      final Map<String, Object?> firstResult = await first;
      expect(firstResult['items'], isA<List<Object?>>());
      expect(await second, equals(firstResult));

      await gateway.discover(tab: 'playlists', start: 0);
      expect(bridge.requests, 2);
    },
  );
}

class _Bridge extends PluginBridgeClient {
  final Completer<PluginBridgeReply> _reply = Completer<PluginBridgeReply>();
  int requests = 0;

  void complete(Object? value) {
    _reply.complete(PluginBridgeReply(value: value));
  }

  @override
  Future<PluginBridgeReply> request(
    String provider,
    String operation, [
    Object? args = const <Object?>[],
    Map<String, Object?> cookies = const <String, Object?>{},
    Map<String, String> environment = const <String, String>{},
    List<String> responseSecretKeys = const <String>[],
  ]) {
    requests++;
    return _reply.future;
  }
}
