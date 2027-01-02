package rhine.music.database.lyricon

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LyriconPlatformTest {
    @Test
    fun rejectsUnsupportedDevicesWithoutPackageQueries() {
        assertFalse(LyriconPlatform.hasReceiver(false) { error("unexpected lookup") })
    }

    @Test
    fun acceptsEitherEnabledReceiverButNeitherMissingNorDisabledOnes() {
        val queried = mutableListOf<String>()
        assertTrue(LyriconPlatform.hasReceiver(true) {
            queried.add(it)
            it == "com.lidesheng.hyperlyric"
        })
        assertEquals(listOf("com.lidesheng.hyperlyric"), queried)
        assertTrue(LyriconPlatform.hasReceiver(true) { it == "io.github.proify.lyricon" })
        assertFalse(LyriconPlatform.hasReceiver(true) { false })
    }

    @Test
    fun packageVisibilityErrorsAreIsolatedPerReceiverAndFailClosed() {
        assertTrue(LyriconPlatform.hasReceiver(true) {
            if (it == "com.lidesheng.hyperlyric") throw SecurityException()
            it == "io.github.proify.lyricon"
        })
        assertFalse(LyriconPlatform.hasReceiver(true) { throw SecurityException() })
    }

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
