#pragma once

// 用字符串字面量拼接静态 HUD 标签，避免把另一渠道的显示文案编入应用。
#ifdef RHINE_APP_STORE
#define RHINE_HUD_BRAND "ECHO"
#define RHINE_SHORT_NAME "Echo"
#define RHINE_LOG_SUBSYSTEM "echo.music.database"
#define RHINE_TERMINAL_LABEL "音频终端"
#define RHINE_TERMINAL_CODE "EC–004"
#define RHINE_PRODUCT_NAME "Echo Music Database"
#define RHINE_PRIMARY_FONT "HarmonyOS Sans SC"
#define RHINE_REPORT_PREFIX "echo-performance-"
#define RHINE_DIAGNOSTICS_FOLDER "/Echo Diagnostics"
#else
#define RHINE_HUD_BRAND "RHINE LAB"
#define RHINE_SHORT_NAME "Rhine"
#define RHINE_LOG_SUBSYSTEM "com.rhine.music"
#define RHINE_TERMINAL_LABEL "莱茵生命 / 音频终端"
#define RHINE_TERMINAL_CODE "RL–004"
#define RHINE_PRODUCT_NAME "RHINE MUSIC DATABASE"
#define RHINE_PRIMARY_FONT "Rhine MiSans"
#define RHINE_REPORT_PREFIX "rhine-performance-"
#define RHINE_DIAGNOSTICS_FOLDER "/RHINE Diagnostics"
#endif
