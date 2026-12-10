// [file] main.dart - 区块索引: [run-rhine-app]
// Flutter 启动入口：只负责模式引导与交接，不承载 FullMode 业务界面。
import 'entry/entry_app.dart';
import 'core/diagnostics/flutter_bootstrap.dart';

// [run-rhine-app] runRhineApp
Future<void> main() => runRhineApp(const EntryApp());
