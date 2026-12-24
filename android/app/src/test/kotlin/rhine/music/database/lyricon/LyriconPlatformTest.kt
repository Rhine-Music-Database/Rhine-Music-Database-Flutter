package rhine.music.database.lyricon

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LyriconPlatformTest {
    @Test
    fun acceptsEitherBuildFieldForAllThreeBrandsStartingAtApi33() {
        for (name in listOf("Xiaomi", " REDMI ", "POCO")) {
            assertTrue(LyriconPlatform.isSupported(33, name, "other"))
            assertTrue(LyriconPlatform.isSupported(36, null, name))
            assertFalse(LyriconPlatform.isSupported(32, name, name))
        }
    }

    @Test
    fun rejectsUnknownDevicesAndPartialMatches() {
        assertFalse(LyriconPlatform.isSupported(36, "Google", "Pixel"))
        assertFalse(LyriconPlatform.isSupported(36, "NotXiaomi", "POCO-like"))
        assertFalse(LyriconPlatform.isSupported(36, null, null))
    }
}
