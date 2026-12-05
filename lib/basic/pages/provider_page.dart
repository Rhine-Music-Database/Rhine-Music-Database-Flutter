/// 横屏平台弹层（Qt `NativeHud::platformPanel`，`NativeHudModal.cpp:400-419`）。
///
/// 「本地音乐」开关取自 [BasicViewContext.localMusicEnabled]（与宿主
/// `BasicHudFrame.build(localMusicEnabled:)` 同源），页面因此不再多收一个参数；
/// 关掉时本地平台条目整条不出现。
library;

import '../../hud/modals/provider_modal.dart' as provider_modal;
import '../../provider/provider_descriptor.dart';
import '../../provider/provider_gateway.dart' show ProviderAccount;
import '../basic_hud_resources.dart';
import '../basic_hud_sink.dart';
import '../basic_view_context.dart';

void paintProviderPage(
  BasicViewContext context,
  BasicHudSink sink,
  List<ProviderDescriptor> providers,
  Map<String, ProviderAccount?> accounts,
) {
  final BasicGlyphPorts ports = context.ports;
  final double width = context.width;
  final bool dark = context.dark;
  final String providerId = context.providerId;
  final bool localMusicEnabled = context.localMusicEnabled;
  final provider_modal.ProviderModalFrame frame = provider_modal.ProviderModal(
    textPort: ports,
    stageWidth: width,
    dark: dark,
    opacity: 1,
    offset: 0,
    currentProvider: providerId,
    credentials: <String>{
      for (final MapEntry<String, ProviderAccount?> entry in accounts.entries)
        if (entry.value?.loggedIn ?? false) entry.key,
    },
    localMusicEnabled: localMusicEnabled,
    entries: providers.isEmpty
        ? null
        : <provider_modal.ProviderModalEntry>[
            for (final ProviderDescriptor descriptor in providers)
              if (localMusicEnabled || descriptor.id != 'local')
                provider_modal.ProviderModalEntry(
                  id: descriptor.id,
                  name: descriptor.name,
                  label: descriptor.label,
                  detail: descriptor.detail,
                ),
          ],
  ).build();
  sink.commands.addAll(frame.commands);
  sink.hits.addAll(frame.hits);
}
