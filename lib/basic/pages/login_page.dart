/// 横屏登录弹层（Qt `NativeHud::loginPanel`，`NativeHudLibrary.cpp:271-330`）。
///
/// 登录态、扫码提示、设备码提示与冷却文案全部由宿主算好传进来，页面只做译码：
/// 空串不放进 `text` 表（Qt 那边同样按「有值才写」处理）。
library;

import '../../domain/account/login_controller.dart' show LoginState;
import '../../hud/modals/login_modal.dart' as login_modal;
import '../../provider/provider_gateway.dart' show ProviderLoginMethod;
import '../basic_hud_resources.dart';
import '../basic_hud_sink.dart';
import '../basic_view_context.dart';

void paintLoginPage(
  BasicViewContext context,
  BasicHudSink sink,
  LoginState loginState,
  List<ProviderLoginMethod> methods,
  String providerName,
  String scanHint,
  String deviceNotice,
  String cooldownLabel,
) {
  final BasicGlyphPorts ports = context.ports;
  final double width = context.width;
  final bool dark = context.dark;
  final login_modal.LoginModalFrame frame = login_modal.LoginModal(
    textPort: ports,
    stageWidth: width,
    state: loginState,
    text: <String, String>{
      if (scanHint.isNotEmpty) 'scanHint': scanHint,
      if (deviceNotice.isNotEmpty) 'deviceNotice': deviceNotice,
    },
    methods: methods,
    cooldownLabel: cooldownLabel,
    title: login_modal.loginModalTitle(providerName),
    subtitle: login_modal.loginModalSubtitle(scanHint),
    dark: dark,
  ).build();
  sink.commands.addAll(frame.commands);
  sink.hits.addAll(frame.hits);
}
