# 将应用的 QML 扫描限定在 Qt 源码目录，避免遍历部署包和 Node 依赖。 资源、平台依赖和打包钩子由根目录配置完成后再统一结束目标初始化。
qt_add_executable(RhineMusicDatabase MANUAL_FINALIZATION ${RHINE_APP_SOURCES})
include("${CMAKE_SOURCE_DIR}/cmake/CrashDiagnostics.cmake")
target_sources(RhineMusicDatabase PRIVATE src/Gamepad.cpp src/Gamepad.h)
set_target_properties(RhineMusicDatabase PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}")
set_source_files_properties(qml/Main.qml PROPERTIES QT_RESOURCE_ALIAS Main.qml)
set_source_files_properties(qml/Onboarding.qml PROPERTIES QT_RESOURCE_ALIAS Onboarding.qml)
set_source_files_properties(qml/OnboardingTokens.qml PROPERTIES QT_RESOURCE_ALIAS OnboardingTokens.qml)
set_source_files_properties(qml/OnboardingIcon.qml PROPERTIES QT_RESOURCE_ALIAS OnboardingIcon.qml)
set_source_files_properties(qml/OnboardingHeader.qml PROPERTIES QT_RESOURCE_ALIAS OnboardingHeader.qml)
set_source_files_properties(qml/OnboardingBadge.qml PROPERTIES QT_RESOURCE_ALIAS OnboardingBadge.qml)
set_source_files_properties(qml/OnboardingInfoCard.qml PROPERTIES QT_RESOURCE_ALIAS OnboardingInfoCard.qml)
set_source_files_properties(qml/OnboardingOptionCard.qml PROPERTIES QT_RESOURCE_ALIAS OnboardingOptionCard.qml)
set_source_files_properties(qml/OnboardingButton.qml PROPERTIES QT_RESOURCE_ALIAS OnboardingButton.qml)
set_source_files_properties(qml/OnboardingHeroVisual.qml PROPERTIES QT_RESOURCE_ALIAS OnboardingHeroVisual.qml)
set_source_files_properties(qml/PlaylistImportPage.qml PROPERTIES QT_RESOURCE_ALIAS PlaylistImportPage.qml)
set_source_files_properties(qml/Overlay.qml PROPERTIES QT_RESOURCE_ALIAS Overlay.qml)
set_source_files_properties(qml/ResultListInput.qml PROPERTIES QT_RESOURCE_ALIAS ResultListInput.qml)
set_source_files_properties(qml/TouchInput.qml PROPERTIES QT_RESOURCE_ALIAS TouchInput.qml)
set_source_files_properties(qml/LocalMusicDialogs.qml PROPERTIES QT_RESOURCE_ALIAS LocalMusicDialogs.qml)
set_source_files_properties(qml/PerformancePanel.qml PROPERTIES QT_RESOURCE_ALIAS PerformancePanel.qml)
set_source_files_properties(qml/WindowChrome.qml PROPERTIES QT_RESOURCE_ALIAS WindowChrome.qml)
set_source_files_properties(qml/Scene3D.qml PROPERTIES QT_RESOURCE_ALIAS Scene3D.qml)
set_source_files_properties(qml/MvWindow.qml PROPERTIES QT_RESOURCE_ALIAS MvWindow.qml)
set(RHINE_REHEARSAL_QML)
if(RHINE_ENABLE_REHEARSAL)
    foreach(component IN ITEMS Rehearsal RehearsalStage RehearsalTimeline RehearsalTrackList)
        set_source_files_properties(qml/${component}.qml PROPERTIES QT_RESOURCE_ALIAS ${component}.qml)
        list(APPEND RHINE_REHEARSAL_QML qml/${component}.qml)
    endforeach()
endif()
set_source_files_properties(qml/MvWallpaper.qml PROPERTIES QT_RESOURCE_ALIAS MvWallpaper.qml)
set_source_files_properties(qml/MvDesktopControls.qml PROPERTIES QT_RESOURCE_ALIAS MvDesktopControls.qml)
if(NOT RHINE_DISTRIBUTION STREQUAL "appstore")
    set(desktopVideoQml qml/MvWindow.qml qml/MvWallpaper.qml qml/MvDesktopControls.qml)
endif()
qt_add_qml_module(
    RhineMusicDatabase
    URI
    RhineMusic
    VERSION
    1.0
    OUTPUT_DIRECTORY
    "${CMAKE_BINARY_DIR}/RhineMusic"
    QML_FILES
    qml/Main.qml
    ${desktopVideoQml}
    qml/Overlay.qml
    ${RHINE_REHEARSAL_QML}
    qml/TouchInput.qml
    qml/ResultListInput.qml
    qml/LocalMusicDialogs.qml
    qml/PerformancePanel.qml
    qml/WindowChrome.qml
    qml/Scene3D.qml
    qml/Onboarding.qml
    qml/OnboardingTokens.qml
    qml/OnboardingIcon.qml
    qml/OnboardingHeader.qml
    qml/OnboardingBadge.qml
    qml/OnboardingInfoCard.qml
    qml/OnboardingOptionCard.qml
    qml/OnboardingButton.qml
    qml/OnboardingHeroVisual.qml
    qml/PlaylistImportPage.qml)

# Linux 桌面使用系统共享 Qt，运行时按 qt.conf 加载 QML 插件。Qt 6.12 会从
# 根 CMake 目标扫描整个仓库，连 third_party/qt 的上游测试 QML 也一并读入，
# 既拖慢配置又会被无效测试文件打断；共享库构建不需要这份隐式导入清单。
if(CMAKE_SYSTEM_NAME STREQUAL "Linux" AND NOT ANDROID AND NOT OHOS)
    set_target_properties(RhineMusicDatabase PROPERTIES QT_QML_MODULE_NO_IMPORT_SCAN TRUE)
endif()

# Qt Creator 的普通构建也交付完整应用，不能依赖运行目录里的 output/resources。
option(RHINE_PACKAGE_APP "Package resources and Qt libraries after a macOS CMake build" ON)
if(APPLE
   AND NOT IOS
   AND RHINE_PACKAGE_APP)
    find_program(RHINE_NPM_EXECUTABLE NAMES npm REQUIRED)
    get_filename_component(RHINE_QT_KIT "${Qt6_DIR}/../../.." ABSOLUTE)
    # 脚本、字体和场景数据改变时重新链接，确保 POST_BUILD 重新生成部署资源。
    file(
        GLOB_RECURSE
        RHINE_RESOURCE_INPUTS
        CONFIGURE_DEPENDS
        "${CMAKE_SOURCE_DIR}/Resources/*"
        "${CMAKE_SOURCE_DIR}/MusicBridge/client/*"
        "${CMAKE_SOURCE_DIR}/MusicBridge/cantonese-data/*"
        "${CMAKE_SOURCE_DIR}/Assets/*"
        "${CMAKE_SOURCE_DIR}/scripts/*")
    list(APPEND RHINE_RESOURCE_INPUTS "${CMAKE_SOURCE_DIR}/package.json"
         "${CMAKE_SOURCE_DIR}/MusicBridge/worker.cjs"
         "${CMAKE_SOURCE_DIR}/MusicBridge/lyrics-furigana.cjs"
         "${CMAKE_SOURCE_DIR}/MusicBridge/lyrics-cantonese.cjs"
         "${CMAKE_SOURCE_DIR}/MusicBridge/cantonese-dictionary.cjs"
         "${CMAKE_SOURCE_DIR}/MusicBridge/package-lock.json")
    set_property(
        TARGET RhineMusicDatabase
        APPEND
        PROPERTY LINK_DEPENDS ${RHINE_RESOURCE_INPUTS})
    add_custom_command(
        TARGET RhineMusicDatabase
        POST_BUILD
        COMMAND "${RHINE_NPM_EXECUTABLE}" run package:cmake -- "$<TARGET_BUNDLE_DIR:RhineMusicDatabase>"
                "${RHINE_QT_KIT}" "$<CONFIG>"
        WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}"
        COMMENT "Packaging standalone music panel resources and Qt runtime"
        VERBATIM)
endif()
