// [file] lite_account_page.dart - 区块索引: [account] [login] [logout]
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

import '../../domain/account/login_controller.dart';
import '../../provider/provider_descriptor.dart';
import '../../provider/provider_gateway.dart';
import '../app/lite_theme.dart';
import '../widgets/lite_controls.dart';
import '../widgets/lite_frosted.dart';
import '../widgets/lite_image_fade.dart';

// [account] 对应 Full 登录页；共享账号状态机与会话。
class LiteAccountPage extends StatefulWidget {
  const LiteAccountPage({
    super.key,
    required this.descriptor,
    required this.login,
    this.variant = '',
    this.onLogout,
  });

  final ProviderDescriptor? descriptor;
  final LoginController? login;
  final String variant;
  final Future<void> Function()? onLogout;

  @override
  State<LiteAccountPage> createState() => _LiteAccountPageState();
}

class _LiteAccountPageState extends State<LiteAccountPage> {
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _code = TextEditingController();
  final ScrollController _scroll = ScrollController();
  Timer? _cooldown;

  @override
  void initState() {
    super.initState();
    widget.login?.addListener(_loginChanged);
    _updateCooldown();
  }

  @override
  void didUpdateWidget(LiteAccountPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.login != widget.login) {
      oldWidget.login?.removeListener(_loginChanged);
      widget.login?.addListener(_loginChanged);
    }
    if (oldWidget.descriptor?.id != widget.descriptor?.id) {
      _phone.clear();
      _code.clear();
    }
    _updateCooldown();
  }

  void _loginChanged() {
    setState(() {});
    _updateCooldown();
  }

  void _updateCooldown() {
    final LoginController? login = widget.login;
    if (login == null ||
        (login.cooldownSeconds == 0 && login.smsRetrySeconds == 0)) {
      _cooldown?.cancel();
      _cooldown = null;
      return;
    }
    _cooldown ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => _loginChanged(),
    );
  }

  @override
  void dispose() {
    _cooldown?.cancel();
    widget.login?.removeListener(_loginChanged);
    _phone.dispose();
    _code.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ProviderDescriptor? provider = widget.descriptor;
    final LoginController? login = widget.login;
    final LoginState? state = login?.state;
    final bool supportsAccount =
        provider != null &&
        (provider.capability('account', fallback: false) ||
            provider.capability('login', fallback: false));
    return ListView(
      key: const PageStorageKey<String>('lite-account'),
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(parent: LiteScrollPhysics()),
      // [detail] 全屏详情无底部浮层，只留滚动收尾余量。
      padding: const EdgeInsets.only(bottom: liteDetailBottomInset),
      children: <Widget>[
        const LitePageHeading(
          title: '我的',
          index: 'AC',
          caption: 'ACCOUNT / 账号',
        ),
        if (provider != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
            child: LiteSurfaceCard(
              accent: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    provider.nameForVariant(widget.variant),
                    style: TextStyle(
                      color: LitePalette.of(context).ink,
                      fontSize: 21,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    provider.detail,
                    style: TextStyle(
                      color: LitePalette.of(context).muted,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (provider == null)
          const _AccountNotice('平台尚未就绪')
        else if (!supportsAccount)
          const _AccountNotice('此平台无需账号')
        else if (login?.restoring == true)
          const _AccountNotice('正在恢复账号')
        else if (login == null ||
            state == null ||
            state.provider != provider.id)
          const _AccountNotice('账号暂不可用')
        else if (state.loggedIn)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: LiteSurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    state.nickname.isEmpty ? '已登录' : state.nickname,
                    style: TextStyle(
                      color: LitePalette.of(context).ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    state.accountId,
                    style: TextStyle(
                      color: LitePalette.of(context).muted,
                      fontSize: 10,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: LiteTerminalButton(
                      label: '退出登录',
                      onPressed: state.loading
                          ? null
                          : widget.onLogout ?? login.logout,
                    ),
                  ),
                ],
              ),
            ),
          )
        else ...<Widget>[
          _AccountNotice(
            state.phase == LoginPhase.failed ? '未登录 · ${state.status}' : '未登录',
            strong: state.phase == LoginPhase.failed,
          ),
          if (provider.capability('login', fallback: false))
            ..._loginControls(login, state),
        ],
      ],
    );
  }

  List<Widget> _loginControls(LoginController login, LoginState state) {
    final List<ProviderLoginMethod> methods = login.methods;
    if (methods.isEmpty) return const <Widget>[];
    final bool sms = methods.any(
      (method) => method.id == state.methodId && method.type == 'sms',
    );
    return <Widget>[
      LiteSegmentedTabs(
        items: <LiteTabItem>[
          for (final ProviderLoginMethod method in methods)
            LiteTabItem(method.label, method.id),
        ],
        selected: state.methodId,
        onSelected: state.loading
            ? (_) {}
            : (Object value) => login.chooseMethod(value as String),
        onDoubleTap: (Object value) => liteScrollToTop(_scroll),
      ),
      if (sms) ..._smsControls(login, state) else ..._qrControls(login, state),
    ];
  }

  /// 扫码分支：二维码卡片（白底可扫、细边框、均匀留白）+ 分层提示 + 操作行。
  ///
  /// 层级：码 → 扫码提示（muted）→ 流程状态（preparing/waiting muted、confirming
  /// amber 强调、failed 常规墨色）→ 主按钮 + 取消（3:2，取消只在流程中显示）。
  List<Widget> _qrControls(LoginController login, LoginState state) {
    final BuildContext context = this.context;
    final ProviderDescriptor? provider = widget.descriptor;
    final String rawHint = provider?.text('scanHint') ?? '';
    final String hint = rawHint.isEmpty
        ? '请用${provider?.nameForVariant(widget.variant) ?? '平台'} App 扫描并确认登录'
        : rawHint;
    final String deviceNotice = provider?.text('deviceNotice') ?? '';
    final bool hasQr = state.qrImage.isNotEmpty || state.qrText.isNotEmpty;
    final bool showCard =
        hasQr ||
        state.phase == LoginPhase.preparing ||
        state.phase == LoginPhase.waiting ||
        state.phase == LoginPhase.confirming;
    return <Widget>[
      if (showCard)
        Center(
          child: Container(
            width: 232,
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.all(14),
            // 二维码必须浅底深点才能扫，深色模式下也固定白底。
            color: Colors.white,
            child: _LoginCode(image: state.qrImage, text: state.qrText),
          ),
        )
      else if (state.phase == LoginPhase.idle)
        const _AccountNotice('登录后将开启多端同步'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (showCard) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                hint,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: LitePalette.of(context).muted,
                  fontSize: 11,
                ),
              ),
            ],
            if (deviceNotice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  deviceNotice,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: LitePalette.of(context).muted,
                    fontSize: 10,
                  ),
                ),
              ),
            ..._phaseStatusLine(state, hint),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  flex: 3,
                  child: LiteTerminalButton(
                    label: switch ((state.phase, login.cooldownSeconds)) {
                      (_, final int seconds) when seconds > 0 =>
                        '$seconds 秒后可重新生成',
                      (LoginPhase.idle, _) => '生成登录二维码',
                      _ => '重新生成二维码',
                    },
                    primary: true,
                    onPressed: state.loading || !login.canRegenerate
                        ? null
                        : login.regenerate,
                  ),
                ),
                if (state.phase != LoginPhase.idle) ...<Widget>[
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: LiteTerminalButton(
                      label: '取消登录',
                      onPressed: login.cancel,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    ];
  }

  /// 短信分支：手机号 + 验证码 + 操作行，底部显示流程状态。
  List<Widget> _smsControls(LoginController login, LoginState state) {
    return <Widget>[
      _AccountField(
        controller: _phone,
        label: '手机号',
        keyboardType: TextInputType.phone,
      ),
      _AccountField(
        controller: _code,
        label: '短信验证码',
        keyboardType: TextInputType.number,
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: LiteTerminalButton(
                    label: login.smsRetrySeconds > 0
                        ? '${login.smsRetrySeconds} 秒后重发'
                        : '发送验证码',
                    onPressed: state.loading || login.smsRetrySeconds > 0
                        ? null
                        : () => login.sendCode(_phone.text),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: LiteTerminalButton(
                    label: '登录',
                    primary: true,
                    onPressed: state.loading
                        ? null
                        : () => login.submitCode(_phone.text, _code.text),
                  ),
                ),
              ],
            ),
            ..._phaseStatusLine(state, ''),
          ],
        ),
      ),
    ];
  }

  /// 流程状态行：confirming 用 amber 强调（进行中的正反馈），failed 用墨色
  /// 常规体（错误是可读信息，不是警报），其余 muted。没有可显示的内容时返回空。
  List<Widget> _phaseStatusLine(LoginState state, String hint) {
    final String? text;
    final bool accent;
    switch (state.phase) {
      case LoginPhase.confirming:
        text = '已扫描，请确认';
        accent = true;
      case LoginPhase.failed:
        text = state.status.isEmpty ? null : state.status;
        accent = false;
      case LoginPhase.preparing:
        text = '正在准备二维码…';
        accent = false;
      default:
        final String status = state.status;
        text = status.isEmpty || status == hint ? null : status;
        accent = false;
    }
    if (text == null) {
      return const <Widget>[];
    }
    return <Widget>[
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          text,
          style: TextStyle(
            color: accent ? LitePalette.amber : LitePalette.of(context).muted,
            fontSize: 11,
            fontWeight: accent ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    ];
  }
}

class _AccountNotice extends StatelessWidget {
  const _AccountNotice(this.text, {this.strong = false});

  final String text;

  /// 强调态：登录失败的错误信息用墨色加粗，而不是淹没在 muted 里。
  final bool strong;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
    child: Text(
      text,
      style: TextStyle(
        color: strong
            ? LitePalette.of(context).ink
            : LitePalette.of(context).muted,
        fontSize: 11,
        fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
      ),
    ),
  );
}

class _AccountField extends StatelessWidget {
  const _AccountField({
    required this.controller,
    required this.label,
    required this.keyboardType,
  });

  final TextEditingController controller;
  final String label;
  final TextInputType keyboardType;

  @override
  Widget build(BuildContext context) => Container(
    // 与页内其他内容对齐 20px 边距；全出血的输入框和下方按钮的边距对不上。
    margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    decoration: BoxDecoration(
      color: LitePalette.of(context).surface,
      border: Border.all(color: LitePalette.of(context).line, width: .8),
    ),
    child: TextField(
      controller: controller,
      keyboardType: keyboardType,
      style: TextStyle(color: LitePalette.of(context).ink),
      decoration: InputDecoration(labelText: label, border: InputBorder.none),
    ),
  );
}

class _LoginCode extends StatelessWidget {
  const _LoginCode({required this.image, required this.text});

  final String image;
  final String text;

  @override
  Widget build(BuildContext context) {
    final Widget fallback = _textCode();
    Widget child = fallback;
    final Uri? uri = Uri.tryParse(image);
    if (uri != null &&
        uri.host.isNotEmpty &&
        (uri.scheme == 'https' || uri.scheme == 'http')) {
      child = Image.network(
        image,
        frameBuilder: liteImageFadeBuilder(),
        errorBuilder: (_, _, _) => fallback,
      );
    } else if (image.startsWith('data:image/') && image.length <= 1024 * 1024) {
      try {
        child = Image.memory(
          UriData.parse(image).contentAsBytes(),
          frameBuilder: liteImageFadeBuilder(),
          errorBuilder: (_, _, _) => fallback,
        );
      } on FormatException {
        child = fallback;
      }
    }
    return SizedBox.square(dimension: 200, child: child);
  }

  Widget _textCode() {
    if (text.isEmpty) return const Center(child: Text('暂不可用或正在加载'));
    try {
      final QrImage code = QrImage(
        QrCode(
          payload: QrPayload.fromString(text),
          errorCorrectLevel: QrErrorCorrectLevel.medium,
        ),
      );
      return CustomPaint(painter: _LoginCodePainter(text, code));
    } on Exception {
      return Center(child: SelectableText(text));
    }
  }
}

class _LoginCodePainter extends CustomPainter {
  _LoginCodePainter(this.data, this.code);

  final String data;
  final QrImage code;

  @override
  void paint(Canvas canvas, Size size) {
    final double cell = (size.shortestSide / (code.moduleCount + 8))
        .floorToDouble();
    final double inset = ((size.shortestSide - code.moduleCount * cell) / 2)
        .floorToDouble();
    final Paint ink = Paint()..color = Colors.black;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    for (int row = 0; row < code.moduleCount; row++) {
      for (int column = 0; column < code.moduleCount; column++) {
        if (code.isDark(row, column)) {
          canvas.drawRect(
            Rect.fromLTWH(
              inset + column * cell,
              inset + row * cell,
              cell,
              cell,
            ),
            ink,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_LoginCodePainter oldDelegate) => oldDelegate.data != data;
}
