// Android 模式宿主契约：Flutter 入口 / Flutter Lite / 原生 Qt Full。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _source(String path) => File(path).readAsStringSync();

String _stripKotlinComments(String text) => text
    .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
    .replaceAll(RegExp(r'//[^\n]*'), '');

void main() {
  final String manifest = _source('android/app/src/main/AndroidManifest.xml');
  final String manifestCode =
      manifest.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
  final String entry =
      _stripKotlinComments(_source(
        'android/app/src/main/kotlin/rhine/music/database/EntryActivity.kt',
      ));
  final String full =
      _stripKotlinComments(_source(
        'android/app/src/main/kotlin/rhine/music/database/MainActivity.kt',
      ));
  final String launch =
      _stripKotlinComments(_source(
        'android/app/src/main/kotlin/rhine/music/database/EntryLaunchChannel.kt',
      ));
  final String session =
      _stripKotlinComments(_source(
        'android/app/src/main/kotlin/rhine/music/database/ModeLaunchSession.kt',
      ));
  final String modeBridge =
      _stripKotlinComments(_source(
        'android/app/src/main/kotlin/rhine/music/database/ModeSwitchBridge.kt',
      ));
  final String proguard = _source('android/app/proguard-rules.pro');
  final String androidBuild = _source('android/build.gradle.kts');
  final String androidAppBuild = _source('android/app/build.gradle.kts');
  final String lite =
      _stripKotlinComments(_source(
        'android/app/src/main/kotlin/rhine/music/database/lite/MainActivity.kt',
      ));
  final String statusBarLyricsActivity =
      _stripKotlinComments(_source(
        'android/app/src/main/kotlin/rhine/music/database/lite/StatusBarLyricsActivity.kt',
      ));
  final String statusBarLyricsChannel =
      _stripKotlinComments(_source(
        'android/app/src/main/kotlin/rhine/music/database/lite/StatusBarLyricsChannel.kt',
      ));

  test('FullMode has no Lyricon setting, preference or publisher', () {
    for (final path in [
      'Qt/Android.cmake',
      'Qt/src/SettingsSchema.cpp',
      'Qt/src/NativeHudSettings.cpp',
      'Qt/src/Host.cpp',
      'Qt/src/PlatformAndroid.cpp',
      'Qt/src/MusicPlayer.cpp',
    ]) {
      expect(_source(path).toLowerCase(), isNot(contains('lyricon')), reason: path);
    }
    expect(proguard, isNot(contains('rhine.music.database.lyricon.')));
  });

  group('AndroidManifest', () {
    test('Flutter EntryActivity is the only exported launcher', () {
      final RegExp launchers = RegExp(
        r'<category\s+android:name="android\.intent\.category\.LAUNCHER"',
      );
      expect(launchers.allMatches(manifestCode).length, 1);
      expect(
        manifestCode,
        contains('android:name=".EntryActivity"'),
      );
      expect(manifestCode, isNot(contains('.ModeGateActivity')));
    });

    test('Lyricon only queries its two optional receiver packages', () {
      final queries = RegExp(r'<queries>([\s\S]*?)</queries>')
          .firstMatch(manifestCode)![1]!;
      final packages = RegExp(r'<package\s+android:name="([^"]+)"')
          .allMatches(queries)
          .map((match) => match[1]);
      expect(packages, unorderedEquals(<String>[
        'com.lidesheng.hyperlyric',
        'io.github.proify.lyricon',
      ]));
      expect(manifestCode, isNot(contains('android.permission.QUERY_ALL_PACKAGES')));
    });

    test('EntryActivity keeps the Flutter engine across configuration changes', () {
      final String entryActivity =
          RegExp(r'<activity\s+android:name="\.EntryActivity"[^>]*>')
              .firstMatch(manifestCode)!
              .group(0)!;
      for (final String change in <String>[
        'orientation',
        'screenSize',
        'smallestScreenSize',
        'uiMode',
        'density',
      ]) {
        expect(
          entryActivity,
          contains(change),
          reason:
              '旋转/分屏重建会在同一进程里重启 Flutter 入口与诊断 SDK',
        );
      }
    });

    test('Full MainActivity points QtLoader at the staged application library', () {
      expect(manifestCode, contains('android:name=".MainActivity"'));
      expect(manifestCode, contains('android:name="android.app.lib_name"'));
      expect(manifestCode, contains('android:value="RhineMusicDatabase"'));
      final String fullActivity =
          RegExp(r'<activity\s+android:name="\.MainActivity"[^>]*>')
              .firstMatch(manifestCode)!
              .group(0)!;
      expect(fullActivity, contains('android:screenOrientation="fullUser"'));
      // targetSdk 37（Android 17）起大屏（sw>=600dp）强制自适应，Android 16 的
      // PROPERTY_COMPAT_ALLOW_RESTRICTED_RESIZABILITY 停用开关被移除，不能再靠它锁方向。
      expect(
        manifestCode,
        isNot(contains('PROPERTY_COMPAT_ALLOW_RESTRICTED_RESIZABILITY')),
      );
      expect(
        manifestCode,
        isNot(contains('android:windowSoftInputMode="adjustNothing"')),
      );
    });

    test('both replay authorities have a foreground media service', () {
      expect(manifestCode, contains('rhine.music.database.porting.MediaPlaybackService'));
      expect(manifestCode, contains('rhine.music.database.RhineMediaService'));
      expect(
        RegExp(r'android:foregroundServiceType="mediaPlayback"')
            .allMatches(manifestCode)
            .length,
        2,
      );
    });
  });

  group('Flutter entry host', () {
    test('EntryActivity owns no business channel and only installs mode launch', () {
      expect(entry, contains('class EntryActivity : FlutterActivity()'));
      expect(entry, contains('ModeChannel.install'));
      expect(entry, contains('EntryLaunchChannel.install'));
      expect(entry, isNot(contains('QtSceneChannel')));
      expect(entry, isNot(contains('QtPlatformViewHost')));
      expect(entry, isNot(contains('BasicAudioChannel')));
    });

    test('launch persists the mode, binds the session, then starts a fixed component', () {
      final int persist = launch.indexOf('LiteModeStore(activity).write(mode)');
      final int helper = launch.indexOf('launchModeActivity(activity, mode)', persist);
      final int finish = launch.indexOf('activity.finish()', helper);
      expect(persist, greaterThanOrEqualTo(0));
      expect(helper, greaterThanOrEqualTo(0));
      expect(finish, greaterThanOrEqualTo(0));
      expect(persist < helper && helper < finish, isTrue);
      expect(launch, contains('ModeLaunchSession.allow(mode)'));
      expect(launch, contains('activity.startActivity(intent)'));
      expect(launch, contains('ModeLaunchSession.intent(activity, mode)'));
      expect(launch, isNot(contains('getParcelableExtra')));
      expect(launch, isNot(contains('setClassName(call')));
    });

    test('stale business tasks return to Flutter entry instead of bypassing it', () {
      expect(session, contains('private const val FULL_COMPONENT = "rhine.music.database.MainActivity"'));
      expect(session, contains('private const val LITE_COMPONENT = "rhine.music.database.lite.MainActivity"'));
      expect(session, contains('fun startEntry(activity: Activity)'));
      // 不能用 AppComponentFactory 顶替宿主类：实例仍按原 ComponentName 记账，
      // 入口的 CLEAR_TOP|SINGLE_TOP 会复用被顶替的实例自己。
      expect(session, isNot(contains('CoreComponentFactory')));
      expect(manifestCode, isNot(contains('appComponentFactory')));
      final int gate = full.indexOf('ModeLaunchSession.isAllowed(RhineMode.FULL)');
      final int qtSuper = full.indexOf('super.onCreate(savedInstanceState)');
      expect(gate, greaterThanOrEqualTo(0));
      expect(gate < qtSuper, isTrue);
      final String modeHost =
          _stripKotlinComments(_source(
            'android/app/src/main/kotlin/rhine/music/database/ModeFlutterActivity.kt',
          ));
      final int liteGate = modeHost.indexOf('ModeLaunchSession.isAllowed(rhineMode)');
      final int fltSuper = modeHost.indexOf('super.onCreate(savedInstanceState)');
      expect(liteGate, greaterThanOrEqualTo(0));
      expect(liteGate < fltSuper, isTrue);
    });
  });

  group('FullMode host', () {
    test('MainActivity is a pure Qt window host', () {
      expect(full, contains('class MainActivity : QtActivityBase()'));
      expect(full, contains('org.qtproject.qt.android.QtActivityBase'));
      expect(full, isNot(contains('FlutterActivity')));
      expect(full, isNot(contains('FlutterEngine')));
      expect(full, isNot(contains('PlatformView')));
      expect(full, isNot(contains('BasicApp')));
    });

    test('FullMode explicitly leaves the old render-only environment', () {
      expect(full, contains('android.system.Os.unsetenv("RHINE_QT_EMBEDDED")'));
      expect(full, contains('ModeLaunchSession.attach(this, RhineMode.FULL)'));
    });

    test('FullMode follows the system rotation preference on every device', () {
      expect(full, contains('SCREEN_ORIENTATION_FULL_USER'));
      expect(full, isNot(contains('SCREEN_ORIENTATION_PORTRAIT')));
      expect(full, isNot(contains('SCREEN_ORIENTATION_SENSOR_LANDSCAPE')));
    });

    test('FullMode keeps Android system bars available by edge swipe', () {
      final String bridge = _source(
        'android/app/src/main/java/rhine/music/database/RhineWindowBridge.java',
      );
      expect(bridge, contains('configureWindow(Activity activity)'));
      expect(bridge, contains('FLAG_FULLSCREEN'));
      expect(bridge, contains('setDecorFitsSystemWindows(false)'));
      expect(bridge, contains('Type.statusBars()'));
      expect(bridge, contains('Type.navigationBars()'));
      expect(bridge, contains('setStatusBarColor(Color.TRANSPARENT)'));
      expect(bridge, contains('setNavigationBarColor(Color.TRANSPARENT)'));
      expect(bridge, contains('BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE'));
      expect(bridge, contains('controller.hide(WindowInsets.Type.statusBars()'));
      expect(bridge, contains('SYSTEM_UI_FLAG_IMMERSIVE_STICKY'));
      expect(bridge, contains('revealSystemBars(Activity activity)'));
      expect(bridge, contains('controller.show(WindowInsets.Type.statusBars()'));
      expect(bridge, contains('TRANSIENT_BARS_MS = 3500L'));
      // 延迟收栏不能把已销毁的 Activity 续命。
      expect(bridge, contains('WeakReference<Activity>'));
      expect(bridge, contains('public static void release(Activity activity)'));
      expect(full, contains('RhineWindowBridge.release(this)'));
      final String androidWindow = _source('Qt/src/AndroidWindow.cpp');
      expect(androidWindow, contains('RhineWindowBridge'));
      expect(androidWindow, contains('configureWindow'));
      expect(androidWindow, contains('revealSystemBars'));
      expect(androidWindow, isNot(contains('kImmersiveSticky')));
      expect(androidWindow, isNot(contains('showFullScreen()')));
      final String touchInput = _source('Qt/qml/TouchInput.qml');
      expect(touchInput, contains('visible: Qt.platform.os === "android"'));
      expect(touchInput, contains('root.backend.revealSystemBars()'));
    });

    test('host preference allowlist covers all live settings', () {
      final String schema = _source('Qt/src/SettingsSchema.cpp');
      final String host = _source('Qt/src/Host.cpp');
      final int listStart = host.indexOf('const QStringList &preferenceKeys()');
      final int listEnd = host.indexOf('QString Host::preference', listStart);
      expect(listStart, greaterThanOrEqualTo(0));
      expect(listEnd, greaterThan(listStart));
      final String allowlist = host.substring(listStart, listEnd);
      final RegExp schemaKey = RegExp(
        r'.preferenceKey\s*=\s*(?:"([^"]+)"|QStringLiteral\("([^"]+)"\))',
      );
      for (final RegExpMatch match in schemaKey.allMatches(schema)) {
        final String key = match.group(1) ?? match.group(2)!;
        expect(allowlist, contains('"$key"'), reason: key);
      }
      for (final String key in <String>[
        'lyrics-pronunciation',
        'lyrics-translation',
        'cantonese-track-overrides',
        'audio-cache-limit-mib',
        'desktop-lyrics-locked',
        'desktop-lyrics-position',
      ]) {
        expect(allowlist, contains('"$key"'), reason: key);
      }
    });

    test('transparent theme ships its complete shader family', () {
      final String cmake = _source('CMakeLists.txt');
      expect(cmake, contains('"rhine_glass_shaders"'));
      expect(cmake, contains('Qt/shaders/enhancement/glassGeometry.vert'));
      expect(cmake, contains('Qt/shaders/enhancement/glassSurface.frag'));
      expect(cmake, contains('Qt/shaders/enhancement/glassFinalFragment.frag'));
    });

    test('transparent wide modals discard the previous HUD layer', () {
      final String hud = _source('Qt/src/NativeHud.cpp');
      expect(hud, contains('m_glassBackend == GlassBackend::Frosted'));
      expect(hud, contains('commands = {};'));
    });

    test('FullMode changes the same persisted mode used by Flutter', () {
      expect(modeBridge, contains('LiteModeStore(context).write(requested)'));
      expect(modeBridge, contains('RhineMode.parse(mode)'));
      final String androidWindow = _source('Qt/src/AndroidWindow.cpp');
      expect(androidWindow, contains('rhine/music/database/ModeSwitchBridge'));
      expect(androidWindow, contains('"(Landroid/content/Context;Ljava/lang/String;)Z"'));
      expect(androidWindow, contains('RHINE_RENDER_PORTRAIT'));
      expect(androidWindow, contains('double(width) / height < 1.05'));
      final String engine = _source('Qt/src/Engine.cpp');
      expect(engine, contains('app->stepFast(seconds, m_width / (m_height / 1080)'));
      expect(engine, isNot(contains('hudDisplayScale')));
      final String hud = _source('Qt/src/Hud.cpp');
      expect(hud, contains('painter->scale(height() / 1080, height() / 1080)'));
      final String layout = _source('Qt/src/ResponsiveHudLayout.cpp');
      expect(layout, contains('m_unit = (stageWidth - reserved) / 393'));
      expect(layout, isNot(contains('m_originX')));
    });

    test('Android back is routed through the existing modal/back action', () {
      final String engine = _source('Qt/src/Engine.cpp');
      expect(engine, contains('case Qt::Key_Back:'));
      expect(engine, contains('text = "Escape";'));
    });

    test('Release keeps JNI-addressed FullMode classes', () {
      expect(
        proguard,
        contains('-keep class rhine.music.database.RhineMediaService'),
      );
      expect(
        proguard,
        contains('-keep class rhine.music.database.ModeSwitchBridge'),
      );
      expect(
        proguard,
        contains('-keep class rhine.music.database.RhineWindowBridge'),
      );
    });

    test('Full and Lite scan the same Android plugin root and state file', () {
      final String hostPlugins = _source('Qt/src/HostPlugins.cpp');
      final String host = _source('Qt/src/Host.cpp');
      final String pluginService = _source('Qt/src/PluginService.cpp');
      final String pluginBridge =
          _source(
            'android/app/src/main/kotlin/rhine/music/database/porting/PluginBridge.kt',
          );
      expect(pluginService, contains('getExternalFilesDir'));
      expect(pluginService, contains('parentPath + "/file/plugin"'));
      expect(pluginService, contains('pluginRoot() + "/plugins-state.json"'));
      expect(pluginService, contains('pluginRoot() + "/" + id'));
      expect(hostPlugins, contains('QDir(catalog.pluginRoot() + "/" + id).exists()'));
      expect(
        hostPlugins,
        isNot(contains('AppStorage::dataDirectory() + "/plugins/" + id')),
      );
      expect(pluginService, contains('catalog.pluginRoot() + "/" + provider'));
      expect(
        host,
        isNot(contains('AppStorage::dataDirectory() + "/plugins/" + provider')),
      );
      expect(pluginBridge, contains('File(File(it, "file"), "plugin")'));
    });

    test('Android plugin bridge waits for the business worker before serving', () {
      final String pluginBridge = _source(
        'android/app/src/main/kotlin/rhine/music/database/porting/PluginBridge.kt',
      );
      expect(pluginBridge, contains('private var workerOnline = false'));
      expect(
        pluginBridge,
        contains('"running" to (writer != null && workerOnline && !starting)'),
      );
      expect(pluginBridge, contains('frameSession == session'));
      expect(pluginBridge, contains('workerOnline = true'));
      expect(pluginBridge, contains(r'"插件 Worker 已退出（$exitCode）"'));
      // TCP 握手只建立传输，不得在这里提前释放等待者。
      expect(
        pluginBridge,
        isNot(contains('synchronized(startLock) { writer = out; starting = false }')),
      );
    });

    test('Android permission-dialog resume restores the Qt window', () {
      final String androidWindow = _source('Qt/src/AndroidWindow.cpp');
      expect(full, contains('RhineWindowBridge.resume()'));
      expect(
        androidWindow,
        contains('Java_rhine_music_database_RhineWindowBridge_resume'),
      );
      expect(androidWindow, contains('std::function<void()> resumeWindow'));
    });

    test('Flutter mode hosts release every static channel they install', () {
      final String modeHost =
          _stripKotlinComments(_source(
            'android/app/src/main/kotlin/rhine/music/database/ModeFlutterActivity.kt',
          ));
      final String pluginChannel =
          _stripKotlinComments(_source(
            'android/app/src/main/kotlin/rhine/music/database/porting/PluginBridgeChannel.kt',
          ));
      final int destroy = modeHost.indexOf('override fun onDestroy()');
      expect(destroy, greaterThanOrEqualTo(0));
      final String teardown = modeHost.substring(destroy);
      for (final String uninstall in <String>[
        'BasicAudioChannel.uninstall(owner)',
        'BasicSettingsChannel.uninstall(owner)',
        'PluginBridgeChannel.uninstall(owner)',
        'GalleryChannel.uninstall(owner)',
        'LiteAudioChannel.uninstall(owner)',
      ]) {
        expect(teardown, contains(uninstall), reason: uninstall);
      }
      // 只拆自己的 messenger：旧宿主收尾不能拆掉新宿主刚装上的 handler。
      expect(pluginChannel, contains('installedMessenger !== messenger'));
      expect(pluginChannel, contains('setMethodCallHandler(null)'));
    });

    test('Flick receives AGP and Flutter profile before variants are locked', () {
      expect(androidBuild, contains('project(":rust_lib_flick_player")'));
      expect(
        androidBuild,
        contains('pluginManager.apply("com.android.library")'),
      );
      expect(androidBuild, contains('buildTypes.create("profile")'));
    });

    test('FullMode media service source is guarded before the silent Sync', () {
      expect(
        androidAppBuild,
        contains('Qt/android/src/rhine/music/database/RhineMediaService.java'),
      );
      expect(androidAppBuild, contains('qtFullMediaServiceSource.isFile'));
      expect(
        androidAppBuild,
        contains('ClassNotFoundException'),
      );
    });

    test('the media session is the only Lite audio-focus owner', () {
      final String host = _source(
        'android/app/src/main/kotlin/rhine/music/database/porting/'
        'MediaSessionHost.kt',
      );
      final String uac2 = _stripKotlinComments(
        _source(
          'android/app/src/main/kotlin/rhine/music/database/lite/'
          'FlickUac2Backend.kt',
        ),
      );
      expect(host, contains('requestAudioFocus'));
      expect(host, contains('abandonAudioFocusRequest'));
      expect(uac2, isNot(contains('AudioFocus')));
      expect(uac2, isNot(contains('requestAudioFocus')));
      expect(uac2, contains('"engine"'));
      expect(uac2, contains('dsd_effective_mode'));
      expect(uac2, contains('stream_active'));
      expect(uac2, isNot(contains('transport == "dop"')));
      expect(uac2, contains('uac2NativeDsdCarrierRate'));
      expect(uac2, isNot(contains('sampleRate * 8 * subslot')));
      expect(uac2, contains('engineState == "fallback"'));
      expect(uac2, contains('actualState.registered'));
      expect(uac2, contains('stoppingConnection'));
      expect(uac2, contains('DEACTIVATE_MAX_RETRIES'));
      expect(uac2, contains('adoptRetainedConnection'));
      expect(uac2, contains('retainedConnection'));
      expect(uac2, contains('reregisterAdoptedConnection'));
      expect(uac2, contains('nativeDirectRegistered'));
      expect(uac2, contains('autoPermissionDeviceName'));
      expect(uac2, contains('pendingPermission?.deviceName'));
      expect(uac2, contains('FLAG_MUTABLE or PendingIntent.FLAG_ONE_SHOT'));
      expect(uac2, contains('AtomicInteger'));
      expect(uac2, contains('usbDeviceFromIntent(intent)?.deviceName'));
    });

    test('Qt and Flutter migrate the same plugin session cookies', () {
      final String platformAndroid = _source('Qt/src/PlatformAndroid.cpp');
      expect(platformAndroid, contains('FlutterSharedPreferences'));
      expect(platformAndroid, contains('mergeFlutterCredentials(stored)'));
      expect(
        platformAndroid,
        contains('flutter.panel/plugin-cookies-'),
      );
      expect(platformAndroid, contains('mirrorCredentialToFlutter'));
      expect(platformAndroid, contains('flutterPreferenceExists'));
      expect(platformAndroid, contains('platformDeleteCredential'));
    });

    test('Android FullMode skips desktop-only Qt regressions', () {
      final String cmake = _source('CMakeLists.txt');
      expect(cmake, contains('if(IOS OR ANDROID OR OHOS)'));
      expect(cmake, contains('RHINE_MOBILE_PLATFORM'));
      expect(cmake, contains('if(RHINE_MOBILE_PLATFORM)\n    return()'));
      final String buildScript = _source('scripts/build-flutter-android.cjs');
      expect(
        buildScript,
        contains('android-RhineMusicDatabase-deployment-settings.json'),
      );
    });
  });

  group('LiteMode remains independent', () {
    test('Lite keeps its Flutter host and liteMain entry', () {
      expect(lite, contains('class MainActivity : ModeFlutterActivity()'));
      expect(lite, contains('getDartEntrypointFunctionName(): String = "liteMain"'));
    });

    test('status bar lyrics uses its own Activity and guarded overlay permission', () {
      expect(
        manifestCode,
        contains('android.permission.SYSTEM_ALERT_WINDOW'),
      );
      expect(
        manifestCode,
        contains('android:name=".lite.StatusBarLyricsActivity"'),
      );
      final String activityTag =
          RegExp(
                r'<activity\s+android:name="\.lite\.StatusBarLyricsActivity"[^>]*>',
              )
              .firstMatch(manifestCode)!
              .group(0)!;
      expect(activityTag, contains('android:exported="false"'));
      expect(
        statusBarLyricsActivity,
        contains('class StatusBarLyricsActivity : FlutterActivity()'),
      );
      expect(
        statusBarLyricsActivity,
        contains('StatusBarLyricsSettingsEngine.DART_ENTRYPOINT'),
      );
      expect(statusBarLyricsActivity, contains('provideFlutterEngine'));
      expect(statusBarLyricsActivity, contains('StatusBarLyricsSettingsEngine.bind'));
      expect(statusBarLyricsActivity, contains('StatusBarLyricsSettingsEngine.unbind'));
      expect(statusBarLyricsActivity, contains('channel?.onActivityResult'));
      expect(_source('lib/android_entrypoints.dart'), contains('statusBarLyricsMain'));
      final String modeHost =
          _stripKotlinComments(_source(
            'android/app/src/main/kotlin/rhine/music/database/ModeFlutterActivity.kt',
          ));
      expect(modeHost, contains('StatusBarLyricsChannel.install'));
      expect(modeHost, contains('statusBarLyricsChannel?.dispose()'));
      expect(modeHost, contains('StatusBarLyricsSettingsEngine.scheduleWarmUp'));
      final String settingsEngine =
          _stripKotlinComments(_source(
            'android/app/src/main/kotlin/rhine/music/database/lite/StatusBarLyricsSettingsEngine.kt',
          ));
      expect(
        settingsEngine,
        contains('const val DART_ENTRYPOINT = "statusBarLyricsMain"'),
      );
      expect(settingsEngine, contains('executeDartEntrypoint'));
      expect(statusBarLyricsChannel, contains('fun bind(activity: Activity)'));
      expect(statusBarLyricsChannel, contains('fun unbind(activity: Activity)'));
      expect(lite, contains('installStatusBarLyrics: Boolean = true'));

      final String lyricsMain = _source(
        'lib/lite/status_bar_lyrics_main.dart',
      );
      expect(lyricsMain, contains('WidgetsBindingObserver'));
      expect(lyricsMain, contains('preferences.reload()'));
    });

    test('status bar lyrics propagates typed native failures instead of a canned error', () {
      for (final String code in <String>[
        'overlay_permission_denied',
        'permission_settings_unavailable',
        'permission_settings_security',
        'permission_request_busy',
        'activity_unavailable',
        'bad_args',
      ]) {
        expect(statusBarLyricsChannel, contains('"$code"'), reason: code);
      }
      final String statusBarLyricsOverlay = _source(
        'android/app/src/main/kotlin/rhine/music/database/lite/StatusBarLyricsOverlay.kt',
      );
      for (final String code in <String>[
        'overlay_attach_failed',
        'overlay_update_failed',
        'overlay_detach_failed',
        'config_write_failed',
      ]) {
        expect(statusBarLyricsOverlay, contains('"$code"'), reason: code);
      }
      expect(
        statusBarLyricsChannel,
        contains('result.error(error.code, error.message ?: error.code, error.details)'),
      );
      expect(statusBarLyricsChannel, contains('startActivityForResult'));
      expect(
        _source(
          'android/app/src/main/kotlin/rhine/music/database/lite/StatusBarLyricsConfig.kt',
        ),
        contains('Settings.canDrawOverlays'),
      );
    });

    test('status bar lyrics follows playback visibility and capped Y contract', () {
      final String platform = _source(
        'lib/lite/status_bar_lyrics/status_bar_lyrics_platform.dart',
      );
      expect(platform, contains("'playing': playing"));
      expect(platform, contains('statusBarLyricsMaxYPercent = 10'));
      expect(
        _source('lib/lite/app/lite_app.dart'),
        contains('playing: line.playing'),
      );

      final String visibility = _stripKotlinComments(
        _source(
          'android/app/src/main/kotlin/rhine/music/database/lite/StatusBarLyricsVisibility.kt',
        ),
      );
      expect(visibility, contains('STATUS_BAR_LYRICS_HIDE_DELAY_MS = 3000L'));
      expect(visibility, contains('graceActive'));
      expect(statusBarLyricsChannel, contains('arguments["playing"] as? Boolean'));

      final String overlay = _stripKotlinComments(
        _source(
          'android/app/src/main/kotlin/rhine/music/database/lite/StatusBarLyricsOverlay.kt',
        ),
      );
      expect(overlay, contains('StatusBarLyricsAutoHide'));
      expect(
        overlay,
        contains('updateLyrics(primary: String, secondary: String, playing: Boolean)'),
      );
      expect(overlay, contains('StatusBarLyricsGeometry.maxYDp'));
      expect(overlay, contains('FLAG_NOT_TOUCHABLE'));
      expect(overlay, isNot(contains('handleDrag')));

      final String config = _stripKotlinComments(
        _source(
          'android/app/src/main/kotlin/rhine/music/database/lite/StatusBarLyricsConfig.kt',
        ),
      );
      expect(config, contains('MAX_Y_PERCENT = 10'));

      final String view = _stripKotlinComments(
        _source(
          'android/app/src/main/kotlin/rhine/music/database/lite/StatusBarLyricsView.kt',
        ),
      );
      expect(view, contains('"暂无歌词信息"'));
      expect(view, isNot(contains('onTouchEvent')));
      expect(view, isNot(contains('onDrag')));

      final String settingsPage = _source(
        'lib/lite/pages/status_bar_lyrics_page.dart',
      );
      expect(settingsPage, isNot(contains('显示说明')));
      expect(settingsPage, isNot(contains('悬浮窗权限已授权')));
      expect(settingsPage, isNot(contains('可直接拖动')));
    });
  });

  group('Qt FullMode window entry', () {
    test('the full QML composition root and overlay inputs are shipped', () {
      final String qtCmake = _source('Qt/CMakeLists.txt');
      for (final String file in <String>[
        'qml/Main.qml',
        'qml/Overlay.qml',
        'qml/TouchInput.qml',
        'qml/LocalMusicDialogs.qml',
        'qml/PerformancePanel.qml',
        'qml/WindowChrome.qml',
        'qml/Scene3D.qml',
      ]) {
        expect(qtCmake, contains(file), reason: file);
      }
    });

    test('Main.qml composes the native scene and HUD overlay', () {
      final String main = _source('Qt/qml/Main.qml');
      expect(main, contains('Scene3D {'));
      expect(main, contains('Overlay {'));
      expect(main, contains('rhine.resize(width, height)'));
    });

    test('settings gestures distinguish taps from scrolling', () {
      final String touchInput = _source('Qt/qml/TouchInput.qml');
      expect(touchInput, contains('readonly property bool settings: !!root.backend.state.settingsScrollRect'));
      expect(touchInput, contains('component DragSpeed: QtObject'));
      expect(touchInput, contains('root.backend.flickSettings(speed.released())'));
      expect(touchInput, contains('property bool gestureActive: false'));
      final String hud = _source('Qt/src/NativeHud.cpp');
      expect(hud, contains('m_responsive.advanceFlick(compactSettingsOpen() ? &settingsScroll : nullptr)'));
      final String settings = _source('Qt/src/NativeHudSettings.cpp');
      expect(settings, contains('!categorizedSettingsOpen()'));
      expect(settings, contains('m_responsive.startFlick(stageVelocity, {}, settingsScroll)'));
    });

    test('wide touch scrolling starts over rows without firing their click', () {
      final String touchInput = _source('Qt/qml/TouchInput.qml');
      expect(touchInput, contains('id: wideScrollSurface'));
      expect(touchInput, contains('PointerHandler.CanTakeOverFromAnything'));
      expect(touchInput, contains('dragThreshold: 8'));
      expect(touchInput, contains('centroid.scenePosition'));
      final String overlay = _source('Qt/qml/Overlay.qml');
      expect(overlay, contains('TouchInput {\n        enabled: !overlay.guideVisible\n        stage: overlay\n        backend: rhine'));
      expect(overlay, contains('property bool pressMoved: false'));
      expect(overlay, contains('Math.hypot(mouse.x - pressOrigin.x'));
      expect(overlay, contains('if (!pressMoved && containsMouse && actionStillCurrent) {\n                            rhine.action'));
      expect(overlay, contains('function scrollableAction(action)'));
      expect(overlay, contains('mouse.device === PointerDevice.Mouse'));
      final String hud = _source('Qt/src/NativeHud.cpp');
      expect(hud, contains('archiveTrackScrollRect'));
      expect(touchInput, contains('id: archiveTrackScrollInput'));
      expect(touchInput, contains('root.backend.key(keyName, false)'));
    });

    test('Android keeps HUD raster cache and async session serialization', () {
      final String hud = _source('Qt/src/Hud.cpp');
      expect(hud, contains("qEnvironmentVariable(\"RHINE_HUD_TEXT_CACHE\") != QLatin1String(\"0\")"));
      final String glyphs = _source('Qt/src/Glyphs.cpp');
      expect(glyphs, contains('#if defined(Q_OS_DARWIN) || defined(Q_OS_ANDROID)'));
      expect(glyphs, contains('rasterized = scrollText && drawScrollText(c, a)'));
      expect(glyphs, contains('rasterized = drawRasterCommand(c, a)'));
      final String session = _source('Qt/src/MusicSession.cpp');
      expect(session, contains('QtConcurrent::run'));
      expect(session, contains('writeSessionBytes(directory, bytes)'));
      expect(session, contains('void NativeApplication::saveSessionSync()'));
      final String nativeApplication = _source('Qt/src/NativeApplication.cpp');
      expect(nativeApplication, contains('saveSessionSync();'));
    });

    test('Android 3D policy reaches the renderer defaults', () {
      final String renderer = _source('Qt/src/RhiScene.cpp');
      final String policy = _source('Qt/src/render/AndroidRenderPolicy.h');
      expect(renderer, contains('#include "render/AndroidRenderPolicy.h"'));
      expect(
        renderer,
        contains(
          'RhineRender::renderFlag("RHINE_VK_COMPACT_INSTANCES", true, false)',
        ),
      );
      expect(
        renderer,
        contains(
          'RhineRender::renderFlag("RHINE_VK_DISCARD_UNUSED_DEPTH", true, false)',
        ),
      );
      expect(renderer, contains('RhineRender::androidInstancePoolOnGles()'));
      expect(renderer, contains('rhi->backend() == QRhi::OpenGLES2'));
      expect(renderer, contains('RhineRender::androidSkipIdleMotionWork()'));
      expect(renderer, contains('RhineRender::androidDifferentialGlobals()'));
      expect(renderer, contains('globalsSnapshotValid'));
      expect(policy, contains('androidInstancePoolOnGles()'));
      expect(policy, contains('androidSkipIdleMotionWork()'));
      expect(policy, contains('androidDifferentialGlobals()'));
    });
  });

  group('lite/MainActivity.kt 行动模式横屏提醒', () {
    final String liteKt = File(
      'android/app/src/main/kotlin/rhine/music/database/lite/MainActivity.kt',
    ).readAsStringSync();
    final String liteCode = _stripKotlinComments(liteKt);

    test('不锁方向，横屏提醒走原生 AlertDialog 且由 onConfigurationChanged 接管', () {
      expect(liteCode.contains('setRequestedOrientation'), isFalse);
      expect(liteCode.contains('android:screenOrientation'), isFalse);
      expect(liteCode.contains('AlertDialog.Builder'), isTrue);
      expect(liteCode.contains('onConfigurationChanged'), isTrue);
      expect(liteCode.contains('super.onConfigurationChanged(newConfig)'), isTrue,
          reason: '转发给 FlutterActivity，保持 Flutter 自身的显示指标更新');
    });
  });
}
