plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.serialization")
    id("kotlin-parcelize")
}

// Only compile the provider and its two dependencies. The upstream build also
// configures a demo app, API docs, Maven publishing and signing, none needed here.
val sdk = rootProject.file("../third_party/lyricon-api")
val sources = listOf("model", "contract").map { sdk.resolve("$it/src/main/kotlin") }
check(sources.all { it.isDirectory } && sdk.resolve("provider/src/main/kotlin").isDirectory) {
    "Lyricon SDK missing. Run git submodule update --init --depth 1 third_party/lyricon-api"
}

val generated = layout.buildDirectory.dir("generated").get().asFile
val patchedProvider = generated.resolve("lyricon-provider")
val prepareLyriconSources = tasks.register<Exec>("prepareLyriconSources") {
    commandLine("node", rootProject.file("../scripts/lyricon-patches.cjs"), generated)
    outputs.dir(patchedProvider)
    // The Git index and submodule HEAD are not ordinary Gradle source inputs.
    outputs.upToDateWhen { false }
}
tasks.named("preBuild") { dependsOn(prepareLyriconSources) }

android {
    namespace = "io.github.proify.lyricon.provider"
    compileSdk = 37
    defaultConfig {
        minSdk = 28
    }
    buildFeatures {
        aidl = true
    }
    sourceSets.getByName("main") {
        manifest.srcFile(sdk.resolve("provider/src/main/AndroidManifest.xml"))
        java.srcDirs(sources)
        java.srcDir(patchedProvider.resolve("provider/src/main/kotlin"))
        aidl.srcDir(sdk.resolve("contract/src/main/aidl"))
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    api("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")
    // Match androidx.datastore's coroutines version (1.9.0) already on :app runtimeClasspath.
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    // Use the same Core KTX catalog entry as :media-kit-core.
    implementation(libs.androidx.core.ktx)
    // Match androidx.preference's appcompat version (1.1.0) already pulled by :shared_preferences_android,
    // avoiding an atomic-group bump to appcompat 1.8.0 / savedstate 1.4.0.
    implementation("androidx.appcompat:appcompat-resources:1.1.0")
    testImplementation(libs.junit)
}
