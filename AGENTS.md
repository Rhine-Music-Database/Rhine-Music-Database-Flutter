# 项目 Agent 指南

## 适用范围

- 当前发布目标是 Android Flutter + 同进程 Qt native，支持 Android 9（API 28）及以上，仅 `arm64-v8a`。
- 桌面/iOS 文档和未迁移 Qt 代码不是当前出包路径；不要把它们当作可发布目标。
- Qt/Flutter 进程内边界、PlatformView、MethodChannel、平台判断、启动同意门及 Android 诊断/缓存路径属于运行契约，除任务明确要求外必须保留。

## 环境与依赖

- Node.js 依赖以 `package-lock.json` 为准，安装用 `npm ci`；Dart/Flutter 依赖以 `pubspec.lock` 为准。
- Android SDK、NDK、JDK、Qt kit 与签名材料的版本和路径见 `docs/ANDROID.md`，不要在不同脚本间自行复制环境逻辑。

## 常用命令

| 任务 | 命令 |
| --- | --- |
| 单个 Dart/Flutter 测试 | `flutter test test/domain/player/playback_queue_test.dart -r expanded` |
| 指定 Dart 源码静态检查 | `dart analyze lib/domain/player/playback_queue.dart` |
| JavaScript lint | `npm run lint` |
| 自维护源码格式检查 | `npm run format:check` |
| 插件契约锁检查 | `npm run check:contract-freeze` |
| provider 字面量检查 | `npm run check:provider-literals` |
| 插件离线回归 | `node --test scripts/test-plugin-registry.cjs scripts/test-plugin-package.cjs scripts/test-ios-bridge-plugin.cjs` |
| Qt 工程守卫 | `python3 scripts/check-qt-project.py` |
| Android Qt 环境检查 | `npm run build:qt:android -- --check` |
| Android debug APK | `npm run build:flutter:android -- --debug` |
| Android release APK | `npm run build:flutter:android` |
| 空白错误检查 | `git diff --check` |

报告实际运行结果；未运行、局部通过或存在既有失败时，不得表述为全量通过。

## 约定

- 正式 Android 产物只走 `npm run build:flutter:android`；裸 `flutter build apk` 会跳过 Qt、资源和版本码编排步骤。Gradle 在出包前有两条硬门：Qt staging 必须按 `res/values/libs.xml` 清单完整（缺库即失败），Dart 入口必须是 `lib/android_entrypoints.dart`（缺 `liteMain` 会让行动模式启动即黑屏）。
- 修改插件 SDK、manifest/descriptor 或 operation 时，同步更新类型、schema、实现和回归测试；有意变更契约后先运行 `node scripts/check-contract-freeze.cjs --write`，再运行 `npm run check:contract-freeze`。
- 涉及 HUD、场景、布局或平台能力的 Flutter 改动，先查 `docs/flutter-migration/contracts/` 中的对应冻结契约，不要凭截图或实现习惯改写协议。
- 新增运行时资源时同步更新 `pubspec.yaml` 的 `flutter.assets`；目录声明不递归。
- `build/`、`output/`、`.dart_tool/`、`generated/`、`node_modules/` 是生成或本地目录，修改源头脚本而不是手改产物。
- `third_party/` 与 `vendor/` 是上游或依赖树；优先调整 `.gitmodules`、锁文件或构建脚本，并遵守其嵌套 `AGENTS.md`。
- `Qt/android/build.gradle` 的上半段是 Qt 模板副本；Qt 升级后运行 `node scripts/android-gradle-sync.cjs`，仅维护 `RHINE additions below` 追加段。
- 不要格式化、批量改写或自主清理第三方与生成目录；`scripts/format.cjs` 的白名单就是边界。
- 不提交签名材料、口令文件、`*.key`、`.sentry-dsn` 或本地凭据。
- 若任务要求提交，沿用 `type(scope): 简述` 的中文单行标题，并且只暂存本任务相关改动。

## 外部参考

| 需要 | 文件 |
| --- | --- |
| 项目概览与架构 | `README.md` |
| Android 构建、签名与平台集成 | `docs/ANDROID.md` |
| 插件宿主与安装事务 | `docs/插件系统.md` |
| 插件 SDK 与 manifest | `MusicBridge/plugins/sdk/README.md` |
| Flutter/Qt 宿主架构 | `docs/flutter-migration/adr/0001-host-architecture.md` |
| HUD 传输契约 | `docs/flutter-migration/contracts/hud-protocol.md` |
| 音频与播放链路 | `docs/audio/service-chain.md` |
| Lite 音频链路（Flick Rust/Oboe/UAC2） | `docs/superpowers/specs/2026-12-05-lite-audiolink-design.md` |
| 迁移验收与测试状态 | `docs/flutter-migration/acceptance/feature-parity-20261121.md` |
| Flutter 移动端设计 | `docs/RHINE-MOBILE-DESIGN.md` |
