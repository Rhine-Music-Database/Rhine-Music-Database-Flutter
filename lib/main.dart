// [file] main.dart - 区块索引: [run-rhine-app]
// Flutter 启动入口：Android 交接原生宿主，Linux 交接 Qt Full 或在进程内运行 Lite。
import 'core/diagnostics/flutter_bootstrap.dart';
import 'entry/platform_entry.dart';

// [run-rhine-app] runRhineApp
Future<void> main() => runRhineApp(const PlatformEntryApp());
