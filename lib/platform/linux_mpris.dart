// [file] linux_mpris.dart - 区块索引: [linux-mpris-session] [linux-mpris-object]
import 'dart:async';
import 'dart:io' show pid;
import 'dart:math' as math;

import 'package:dbus/dbus.dart';

import 'media_session.dart';

const String mprisServiceName = 'org.mpris.MediaPlayer2.rhine';
const String mprisRootInterface = 'org.mpris.MediaPlayer2';
const String mprisPlayerInterface = 'org.mpris.MediaPlayer2.Player';
const String mprisObjectPathValue = '/org/mpris/MediaPlayer2';

typedef LinuxDBusClientFactory = DBusClient Function();

abstract interface class LinuxMprisSession {
  Future<void> update(MediaSessionState state);

  Future<void> stop();

  Future<void> dispose();
}

// [linux-mpris-session] LinuxMprisService
/// MPRIS adapter for the Flutter desktop media-session port.
///
/// Mirrors Qt/src/Platform.cpp: one session-bus object exposes the root and
/// Player interfaces, reports real metadata/position, and forwards desktop
/// commands to the existing playback authority.
class LinuxMprisService implements LinuxMprisSession {
  LinuxMprisService({
    LinuxDBusClientFactory? clientFactory,
    DateTime Function()? clock,
    this.onAction,
    this.onQuit,
  }) : _clientFactory = clientFactory ?? DBusClient.session,
       _clock = clock ?? DateTime.now;

  final LinuxDBusClientFactory _clientFactory;
  final DateTime Function() _clock;
  final void Function(String action)? onAction;
  final Future<void> Function()? onQuit;

  DBusClient? _client;
  _MprisObject? _object;
  String _serviceName = mprisServiceName;
  MediaSessionState _state = const MediaSessionState(
    playing: false,
    positionMs: 0,
    durationMs: 0,
  );
  int _positionMs = 0;
  int _durationMs = 0;
  DateTime? _updatedAt;
  double _volume = 1.0;
  String _loopStatus = 'Playlist';
  bool _shuffle = false;
  bool _disposed = false;

  bool get registered => _client != null && _object != null;

  String get serviceName => _serviceName;

  Future<bool> start() async {
    if (_disposed) {
      return false;
    }
    if (registered) {
      return true;
    }
    DBusClient? client;
    try {
      client = _clientFactory();
      DBusRequestNameReply reply = await client.requestName(
        mprisServiceName,
        flags: const <DBusRequestNameFlag>{
          DBusRequestNameFlag.doNotQueue,
        },
      );
      if (reply != DBusRequestNameReply.primaryOwner &&
          reply != DBusRequestNameReply.alreadyOwner) {
        final String fallback = '$mprisServiceName.instance$pid';
        reply = await client.requestName(
          fallback,
          flags: const <DBusRequestNameFlag>{
            DBusRequestNameFlag.doNotQueue,
          },
        );
        if (reply != DBusRequestNameReply.primaryOwner &&
            reply != DBusRequestNameReply.alreadyOwner) {
          await client.close();
          return false;
        }
        _serviceName = fallback;
      } else {
        _serviceName = mprisServiceName;
      }
      final _MprisObject object = _MprisObject(this);
      await client.registerObject(object);
      _client = client;
      _object = object;
      return true;
    } on Object {
      try {
        await client?.close();
      } on Object {
        // A failed bus connection has no further cleanup to perform.
      }
      return false;
    }
  }

  @override
  Future<void> update(MediaSessionState state) async {
    if (_disposed) {
      return;
    }
    final String previousStatus = _playbackStatus();
    final String previousMetadata = _metadataKey();
    final bool previousTrack = _hasTrack;
    final bool previousSeekable = _seekable;
    final double previousVolume = _volume;
    final String previousLoop = _loopStatus;
    final bool previousShuffle = _shuffle;

    _state = state;
    _positionMs = state.positionMs;
    _durationMs = state.durationMs;
    _volume = state.volume.clamp(0.0, 1.0).toDouble();
    _loopStatus = state.loopStatus;
    _shuffle = state.shuffle;
    _updatedAt = _clock();

    final Map<String, DBusValue> changed = <String, DBusValue>{};
    if (_playbackStatus() != previousStatus) {
      changed['PlaybackStatus'] = DBusString(_playbackStatus());
    }
    if (_metadataKey() != previousMetadata) {
      changed['Metadata'] = DBusDict.stringVariant(_metadata());
    }
    if (_volume != previousVolume) {
      changed['Volume'] = DBusDouble(_volume);
    }
    if (_loopStatus != previousLoop) {
      changed['LoopStatus'] = DBusString(_loopStatus);
    }
    if (_shuffle != previousShuffle) {
      changed['Shuffle'] = DBusBoolean(_shuffle);
    }
    if (_hasTrack != previousTrack) {
      final DBusBoolean value = DBusBoolean(_hasTrack);
      changed['CanPlay'] = value;
      changed['CanPause'] = value;
      changed['CanGoNext'] = value;
      changed['CanGoPrevious'] = value;
    }
    if (_seekable != previousSeekable) {
      changed['CanSeek'] = DBusBoolean(_seekable);
    }
    await _emitPropertiesChanged(mprisPlayerInterface, changed);
  }

  @override
  Future<void> stop() => update(
    const MediaSessionState(
      playing: false,
      positionMs: 0,
      durationMs: 0,
    ),
  );

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    final DBusClient? client = _client;
    final _MprisObject? object = _object;
    _client = null;
    _object = null;
    if (client == null) {
      return;
    }
    try {
      if (object != null) {
        await client.unregisterObject(object);
      }
      await client.releaseName(_serviceName);
      await client.close();
    } on Object {
      // Closing the client is best-effort when the session bus is going away.
    }
  }

  String _playbackStatus() {
    if (!_hasTrack) {
      return 'Stopped';
    }
    return _state.playing ? 'Playing' : 'Paused';
  }

  bool get _hasTrack => (_state.title ?? '').isNotEmpty;

  bool get _seekable => _hasTrack && _durationMs > 0;

  int _currentPositionMs() {
    int position = _positionMs;
    final DateTime? updatedAt = _updatedAt;
    if (_state.playing && _hasTrack && updatedAt != null) {
      final int elapsed = _clock().difference(updatedAt).inMilliseconds;
      if (elapsed > 0) {
        position += elapsed;
      }
    }
    if (_durationMs > 0) {
      position = math.min(position, _durationMs);
    }
    return math.max(0, position);
  }

  String _metadataKey() {
    return <Object?>[
      _state.title,
      _state.artist,
      _state.album,
      _state.coverPath,
      _durationMs,
    ].join('\u001f');
  }

  Map<String, DBusValue> _metadata() {
    final String title = _state.title ?? '';
    if (title.isEmpty) {
      return const <String, DBusValue>{};
    }
    final Map<String, DBusValue> values = <String, DBusValue>{
      'mpris:trackid': DBusObjectPath(_trackObjectPath()),
      'xesam:title': DBusString(title),
    };
    if (_durationMs > 0) {
      values['mpris:length'] = DBusInt64(_durationMs * 1000);
    }
    final String artist = _state.artist ?? '';
    if (artist.isNotEmpty) {
      values['xesam:artist'] = DBusArray(
        DBusSignature('s'),
        <DBusValue>[DBusString(artist)],
      );
    }
    final String album = _state.album ?? '';
    if (album.isNotEmpty) {
      values['xesam:album'] = DBusString(album);
    }
    final String cover = _state.coverPath ?? '';
    if (cover.isNotEmpty) {
      values['mpris:artUrl'] = DBusString(Uri.file(cover).toString());
    }
    return values;
  }

  String _trackObjectPath() {
    final String key = <String>[
      _state.title ?? '',
      _state.artist ?? '',
      _state.album ?? '',
    ].join('\u001f');
    int hash = 0x811c9dc5;
    for (final int byte in key.codeUnits) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return '/org/rhine/music/track/${hash.toRadixString(16).padLeft(8, '0')}';
  }

  void _sendAction(String action) => onAction?.call(action);

  Future<void> _emitPropertiesChanged(
    String interface,
    Map<String, DBusValue> changed,
  ) async {
    if (changed.isEmpty) {
      return;
    }
    final _MprisObject? object = _object;
    if (object == null) {
      return;
    }
    try {
      await object.emitPropertiesChanged(
        interface,
        changedProperties: changed,
      );
    } on Object {
      // Desktop shell disappeared; playback remains authoritative.
    }
  }

  Future<void> _seekTo(int positionMs) async {
    int target = math.max(0, positionMs);
    if (_durationMs > 0) {
      target = math.min(target, _durationMs);
    }
    _positionMs = target;
    _updatedAt = _clock();
    _sendAction('rhine.media.SEEK:$target');
    try {
      await _object?.emitSignal(
        mprisPlayerInterface,
        'Seeked',
        <DBusValue>[DBusInt64(target * 1000)],
      );
    } on Object {
      // The logical seek already reached the playback authority.
    }
  }
}

// [linux-mpris-object] _MprisObject
class _MprisObject extends DBusObject {
  _MprisObject(this._service) : super(DBusObjectPath(mprisObjectPathValue));

  final LinuxMprisService _service;

  @override
  List<DBusIntrospectInterface> introspect() {
    return <DBusIntrospectInterface>[
      DBusIntrospectInterface(
        mprisRootInterface,
        methods: <DBusIntrospectMethod>[
          DBusIntrospectMethod('Raise'),
          DBusIntrospectMethod('Quit'),
        ],
        properties: <DBusIntrospectProperty>[
          DBusIntrospectProperty(
            'Identity',
            DBusSignature('s'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'DesktopEntry',
            DBusSignature('s'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanQuit',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanRaise',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'HasTrackList',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'SupportedUriSchemes',
            DBusSignature('as'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'SupportedMimeTypes',
            DBusSignature('as'),
            access: DBusPropertyAccess.read,
          ),
        ],
      ),
      DBusIntrospectInterface(
        mprisPlayerInterface,
        methods: <DBusIntrospectMethod>[
          DBusIntrospectMethod('Next'),
          DBusIntrospectMethod('Previous'),
          DBusIntrospectMethod('Pause'),
          DBusIntrospectMethod('PlayPause'),
          DBusIntrospectMethod('Play'),
          DBusIntrospectMethod('Stop'),
          DBusIntrospectMethod(
            'Seek',
            args: <DBusIntrospectArgument>[
              DBusIntrospectArgument(
                DBusSignature('x'),
                DBusArgumentDirection.in_,
                name: 'Offset',
              ),
            ],
          ),
          DBusIntrospectMethod(
            'SetPosition',
            args: <DBusIntrospectArgument>[
              DBusIntrospectArgument(
                DBusSignature('o'),
                DBusArgumentDirection.in_,
                name: 'TrackId',
              ),
              DBusIntrospectArgument(
                DBusSignature('x'),
                DBusArgumentDirection.in_,
                name: 'Position',
              ),
            ],
          ),
          DBusIntrospectMethod(
            'OpenUri',
            args: <DBusIntrospectArgument>[
              DBusIntrospectArgument(
                DBusSignature('s'),
                DBusArgumentDirection.in_,
                name: 'Uri',
              ),
            ],
          ),
        ],
        signals: <DBusIntrospectSignal>[
          DBusIntrospectSignal(
            'Seeked',
            args: <DBusIntrospectArgument>[
              DBusIntrospectArgument(
                DBusSignature('x'),
                DBusArgumentDirection.out,
                name: 'Position',
              ),
            ],
          ),
        ],
        properties: <DBusIntrospectProperty>[
          DBusIntrospectProperty(
            'PlaybackStatus',
            DBusSignature('s'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'Rate',
            DBusSignature('d'),
          ),
          DBusIntrospectProperty(
            'Metadata',
            DBusSignature('a{sv}'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'LoopStatus',
            DBusSignature('s'),
          ),
          DBusIntrospectProperty(
            'Shuffle',
            DBusSignature('b'),
          ),
          DBusIntrospectProperty(
            'Volume',
            DBusSignature('d'),
          ),
          DBusIntrospectProperty(
            'Position',
            DBusSignature('x'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'MinimumRate',
            DBusSignature('d'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'MaximumRate',
            DBusSignature('d'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanGoNext',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanGoPrevious',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanPlay',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanPause',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanSeek',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanControl',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
        ],
      ),
    ];
  }

  @override
  Future<DBusMethodResponse> getProperty(
    String interface,
    String name,
  ) async {
    final DBusValue? value = _property(interface, name);
    if (value == null) {
      if (interface != mprisRootInterface &&
          interface != mprisPlayerInterface) {
        return DBusMethodErrorResponse.unknownInterface();
      }
      return DBusMethodErrorResponse.unknownProperty();
    }
    return DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    if (interface == mprisRootInterface) {
      return DBusGetAllPropertiesResponse(<String, DBusValue>{
        for (final String name in <String>[
          'Identity',
          'DesktopEntry',
          'CanQuit',
          'CanRaise',
          'HasTrackList',
          'SupportedUriSchemes',
          'SupportedMimeTypes',
        ])
          name: _property(interface, name)!,
      });
    }
    if (interface == mprisPlayerInterface) {
      return DBusGetAllPropertiesResponse(<String, DBusValue>{
        for (final String name in <String>[
          'PlaybackStatus',
          'Rate',
          'Metadata',
          'LoopStatus',
          'Shuffle',
          'Volume',
          'Position',
          'MinimumRate',
          'MaximumRate',
          'CanGoNext',
          'CanGoPrevious',
          'CanPlay',
          'CanPause',
          'CanSeek',
          'CanControl',
        ])
          name: _property(interface, name)!,
      });
    }
    return DBusMethodErrorResponse.unknownInterface();
  }

  @override
  Future<DBusMethodResponse> setProperty(
    String interface,
    String name,
    DBusValue value,
  ) async {
    if (interface != mprisPlayerInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (name) {
      case 'Volume':
        if (value is! DBusDouble ||
            !value.value.isFinite ||
            value.value < 0) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        _service._volume = value.value.clamp(0.0, 1.0).toDouble();
        _service._sendAction('volume:${_service._volume}');
        await _service._emitPropertiesChanged(
          mprisPlayerInterface,
          <String, DBusValue>{'Volume': DBusDouble(_service._volume)},
        );
        return DBusMethodSuccessResponse();
      case 'Rate':
        if (value is! DBusDouble ||
            !value.value.isFinite ||
            value.value < 0) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        if (value.value == 0) {
          _service._sendAction('pause');
        }
        return DBusMethodSuccessResponse();
      case 'LoopStatus':
        if (value is! DBusString) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        final String mode = switch (value.value) {
          'Track' => 'one',
          'Playlist' => 'all',
          'None' => 'off',
          _ => '',
        };
        if (mode.isEmpty) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        // Playback is the single authority. Wait for its next update instead
        // of advertising an impossible LoopStatus/Shuffle combination.
        if (value.value == _service._loopStatus ||
            (value.value == 'Playlist' && _service._shuffle)) {
          return DBusMethodSuccessResponse();
        }
        _service._sendAction('mode:$mode');
        return DBusMethodSuccessResponse();
      case 'Shuffle':
        if (value is! DBusBoolean) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        if (value.value != _service._shuffle) {
          _service._sendAction(
            value.value ? 'mode:shuffle' : 'mode:shuffle:off',
          );
        }
        return DBusMethodSuccessResponse();
      default:
        return _property(mprisPlayerInterface, name) == null
            ? DBusMethodErrorResponse.unknownProperty()
            : DBusMethodErrorResponse.propertyReadOnly();
    }
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    final String? interface = methodCall.interface;
    if (interface == mprisRootInterface) {
      if (methodCall.name == 'Raise') {
        _service._sendAction('raise');
        return DBusMethodSuccessResponse();
      }
      if (methodCall.name == 'Quit') {
        final Future<void> Function()? quit = _service.onQuit;
        if (quit != null) {
          unawaited(quit());
        }
        return DBusMethodSuccessResponse();
      }
      return DBusMethodErrorResponse.unknownMethod();
    }
    if (interface != mprisPlayerInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (methodCall.name) {
      case 'Play':
        _service._sendAction('resume');
      case 'Pause':
        _service._sendAction('pause');
      case 'PlayPause':
        _service._sendAction(_service._state.playing ? 'pause' : 'resume');
      case 'Next':
        _service._sendAction('next');
      case 'Previous':
        _service._sendAction('prev');
      case 'Stop':
        _service._sendAction('stop');
      case 'Seek':
        if (methodCall.values.length != 1 ||
            methodCall.values[0] is! DBusInt64) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        if (_service._seekable) {
          final int offsetMs =
              (methodCall.values[0] as DBusInt64).value ~/ 1000;
          final int target = _service._currentPositionMs() + offsetMs;
          if (_service._durationMs > 0 && target > _service._durationMs) {
            _service._sendAction('next');
          } else {
            await _service._seekTo(target);
          }
        }
      case 'SetPosition':
        if (methodCall.values.length != 2 ||
            methodCall.values[0] is! DBusObjectPath ||
            methodCall.values[1] is! DBusInt64) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        final String trackId = methodCall.values[0].asObjectPath().value;
        final int positionMs =
            (methodCall.values[1] as DBusInt64).value ~/ 1000;
        if (_service._seekable &&
            _service._hasTrack &&
            trackId == _service._trackObjectPath() &&
            positionMs >= 0 &&
            (_service._durationMs <= 0 ||
                positionMs <= _service._durationMs)) {
          await _service._seekTo(positionMs);
        }
      case 'OpenUri':
        if (methodCall.values.length != 1 ||
            methodCall.values[0] is! DBusString) {
          return DBusMethodErrorResponse.invalidArgs();
        }
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
    return DBusMethodSuccessResponse();
  }

  DBusValue? _property(String interface, String name) {
    if (interface == mprisRootInterface) {
      return switch (name) {
        'Identity' => DBusString('RHINE Music Database'),
        'DesktopEntry' => DBusString('rhine-music-database'),
        'CanQuit' => DBusBoolean(_service.onQuit != null),
        'CanRaise' => DBusBoolean(_service.onAction != null),
        'HasTrackList' => DBusBoolean(false),
        'SupportedUriSchemes' => DBusArray(
          DBusSignature('s'),
          <DBusValue>[
            DBusString('file'),
            DBusString('http'),
            DBusString('https'),
          ],
        ),
        'SupportedMimeTypes' => DBusArray(
          DBusSignature('s'),
          <DBusValue>[
            DBusString('audio/mpeg'),
            DBusString('audio/flac'),
            DBusString('audio/ogg'),
            DBusString('audio/wav'),
            DBusString('audio/mp4'),
          ],
        ),
        _ => null,
      };
    }
    if (interface != mprisPlayerInterface) {
      return null;
    }
    return switch (name) {
      'PlaybackStatus' => DBusString(_service._playbackStatus()),
      'Rate' => DBusDouble(1.0),
      'Metadata' => DBusDict.stringVariant(_service._metadata()),
      'LoopStatus' => DBusString(_service._loopStatus),
      'Shuffle' => DBusBoolean(_service._shuffle),
      'Volume' => DBusDouble(_service._volume),
      'Position' => DBusInt64(_service._currentPositionMs() * 1000),
      'MinimumRate' => DBusDouble(1.0),
      'MaximumRate' => DBusDouble(1.0),
      'CanGoNext' => DBusBoolean(_service._hasTrack),
      'CanGoPrevious' => DBusBoolean(_service._hasTrack),
      'CanPlay' => DBusBoolean(_service._hasTrack),
      'CanPause' => DBusBoolean(_service._hasTrack),
      'CanSeek' => DBusBoolean(_service._seekable),
      'CanControl' => DBusBoolean(true),
      _ => null,
    };
  }
}
