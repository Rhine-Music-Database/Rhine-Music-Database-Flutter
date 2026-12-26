// HarmonyOS 双入口：模式选择与行动模式共用同一 Flutter 引擎。
import 'main.dart' as entry;

@pragma('vm:entry-point')
Future<void> main() => entry.main();
