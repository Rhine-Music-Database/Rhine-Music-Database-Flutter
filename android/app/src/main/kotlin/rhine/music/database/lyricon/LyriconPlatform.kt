package rhine.music.database.lyricon

import android.os.Build

/** Device eligibility only; the presence of HyperLyric cannot be inferred from Build. */
internal object LyriconPlatform {
    fun isSupported(
        sdk: Int = Build.VERSION.SDK_INT,
        manufacturer: String? = Build.MANUFACTURER,
        brand: String? = Build.BRAND,
    ): Boolean = sdk >= Build.VERSION_CODES.TIRAMISU && (isXiaomi(manufacturer) || isXiaomi(brand))

    private fun isXiaomi(value: String?): Boolean = when (value?.trim()?.lowercase()) {
        "xiaomi", "redmi", "poco" -> true
        else -> false
    }
}
