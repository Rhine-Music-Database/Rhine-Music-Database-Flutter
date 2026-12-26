# HarmonyOS（OHOS）原生装配。
#
# 与 Android 一样，Flutter 负责模式选择和 LiteMode，FullMode 由 Qt 的 QAbility
# 在同一 HAP 内启动。这里只装配 Qt 业务层需要的平台实现、Node 运行时与 qrc
# 资源；HAP 本体仍由 Flutter 工程产出（npm run build:flutter:ohos）。

set(RHINE_OHOS_NODE_ROOT
    ""
    CACHE PATH "OHOS libnode directory containing include/ and lib/libnode.so")
set(RHINE_OHOS_RESOURCES
    "${CMAKE_SOURCE_DIR}/output/ohos-resources"
    CACHE PATH "Prepared HarmonyOS resources")

if(RHINE_OHOS_NODE_ROOT STREQUAL "")
    set(_rhine_ohos_node_default "${CMAKE_SOURCE_DIR}/output/dependencies/node-ohos/x86_64")
    if(OHOS_ARCH STREQUAL "arm64-v8a")
        set(_rhine_ohos_node_default "${CMAKE_SOURCE_DIR}/output/dependencies/node-ohos/arm64-v8a")
    endif()
    set(RHINE_OHOS_NODE_ROOT "${_rhine_ohos_node_default}" CACHE PATH
        "OHOS libnode directory containing include/ and lib/libnode.so" FORCE)
endif()

set(rhineNodeLibrary "${RHINE_OHOS_NODE_ROOT}/lib/libnode.so")
if(NOT EXISTS "${rhineNodeLibrary}")
    message(
        FATAL_ERROR
        "HarmonyOS libnode.so not found: ${rhineNodeLibrary}\n"
        "Run npm run build:node:ohos or pass -DRHINE_OHOS_NODE_ROOT=<prefix>.")
endif()

add_library(RhineNodeOhos SHARED IMPORTED)
set_target_properties(RhineNodeOhos PROPERTIES IMPORTED_LOCATION "${rhineNodeLibrary}")

target_sources(
    RhineCore
    PRIVATE "${CMAKE_SOURCE_DIR}/Qt/src/PlatformOhos.cpp"
            "${CMAKE_SOURCE_DIR}/Qt/src/OhosAssets.cpp"
            "${CMAKE_SOURCE_DIR}/Qt/src/OhosAssets.h"
            "${CMAKE_SOURCE_DIR}/Qt/src/BridgeProcessAndroid.cpp"
            "${CMAKE_SOURCE_DIR}/Qt/src/BridgeProcess.h")
target_link_libraries(RhineCore PRIVATE RhineNodeOhos)
target_link_libraries(RhineCore PRIVATE ohavsession)

if(RHINE_OHOS_NORMAL_RGBA8)
    target_compile_definitions(RhineMusicDatabase PRIVATE RHINE_NORMAL_RGBA8=1)
    target_compile_definitions(RhineCore PRIVATE RHINE_NORMAL_RGBA8=1)
endif()

# Qt 6.12 的 OHOS 多媒体插件提供 OHAudio 输出。
# Qt 自己的 FFmpeg 后端在手机上会携带大量桌面编解码器；OHOS 使用原生插件。
if(EXISTS "${CMAKE_SOURCE_DIR}/output/resources/slots.json")
    set(RHINE_OHOS_RESOURCES "${CMAKE_SOURCE_DIR}/output/resources")
endif()
if(NOT EXISTS "${RHINE_OHOS_RESOURCES}/slots.json")
    message(
        FATAL_ERROR
        "HarmonyOS resources missing: ${RHINE_OHOS_RESOURCES}/slots.json\n"
        "Run npm run build:flutter:ohos (it prepares resources and the bridge bundle).")
endif()

file(
    GLOB_RECURSE
    rhineOhosResourceFiles
    CONFIGURE_DEPENDS
    "${RHINE_OHOS_RESOURCES}/*")
list(LENGTH rhineOhosResourceFiles rhineOhosResourceCount)
message(STATUS "HarmonyOS: embedding ${rhineOhosResourceCount} resource files from ${RHINE_OHOS_RESOURCES}")
qt_add_resources(
    RhineMusicDatabase
    "rhine_ohos_resources"
    PREFIX "/rhine-assets"
    BASE "${RHINE_OHOS_RESOURCES}"
    FILES ${rhineOhosResourceFiles})

math(EXPR RHINE_OHOS_VERSION_CODE
    "${PROJECT_VERSION_MAJOR} * 10000 + ${PROJECT_VERSION_MINOR} * 100 + ${PROJECT_VERSION_PATCH}")

set_target_properties(
    RhineMusicDatabase
    PROPERTIES QT_HARMONYOS_APP_NAME "RHINE MUSIC DATABASE"
               QT_HARMONYOS_APP_BUNDLE_NAME "${RHINE_APPLICATION_ID}"
               QT_HARMONYOS_APP_VERSION_NAME "${PROJECT_VERSION}"
               QT_HARMONYOS_APP_VERSION_CODE ${RHINE_OHOS_VERSION_CODE}
               QT_HARMONYOS_APP_ICON "${CMAKE_SOURCE_DIR}/Assets/icons/icon-256.png"
               QT_HARMONYOS_COMPATIBLE_SDK_VERSION "5.0.5(17)"
               QT_HARMONYOS_TARGET_SDK_VERSION "5.0.5(17)"
               QT_HARMONYOS_COMPILE_SDK_VERSION "6.0(20)"
               QT_HARMONYOS_MODULE_DEVICE_TYPES "phone;tablet"
               QT_HARMONYOS_PACKAGE_SOURCE_DIR "${CMAKE_SOURCE_DIR}/ohos")

set_property(TARGET RhineMusicDatabase APPEND PROPERTY QT_HARMONYOS_EXTRA_LIBS "${rhineNodeLibrary}")

target_sources(
    RhineMusicDatabase
    PRIVATE "${CMAKE_SOURCE_DIR}/Qt/src/OhosWindow.cpp"
            "${CMAKE_SOURCE_DIR}/Qt/src/OhosWindow.h")
