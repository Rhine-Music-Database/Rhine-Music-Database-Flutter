import 'dart:io' show pid;

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/platform/linux_mpris.dart';
import 'package:rhine_music_database/platform/linux_platform_services.dart';
import 'package:rhine_music_database/platform/media_session.dart';

class _FakeDBusClient extends DBusClient {
  _FakeDBusClient(this.replies)
    : super(
        DBusAddress('unix:path=/nonexistent-rhine-test-bus'),
        messageBus: false,
      );

  final List<DBusRequestNameReply> replies;
  final List<String> requestedNames = <String>[];
  final List<DBusSignalRecord> signals = <DBusSignalRecord>[];
  DBusObject? object;
  bool closed = false;
  bool unregistered = false;
  bool released = false;
  int _replyIndex = 0;

  @override
  Future<DBusRequestNameReply> requestName(
    String name, {
    Set<DBusRequestNameFlag> flags = const <DBusRequestNameFlag>{},
  }) async {
    requestedNames.add(name);
    final int index = _replyIndex < replies.length
        ? _replyIndex++
        : replies.length - 1;
    return replies[index];
  }

  @override
  Future<void> registerObject(DBusObject object) async {
    this.object = object;
    object.client = this;
  }

  @override
  Future<void> unregisterObject(DBusObject object) async {
    unregistered = true;
    object.client = null;
  }

  @override
  Future<DBusReleaseNameReply> releaseName(String name) async {
    released = true;
    return DBusReleaseNameReply.released;
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  Future<void> emitSignal({
    String? destination,
    required DBusObjectPath path,
    required String interface,
    required String name,
    Iterable<DBusValue> values = const <DBusValue>[],
  }) async {
    signals.add(
      DBusSignalRecord(
        interface: interface,
        name: name,
        values: List<DBusValue>.of(values),
      ),
    );
  }
}

class DBusSignalRecord {
  const DBusSignalRecord({
    required this.interface,
    required this.name,
    required this.values,
  });

  final String interface;
  final String name;
  final List<DBusValue> values;
}

class _FakeMprisSession implements LinuxMprisSession {
  final List<MediaSessionState> updates = <MediaSessionState>[];
  int stops = 0;
  bool disposed = false;

  @override
  Future<void> update(MediaSessionState state) async {
    updates.add(state);
  }

  @override
  Future<void> stop() async {
    stops += 1;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

Future<DBusValue?> _property(
  DBusObject object,
  String interface,
  String name,
) async {
  final DBusMethodResponse response = await object.getProperty(interface, name);
  if (response is DBusMethodErrorResponse) {
    return null;
  }
  return (response as DBusGetPropertyResponse).values.single.asVariant();
}

void main() {
  test('MPRIS registers a fallback name and reflects real playback state',
      () async {
    DateTime now = DateTime.utc(2026, 12, 18, 12);
    final List<String> actions = <String>[];
    bool quit = false;
    final _FakeDBusClient client = _FakeDBusClient(
      <DBusRequestNameReply>[
        DBusRequestNameReply.exists,
        DBusRequestNameReply.primaryOwner,
      ],
    );
    final LinuxMprisService service = LinuxMprisService(
      clientFactory: () => client,
      clock: () => now,
      onAction: actions.add,
      onQuit: () async {
        quit = true;
      },
    );

    expect(await service.start(), isTrue);
    expect(client.requestedNames, <String>[
      mprisServiceName,
      '$mprisServiceName.instance$pid',
    ]);
    expect(service.serviceName, '$mprisServiceName.instance$pid');
    final DBusObject object = client.object!;

    await service.update(
      const MediaSessionState(
        playing: true,
        positionMs: 5000,
        durationMs: 10000,
        title: 'Song',
        artist: 'Artist',
        album: 'Album',
        coverPath: '/tmp/cover.jpg',
        volume: 0.5,
        loopStatus: 'Track',
        shuffle: false,
      ),
    );
    expect(
      (await _property(
        object,
        mprisPlayerInterface,
        'PlaybackStatus',
      ))!.asString(),
      'Playing',
    );
    final DBusDict metadata =
        (await _property(
              object,
              mprisPlayerInterface,
              'Metadata',
            ))!
            as DBusDict;
    final Map<String, DBusValue> metadataMap = metadata.mapStringVariant();
    expect(metadataMap['xesam:title']!.asString(), 'Song');
    expect(metadataMap['xesam:artist']!.asStringArray(), <String>['Artist']);
    expect(metadataMap['mpris:length']!.asInt64(), 10000000);
    expect(
      metadataMap['mpris:artUrl']!.asString(),
      Uri.file('/tmp/cover.jpg').toString(),
    );
    expect(
      client.signals.any((DBusSignalRecord signal) {
        return signal.name == 'PropertiesChanged';
      }),
      isTrue,
    );

    now = now.add(const Duration(seconds: 2));
    expect(
      (await _property(
        object,
        mprisPlayerInterface,
        'Position',
      ))!.asInt64(),
      7000000,
    );

    await object.handleMethodCall(
      const DBusMethodCall(
        sender: null,
        interface: mprisPlayerInterface,
        name: 'Pause',
      ),
    );
    expect(actions.last, 'pause');

    await object.handleMethodCall(
      const DBusMethodCall(
        sender: null,
        interface: mprisPlayerInterface,
        name: 'Stop',
      ),
    );
    expect(actions.last, 'stop');

    await object.handleMethodCall(
      const DBusMethodCall(
        sender: null,
        interface: mprisPlayerInterface,
        name: 'Seek',
        values: <DBusValue>[DBusInt64(1000000)],
      ),
    );
    expect(actions.last, 'rhine.media.SEEK:8000');
    expect(
      client.signals.last.name,
      'Seeked',
    );
    expect(client.signals.last.values.single.asInt64(), 8000000);

    await object.setProperty(
      mprisPlayerInterface,
      'Volume',
      const DBusDouble(0.25),
    );
    expect(actions.last, 'volume:0.25');

    await service.update(
      const MediaSessionState(
        playing: false,
        positionMs: 7000,
        durationMs: 10000,
        title: 'Song',
        loopStatus: 'Track',
        shuffle: false,
      ),
    );
    final int actionsBeforeNoop = actions.length;
    await object.setProperty(
      mprisPlayerInterface,
      'LoopStatus',
      const DBusString('Track'),
    );
    expect(actions.length, actionsBeforeNoop);

    await object.setProperty(
      mprisPlayerInterface,
      'LoopStatus',
      const DBusString('Playlist'),
    );
    expect(actions.last, 'mode:all');

    await object.setProperty(
      mprisPlayerInterface,
      'Shuffle',
      const DBusBoolean(true),
    );
    expect(actions.last, 'mode:shuffle');
    // The command waits for the playback authority to report the real state.
    expect(
      (await _property(
        object,
        mprisPlayerInterface,
        'LoopStatus',
      ))!.asString(),
      'Track',
    );

    await service.update(
      const MediaSessionState(
        playing: false,
        positionMs: 7000,
        durationMs: 10000,
        title: 'Song',
        loopStatus: 'Playlist',
        shuffle: true,
      ),
    );
    final int duplicateShuffleActions = actions.length;
    await object.setProperty(
      mprisPlayerInterface,
      'Shuffle',
      const DBusBoolean(true),
    );
    expect(actions.length, duplicateShuffleActions);

    final int shuffleActions = actions.length;
    await object.setProperty(
      mprisPlayerInterface,
      'LoopStatus',
      const DBusString('Playlist'),
    );
    expect(actions.length, shuffleActions);
    await object.setProperty(
      mprisPlayerInterface,
      'Shuffle',
      const DBusBoolean(false),
    );
    expect(actions.last, 'mode:shuffle:off');

    await object.handleMethodCall(
      const DBusMethodCall(
        sender: null,
        interface: mprisRootInterface,
        name: 'Raise',
      ),
    );
    expect(actions.last, 'raise');
    expect(
      (await _property(
        object,
        mprisRootInterface,
        'CanRaise',
      ))!.asBoolean(),
      isTrue,
    );

    await object.handleMethodCall(
      const DBusMethodCall(
        sender: null,
        interface: mprisRootInterface,
        name: 'Quit',
      ),
    );
    expect(quit, isTrue);

    await service.dispose();
    expect(client.unregistered, isTrue);
    expect(client.released, isTrue);
    expect(client.closed, isTrue);
  });

  test('MPRIS start fails cleanly when no usable service name is available',
      () async {
    final _FakeDBusClient client = _FakeDBusClient(
      <DBusRequestNameReply>[
        DBusRequestNameReply.exists,
        DBusRequestNameReply.exists,
      ],
    );
    final LinuxMprisService service = LinuxMprisService(
      clientFactory: () => client,
    );

    expect(await service.start(), isFalse);
    expect(client.closed, isTrue);
    expect(service.registered, isFalse);
  });

  test('Linux media session port wires MPRIS actions and state', () async {
    final _FakeMprisSession session = _FakeMprisSession();
    late void Function(String) emitAction;
    int raises = 0;
    final LinuxMediaSessionPort port = LinuxMediaSessionPort(
      cacheDirectory: () async => null,
      onRaise: () async {
        raises += 1;
      },
      startMpris: (void Function(String) onAction, _) async {
        emitAction = onAction;
        return session;
      },
    );

    expect(await port.ensureStarted(), isTrue);
    final Future<String> action = port.actions.first;
    emitAction('pause');
    emitAction('raise');
    await pumpEventQueue();
    expect(
      await action.timeout(const Duration(milliseconds: 100)),
      'pause',
    );
    expect(raises, 1);
    const MediaSessionState state = MediaSessionState(
      playing: true,
      positionMs: 100,
      durationMs: 1000,
      title: 'Song',
    );
    await port.update(state);
    expect(session.updates, <MediaSessionState>[state]);
    await port.stop();
    expect(session.stops, 1);
    await port.dispose();
    expect(session.disposed, isTrue);
  });
}
