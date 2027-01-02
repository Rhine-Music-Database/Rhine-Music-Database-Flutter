package rhine.music.database.lyricon

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import rhine.music.database.RhineMode

class LyriconHostTest {
    @Test
    fun onlyAnActiveLiteSessionOnASupportedDeviceCanPublish() {
        assertFalse(LyriconHost.isSupported(RhineMode.FULL, deviceSupported = true))
        assertFalse(LyriconHost.isSupported(null, deviceSupported = true))
        assertFalse(LyriconHost.isSupported(RhineMode.LITE, deviceSupported = false))
        assertTrue(LyriconHost.isSupported(RhineMode.LITE, deviceSupported = true))
    }

    @Test
    fun noStaticLyriconBridgeRemainsForQt() {
        for (type in listOf(LyriconHost::class.java, LyriconPlatform::class.java)) {
            assertFalse(type.methods.any {
                java.lang.reflect.Modifier.isStatic(it.modifiers) && !it.isSynthetic
            })
        }
    }

    @Test
    fun missingContextRejectsProviderWithoutLookingUpPackages() {
        assertFalse(LyriconHost.refreshEnvironment(null))
        assertFalse(LyriconHost.hasReceiver())
        assertEquals(0L, LyriconHost.attach(null))
        assertFalse(LyriconHost.setEnabled(1L, true))
    }

    @Test
    fun rejectsNegativeSequencesBeforePublisherLookup() {
        assertFalse(LyriconHost.submitTrack(0L, -1L, "id", "title", "artist", 1_000L, null, 0.0))
        assertFalse(LyriconHost.clearTrack(0L, -1L))
        assertFalse(LyriconHost.submitPlayback(0L, -1L, true, 0L))
    }

    @Test
    fun rejectsNonFiniteOffsetsInsteadOfNormalizingThem() {
        assertFalse(LyriconHost.submitTrack(0L, 1L, "id", "title", "artist", 1_000L, null, Double.NaN))
        assertFalse(LyriconHost.submitTrack(0L, 1L, "id", "title", "artist", 1_000L, null, Double.POSITIVE_INFINITY))
        assertFalse(LyriconHost.submitTrack(0L, 1L, "id", "title", "artist", 1_000L, null, Double.NEGATIVE_INFINITY))
    }
}
