#pragma once
#include <QString>

namespace AppIdentity {
QString currentVersion();
QString commitTitle();

// 系统标识由 CMake 唯一配置，应用包、缓存与凭据使用同一命名空间。
inline constexpr const char *Id = RHINE_APPLICATION_ID;
#ifdef RHINE_APP_STORE
inline constexpr const char *Organization = "EchoMusicDatabase";
inline constexpr const char *DisplayName = "Echo Music Database";
inline constexpr const char *PlayerPreference = "echo.music.database.activate-player";
#else
inline constexpr const char *Organization = "RhineMusicDatabase";
inline constexpr const char *DisplayName = "RHINE MUSIC DATABASE";
inline constexpr const char *PlayerPreference = "rhine.music.database.activate-player";
#endif

}
