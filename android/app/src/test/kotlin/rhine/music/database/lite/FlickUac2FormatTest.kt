package rhine.music.database.lite

import org.junit.Assert.assertEquals
import org.junit.Test

class FlickUac2FormatTest {
    @Test
    fun nativeDsd64UsesOneCarrierFactorBeforeDartAddsTheDsdFactor() {
        assertEquals(352_800, uac2NativeDsdCarrierRate(88_200, 4))
        assertEquals(352_800, uac2NativeDsdCarrierRate(352_800, 1))
    }

    @Test
    fun nativeDsdCarrierClampsInvalidSubslotSizes() {
        assertEquals(352_800, uac2NativeDsdCarrierRate(352_800, 0))
        assertEquals(1_411_200, uac2NativeDsdCarrierRate(352_800, 8))
    }

    @Test
    fun soundExRequiresAtLeast48Khz24BitStereoPcmDacOutput() {
        assertEquals(true, soundExDacOutputSupported(48_000, 24, 2))
        assertEquals(true, soundExDacOutputSupported(96_000, 24, 2))
        assertEquals(true, soundExDacOutputSupported(192_000, 32, 2))
        assertEquals(false, soundExDacOutputSupported(44_100, 32, 2))
        assertEquals(false, soundExDacOutputSupported(96_000, 16, 2))
        assertEquals(false, soundExDacOutputSupported(96_000, 24, 6))
        assertEquals(false, soundExDacOutputSupported(96_000, 24, 2, isDop = true))
        assertEquals(false, soundExDacOutputSupported(96_000, 24, 2, isNativeDsd = true))
    }
}
