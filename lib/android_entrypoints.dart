// [file] android_entrypoints.dart - 区块索引: [entry]
// The Android bundle keeps the Flutter entry root and the independent Lite root.
import 'lite/main.dart' as lite;
import 'main.dart' as entry;

// [entry] main
Future<void> main() => entry.main();

@pragma('vm:entry-point')
Future<void> liteMain() => lite.main();
