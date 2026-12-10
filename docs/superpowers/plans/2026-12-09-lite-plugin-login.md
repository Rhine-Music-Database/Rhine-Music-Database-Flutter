# 行动模式插件登录修复计划

目标是让行动模式正确展示市场插件声明的登录方式和变体，并在登录成功后保留会话。覆盖网易云音乐、QQ 音乐、酷狗音乐和波点音乐。塞壬唱片与本地音乐通过各自的内置 descriptor 提供能力。

1. 在 descriptor 中投影 `credentials.variants` 和 `credentials.variantPreference`，兼容旧顶层字段。登录入口读取 `capabilities.login` 和声明的登录方式。
2. Android 桥从 worker 响应提取 manifest 的 `credentials.responseSecrets` 声明字段。Dart 网关保存对应的凭据，并在后续请求中按 `credentials.inject` 注入。变体和运行环境变量按 manifest 解析。
3. 行动模式接通变体选择及偏好恢复，把同一变体用于请求与账号身份；切换后重新装载目标变体的会话。
4. 使用无平台特判的测试插件验证凭据往返、退出清理、变体恢复和 UI 回调。运行插件离线回归、契约锁检查和针对性 Flutter 测试。Android 构建使用项目的正式编排命令。
