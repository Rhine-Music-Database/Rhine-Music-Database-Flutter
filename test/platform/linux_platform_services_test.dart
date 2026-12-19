import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:rhine_music_database/data/settings/basic_settings_port.dart';
import 'package:rhine_music_database/platform/linux_platform_services.dart';
import 'package:rhine_music_database/platform/media_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Host implements BasicSettingsHostPort {
  int packageInfoCalls = 0;
  final List<String> opened = <String>[];

  @override
  Future<BasicSettingsPackageInfo> packageInfo() async {
    packageInfoCalls += 1;
    return const BasicSettingsPackageInfo(
      packageName: 'rhine.music.linux',
      versionName: '1.2.3',
      versionCode: 42,
      debuggable: false,
    );
  }

  @override
  Future<bool> openUrl(String url) async {
    opened.add(url);
    return true;
  }
}

void main() {
  test('package info maps Linux package metadata', () async {
    PackageInfo.setMockInitialValues(
      appName: 'RHINE Music Database',
      packageName: 'rhine.music.linux',
      version: '1.2.3',
      buildNumber: '42',
      buildSignature: '',
    );

    final BasicSettingsPackageInfo info =
        await const LinuxBasicSettingsHostPort().packageInfo();

    expect(info.packageName, 'rhine.music.linux');
    expect(info.versionName, '1.2.3');
    expect(info.versionCode, 42);
    expect(info.debuggable, isTrue);
  });

  test('openUrl delegates only web URLs to xdg-open', () async {
    final List<(String, List<String>)> calls =
        <(String, List<String>)>[];
    final LinuxBasicSettingsHostPort host = LinuxBasicSettingsHostPort(
      runProcess: (String executable, List<String> arguments) async {
        calls.add((executable, List<String>.of(arguments)));
        return ProcessResult(0, 0, '', '');
      },
    );

    expect(await host.openUrl('https://example.com/rhine'), isTrue);
    expect(await host.openUrl('file:///tmp/not-allowed'), isFalse);
    expect(calls.length, 1);
    expect(calls.single.$1, 'xdg-open');
    expect(calls.single.$2, <String>['https://example.com/rhine']);
  });

  test('openUrl reports a non-zero launcher result as failure', () async {
    final LinuxBasicSettingsHostPort host = LinuxBasicSettingsHostPort(
      runProcess: (_, _) async => ProcessResult(1, 3, '', 'no handler'),
    );

    expect(await host.openUrl('https://example.com/rhine'), isFalse);
  });

  test('Linux settings port shares preferences and routes host operations',
      () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final _Host host = _Host();
    final LinuxBasicSettingsPort port = LinuxBasicSettingsPort(host: host);

    expect(await port.write('panel/theme', 'dark'), isTrue);
    expect(
      await port.readAll(),
      <String, String>{'panel/theme': 'dark'},
    );
    expect((await port.packageInfo()).versionName, '1.2.3');
    expect(await port.openUrl('https://example.com/rhine'), isTrue);
    expect(host.packageInfoCalls, 1);
    expect(host.opened, <String>['https://example.com/rhine']);
  });

  test('Linux media session exposes the real cache directory without pretending controls exist',
      () async {
    final Directory directory =
        await Directory.systemTemp.createTemp('rhine-linux-cache-');
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });
    final LinuxMediaSessionPort port = LinuxMediaSessionPort(
      cacheDirectory: () async => directory.path,
      startMpris: (_, _) async => null,
    );

    expect(await port.cacheDirectory(), directory.path);
    expect(await port.ensureStarted(), isFalse);
    await port.update(
      const MediaSessionState(
        playing: true,
        positionMs: 1000,
        durationMs: 5000,
        title: 'Song',
      ),
    );
    await port.stop();
    await port.dispose();
  });

  test('Linux gallery saves sanitized images and avoids overwriting files',
      () async {
    final Directory pictures =
        await Directory.systemTemp.createTemp('rhine-pictures-');
    addTearDown(() async {
      if (await pictures.exists()) {
        await pictures.delete(recursive: true);
      }
    });
    final Uint8List bytes = Uint8List.fromList(<int>[1, 2, 3, 4]);

    expect(
      await saveLinuxGalleryImage(
        bytes: bytes,
        name: '../../cover.png',
        mime: 'image/png',
        picturesDirectory: () async => pictures.path,
      ),
      isNull,
    );
    expect(
      await saveLinuxGalleryImage(
        bytes: bytes,
        name: 'cover.png',
        mime: 'image/png',
        picturesDirectory: () async => pictures.path,
      ),
      isNull,
    );

    final Directory saved = Directory('${pictures.path}/RHINE Music');
    expect(await File('${saved.path}/cover.png').readAsBytes(), bytes);
    expect(await File('${saved.path}/cover (2).png').readAsBytes(), bytes);
    expect(
      await saveLinuxGalleryImage(
        bytes: Uint8List(0),
        name: 'empty.png',
        mime: 'image/png',
        picturesDirectory: () async => pictures.path,
      ),
      isNotEmpty,
    );
  });
}
