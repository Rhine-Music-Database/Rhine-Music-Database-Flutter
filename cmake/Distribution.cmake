include_guard(GLOBAL)

# 渠道决定允许的组合。正式版本号、优化等级、预装插件清单各自独立。
set(RHINE_DISTRIBUTION "community" CACHE STRING "Distribution profile")
set(RHINE_PROFILES community appstore)
set_property(CACHE RHINE_DISTRIBUTION PROPERTY STRINGS ${RHINE_PROFILES})
if(NOT RHINE_DISTRIBUTION IN_LIST RHINE_PROFILES)
    message(FATAL_ERROR "Unsupported RHINE_DISTRIBUTION: '${RHINE_DISTRIBUTION}'")
endif()

# 使用目标系统，避免把在 Mac 上交叉编译的 iOS 当成 macOS。
set(RHINE_PLATFORM "${CMAKE_SYSTEM_NAME}")
if(RHINE_PLATFORM STREQUAL "Darwin")
    set(RHINE_PLATFORM macOS)
endif()
set(RHINE_SCENE_POST_PROCESS OFF)
set(RHINE_WARP_PROBE OFF)
set(RHINE_MAC_MENU_BAR OFF)
include("${CMAKE_CURRENT_LIST_DIR}/platforms/${RHINE_PLATFORM}.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/distributions/${RHINE_DISTRIBUTION}.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/Features.cmake")

# 打包只消费当前构建目录的有效值，不从环境或 CMakeCache 二次推断。
file(GENERATE OUTPUT "${CMAKE_BINARY_DIR}/rhine-distribution.json"
     CONTENT "{
    \"profile\": \"${RHINE_DISTRIBUTION}\",
    \"updater\": $<IF:$<BOOL:${RHINE_ENABLE_UPDATER}>,true,false>,
    \"sentry\": $<IF:$<BOOL:${RHINE_ENABLE_SENTRY}>,true,false>
}
")
message(STATUS "Rhine ${RHINE_PLATFORM}/${RHINE_DISTRIBUTION}: FidelityFX=${RHINE_ENABLE_FIDELITYFX}, updater=${RHINE_ENABLE_UPDATER}, sentry=${RHINE_ENABLE_SENTRY}")
