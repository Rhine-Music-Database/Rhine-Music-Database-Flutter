pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        // 国内直连 google()/gradlePluginPortal() 经常超时或 502：先走阿里云镜像，
        // 镜像缺包时 Gradle 会继续按顺序尝试下面的官方源，不会因为镜像不全而失败。
        maven { url = uri("https://maven.aliyun.com/repository/google") }
        maven { url = uri("https://maven.aliyun.com/repository/public") }
        maven { url = uri("https://maven.aliyun.com/repository/gradle-plugin") }
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    id("com.android.library") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
    id("org.jetbrains.kotlin.plugin.serialization") version "2.4.20" apply false
}

include(":app")
include(":lyricon-api")

// 原样编译固定提交的 media-kit Android library，不复制、不修改其源码。
// 版本目录放在 android/gradle/libs.versions.toml，供该模块未修改的构建脚本使用。
include(":media-kit-core")
project(":media-kit-core").projectDir =
    file("../third_party/media-kit/media-kit-core")
