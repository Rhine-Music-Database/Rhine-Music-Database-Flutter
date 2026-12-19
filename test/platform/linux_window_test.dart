import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/platform/linux_window.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel channel = MethodChannel(linuxWindowChannelName);

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test('window channel maps GTK methods and boolean replies', () async {
    final List<String> calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call.method);
      return call.method != 'toggleFullscreen';
    });
    final MethodChannelLinuxWindow window = MethodChannelLinuxWindow();

    expect(await window.isFullscreen(), isTrue);
    expect(await window.toggleFullscreen(), isFalse);
    await window.raiseWindow();

    expect(calls, <String>['isFullscreen', 'toggleFullscreen', 'raise']);
  });

  test('missing window channel degrades without throwing', () async {
    final MethodChannelLinuxWindow window = MethodChannelLinuxWindow();

    expect(await window.isFullscreen(), isFalse);
    expect(await window.toggleFullscreen(), isFalse);
    await window.raiseWindow();
  });
}
