# iPhone 和 iPad 共用商店渠道。Mac App Store 需要单独处理沙盒与播放服务。
if(NOT RHINE_PLATFORM STREQUAL "iOS")
    message(FATAL_ERROR "appstore requires iOS or iPadOS")
endif()
set(RHINE_CHANNEL_FEATURES DSP SQL_CACHE)
