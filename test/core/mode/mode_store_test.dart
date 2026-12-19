import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/core/mode/mode_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('rhine.music/mode');
  const store = AndroidModeStore();

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('reads native states and writes only the selected mode', () async {
    Object? native = 'missing';
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'write' => native = call.arguments,
        'read' => native,
        _ => throw MissingPluginException(),
      };
    });

    expect(await store.read(), ModeSelection.missing);
    await store.write(RhineMode.lite);
    expect(await store.read(), ModeSelection.lite);
    await store.write(RhineMode.full);
    expect(await store.read(), ModeSelection.full);
    native = 'invalid';
    expect(await store.read(), ModeSelection.invalid);
  });

  test('fails a write unconfirmed by native', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => 'full');
    await expectLater(store.write(RhineMode.lite), throwsStateError);
  });

  test('missing native channel does not imply a missing preference', () async {
    await expectLater(store.read(), throwsA(isA<MissingPluginException>()));
  });

  group('SharedPreferencesModeStore', () {
    test('persists full and lite selections', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      const SharedPreferencesModeStore desktop = SharedPreferencesModeStore();

      expect(await desktop.read(), ModeSelection.missing);
      await desktop.write(RhineMode.full);
      expect(await desktop.read(), ModeSelection.full);
      await desktop.write(RhineMode.lite);
      expect(await desktop.read(), ModeSelection.lite);
    });

    test('distinguishes an invalid stored value from a missing one', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        SharedPreferencesModeStore.modePreferenceKey: 'unknown',
      });
      const SharedPreferencesModeStore desktop = SharedPreferencesModeStore();

      expect(await desktop.read(), ModeSelection.invalid);
    });
  });
}
