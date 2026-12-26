#pragma once
#include <QString>

// HarmonyOS 把随包资源装在 HAP 的资源目录，Qt 内嵌 qrc 在进程内可读；
// Node 运行时与 QFontDatabase 需要真实路径，所以要解包到应用私有目录。
//
// 返回值是解包后的资源根目录（含 slots.json 的那一层），失败时为空字符串。
// 同一进程内只解包一次，后续调用直接返回缓存结果。
QString ohosResourceRoot();

// 解包目标目录（应用私有目录下的 resources），供日志与诊断使用。
QString ohosResourceTarget();
