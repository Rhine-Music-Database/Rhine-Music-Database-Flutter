import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/lite/app/lite_app.dart';
import 'package:rhine_music_database/lite/app/lite_shell.dart';
import 'package:rhine_music_database/lite/pages/lite_account_page.dart';
import 'package:rhine_music_database/lite/pages/lite_plugins_page.dart';
import 'package:rhine_music_database/lite/pages/lite_settings_page.dart';
import 'package:rhine_music_database/lite/audio/pages/lite_audio_settings_page.dart';
import 'package:rhine_music_database/data/settings/basic_settings_port.dart';
import 'package:rhine_music_database/plugin/plugin_manager.dart';
import 'package:rhine_music_database/plugin/plugin_models.dart';
import 'package:rhine_music_database/provider/plugin_bridge.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('the plugin edition and account page follow the active session', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.runAsync(SharedPreferences.getInstance);
    tester.view.physicalSize = const Size(393, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final plugins = _Plugins(installed: const [_editionPlugin]);
    addTearDown(plugins.dispose);
    final messenger = tester.binding.defaultBinaryMessenger;
    final account = Completer<Map<String, Object?>>();
    final accountRequests = <Object?>[];
    const channel = MethodChannel(pluginBridgeChannelName);
    const settingsChannel = MethodChannel(basicSettingsChannelName);
    messenger.setMockMethodCallHandler(settingsChannel, (call) async {
      if (call.method == 'packageInfo') {
        return <String, Object?>{
          'packageName': 'test',
          'versionName': '1',
          'versionCode': 1,
          'debuggable': true,
        };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(settingsChannel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'request') return null;
      final args = call.arguments as Map;
      if (args['operation'] == 'account') {
        accountRequests.add(args['environment']);
        if (accountRequests.length == 1) return account.future;
      }
      return {'ok': true};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(LiteApp(pluginManager: plugins));
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (tester.widget<LiteShell>(find.byType(LiteShell)).announcement == null) {
        break;
      }
    }
    expect(tester.widget<LiteShell>(find.byType(LiteShell)).announcement, isNull);

    Future<void> tap(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      expect(target.hitTestable(), findsOneWidget, reason: 'Missing action $label');
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('设置');
    await tap('切换平台');
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('验证来源'), findsOneWidget);
    await tap('验证来源');
    await tap('第二版');
    expect(accountRequests, [{'EDITION': 'second'}]);
    expect(find.text('验证来源 · 第二版'), findsOneWidget);
    await tap('我的');
    expect(find.text('正在恢复账号'), findsOneWidget);
    account.complete({'ok': true});
    await tester.pumpAndSettle();
    expect(find.text('正在恢复账号'), findsNothing);
    expect(find.text('插件扫码'), findsOneWidget);
    expect(find.text('插件短信'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap('切换平台');
    await tap('验证来源');
    await tap('第一版');
    expect(accountRequests.last, {'EDITION': 'first'});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('panel/fixture-edition'), 'first');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'account and plugins are settings detail pages with system back navigation',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await tester.runAsync(SharedPreferences.getInstance);
      tester.view.physicalSize = const Size(393, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final plugins = _Plugins();
      addTearDown(plugins.dispose);
      const settingsChannel = MethodChannel(basicSettingsChannelName);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(settingsChannel, (call) async {
        if (call.method == 'packageInfo') {
          return <String, Object?>{
            'packageName': 'test',
            'versionName': '1',
            'versionCode': 1,
            'debuggable': true,
          };
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(settingsChannel, null));
      await tester.pumpWidget(LiteApp(pluginManager: plugins));
      await tester.pumpAndSettle();

      Finder visible(Type type) => find.byType(type).hitTestable();
      final settingsTab = find.widgetWithText(InkWell, '设置').hitTestable();

      await tester.tap(settingsTab);
      await tester.pumpAndSettle();
      expect(visible(LiteSettingsPage), findsOneWidget);
      expect(visible(LiteAccountPage), findsNothing);
      expect(visible(LitePluginsPage), findsNothing);
      await tester.dragFrom(const Offset(320, 340), const Offset(-280, 0));
      await tester.pumpAndSettle();
      expect(visible(LiteSettingsPage), findsOneWidget);
      expect(visible(LiteAccountPage), findsNothing);
      expect(visible(LitePluginsPage), findsNothing);

      Future<void> tapSettingsRow(String label) async {
        final Finder row = find.text(label);
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(row.hitTestable());
        await tester.pumpAndSettle();
      }

      await tapSettingsRow('我的');
      expect(visible(LiteAccountPage), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('lite-detail-back')),
        findsNothing,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(visible(LiteAccountPage), findsNothing);
      expect(visible(LiteSettingsPage), findsOneWidget);

      await tapSettingsRow('插件管理');
      expect(visible(LitePluginsPage), findsOneWidget);
      expect(find.text('导航验证插件').hitTestable(), findsOneWidget);

      await tester.tap(find.text('导航验证插件').hitTestable());
      await tester.pumpAndSettle();
      expect(visible(LitePluginDetailPage), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(visible(LitePluginDetailPage), findsNothing);
      expect(visible(LitePluginsPage), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(visible(LitePluginsPage), findsNothing);
      expect(visible(LiteSettingsPage), findsOneWidget);

      await tapSettingsRow('高级音频设置');
      expect(visible(LiteAudioSettingsPage), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(visible(LiteAudioSettingsPage), findsNothing);
      expect(visible(LiteSettingsPage), findsOneWidget);
      // [detail] 全屏化后详情期间底部导航整体隐藏，系统返回键是唯一出口。
      await tapSettingsRow('我的');
      expect(visible(LiteAccountPage), findsOneWidget);
      expect(find.text('ARCHIVE').hitTestable(), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(visible(LiteAccountPage), findsNothing);
      expect(visible(LiteSettingsPage), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

class _Plugins extends PluginManager {
  _Plugins({this.installed = const []}) : super(rootResolver: () async => null);

  @override
  final List<InstalledPlugin> installed;

  @override
  List<MarketPluginEntry> get market => const <MarketPluginEntry>[
    MarketPluginEntry(
      id: 'navigation-fixture',
      name: '导航验证插件',
      description: '',
      version: '1.0',
      publisher: '',
      license: '',
      path: '',
      entryFile: '',
      files: [],
      raw: {},
    ),
  ];
}

const _editionPlugin = InstalledPlugin(
  enabled: true,
  userInstalled: true,
  manifest: PluginManifest(
    id: 'edition-fixture',
    name: '验证来源',
    version: '1.0.0',
    apiVersion: '2.0',
    entryFile: 'plugin.cjs',
    publisher: '',
    license: '',
    capabilities: ['account', 'login'],
    raw: {
      'schemaVersion': 2,
      'id': 'edition-fixture',
      'display': {
        'name': '验证来源',
        'nameByVariant': {'second': '验证来源 · 第二版'},
      },
      'capabilities': {'account': true, 'login': true},
      'credentials': {
        'variantPreference': 'fixture-edition',
        'variants': [
          {'id': 'first', 'label': '第一版'},
          {'id': 'second', 'label': '第二版'},
        ],
      },
      'login': {
        'methods': [
          {'id': 'scan', 'type': 'qr', 'label': '插件扫码'},
          {'id': 'code', 'type': 'sms', 'label': '插件短信'},
        ],
      },
      'runtime': {'env': {'EDITION': r'$variant'}},
    },
  ),
);
