// [file] flutter_bootstrap.dart - 区块索引: [run-rhine-app]
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:clarity_flutter/clarity_flutter.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// 进程内只初始化一次诊断 SDK。
///
/// Flutter 入口（模式选择）与 Lite 入口在同一个进程里先后运行：Sentry 的第二次
/// `init` 会关掉上一个 hub 并重装集成，Clarity 也会重复注册。后续宿主只换 root。
bool _diagnosticsInstalled = false;

// [run-rhine-app] runRhineApp
Future<void> runRhineApp(Widget root) async {
  final config = ClarityConfig(
    projectId: "z8vbz4b078",
    logLevel: LogLevel.Info, // Note: Use "LogLevel.Verbose" value while testing to debug initialization issues.
  );

  WidgetsFlutterBinding.ensureInitialized();
  // 边到边：系统栏保持可见但完全透明，内容铺到物理边缘。
  // 原生侧负责 setDecorFitsSystemWindows(false) 与关掉导航栏对比度强制；
  // 这里给透明色 + 首帧浅色图标，运行中由 BasicApp 的 AnnotatedRegion 覆盖。
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Color(0x00000000),
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: Color(0x00000000),
      systemNavigationBarDividerColor: Color(0x00000000),
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    ),
  );
  if (_diagnosticsInstalled) {
    runApp(root);
    return;
  }
  _diagnosticsInstalled = true;
  await SentryFlutter.init(
    (options) {
      options.dsn = 'https://074bb658e7e30c96a433f6fe3f7fd3aa@o4512468751089664.ingest.us.sentry.io/4512510084644864';
      // Set tracesSampleRate to 1.0 to capture 100% of transactions for tracing.
      // We recommend adjusting this value in production.
      options.tracesSampleRate = 1.0;
    },
    appRunner: () => runApp(
      SentryWidget(
        child: ClarityWidget(app: root, clarityConfig: config),
      ),
    ),
  );
  // await Sentry.captureException(Exception('This is a sample exception.'));
}
