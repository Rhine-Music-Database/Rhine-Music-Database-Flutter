package rhine.music.database.lyricon

import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build

/** Package presence is not proof that a SystemUI module or its lyric source is active. */
internal object LyriconPlatform {
    fun isSupported(
        sdk: Int = Build.VERSION.SDK_INT,
        manufacturer: String? = Build.MANUFACTURER,
        brand: String? = Build.BRAND,
    ): Boolean = sdk >= Build.VERSION_CODES.TIRAMISU && (isXiaomi(manufacturer) || isXiaomi(brand))

    private val receivers = listOf("com.lidesheng.hyperlyric", "io.github.proify.lyricon")

    // Run off the UI / playback threads. HyperLyric can host its own Central.
    @Suppress("DEPRECATION") // Keep the package lookup safe down to the app minSdk (28).
    fun hasReceiver(context: Context): Boolean = hasReceiver(isSupported()) { name ->
        val info = context.packageManager.getApplicationInfo(name, 0)
        info.enabled && (info.flags and ApplicationInfo.FLAG_SUSPENDED) == 0
    }

    internal fun hasReceiver(supported: Boolean, isEnabled: (String) -> Boolean): Boolean =
        supported && receivers.any { name ->
            try {
                isEnabled(name)
            } catch (_: PackageManager.NameNotFoundException) {
                false
            } catch (_: RuntimeException) {
                // Restricted profiles, package visibility or a temporarily unavailable PM.
                false
            }
        }

    private fun isXiaomi(value: String?): Boolean = when (value?.trim()?.lowercase()) {
        "xiaomi", "redmi", "poco" -> true
        else -> false
    }
}
