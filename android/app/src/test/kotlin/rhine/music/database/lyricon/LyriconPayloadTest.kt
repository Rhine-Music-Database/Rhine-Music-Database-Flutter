package rhine.music.database.lyricon

import io.github.proify.lyricon.core.wire.wireJson
import io.github.proify.lyricon.lyric.model.Song
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LyriconPayloadTest {
    @Test
    fun metadataAndDurationSurviveAnUntimedSong() {
        val song = checkNotNull(LyriconPayload.song(metadata(emptyList<Any>())))
        assertEquals("track", song.id)
        assertEquals("Title", song.name)
        assertEquals("Artist", song.artist)
        assertEquals(123_456L, song.duration)
        assertNull(song.lyrics)
        assertNull(LyriconPayload.song(metadata(emptyList<Any>()) + ("durationMs" to 1.5)))
        assertEquals(LyriconPlayback(false, 0L), LyriconPayload.playback(mapOf(
            "playing" to false, "positionMs" to -13L,
        )))
    }

    @Test
    fun validLineMapsTranslationAndWordTimingAndInvalidRowsAreDropped() {
        val line = timed(10, 30, "中文") + mapOf(
            "translation" to "Chinese",
            "words" to listOf(timed(10, 17, "中"), timed(20, 30, "文")),
        )
        val song = checkNotNull(LyriconPayload.song(metadata(listOf(
            timed(-1, 9, "invalid"), timed(90, 90, "invalid"), line,
        ))))
        val lyric = checkNotNull(song.lyrics).single()
        assertEquals(10L, lyric.begin)
        assertEquals(30L, lyric.end)
        assertEquals("Chinese", lyric.translation)
        assertEquals(listOf("中", "文"), lyric.words?.map { it.text })
        assertEquals(listOf(10L, 20L), lyric.words?.map { it.begin })
        assertEquals("中文", song.normalize().lyrics?.single()?.text)
    }

    @Test
    fun boundsPayloadAndFallsBackToWholeLineForInvalidOrPartialWordTiming() {
        val overLimit = "x".repeat(513)
        val manyWords = List(97) { timed(it, it + 1, "x") }
        val badWords = timed(0, 97, "retained text") + ("words" to manyWords)
        val partialWords = timed(1, 99, "also retained") + ("words" to listOf(timed(1, 15, "also")))
        val rows = listOf(timed(0, 3, overLimit), badWords, partialWords) + List(500) {
            timed(it + 2, it + 3, "a".repeat(512))
        }
        val song = checkNotNull(LyriconPayload.song(metadata(rows)))
        val lines = checkNotNull(song.lyrics)
        assertEquals("retained text", lines.first().text)
        assertNull(lines.first().words)
        assertEquals("also retained", lines[1].text)
        assertNull(lines[1].words)
        assertTrue(lines.size <= LyriconPayload.MAX_LINES)
        assertTrue(lines.sumOf { it.text.orEmpty().length } <= LyriconPayload.MAX_LYRIC_CHARS)
    }

    @Test
    fun metadataTruncationDoesNotSplitPairsMarksOrJoinedEmoji() {
        val prefix = "a".repeat(511)
        val args = metadata(emptyList<Any>()) + mapOf(
            "id" to prefix + "😀", "title" to prefix + "e\u0301", "artist" to "b".repeat(510) + "👩‍🎤",
        )
        val song = checkNotNull(LyriconPayload.song(args))
        assertEquals(prefix, song.id)
        assertEquals(prefix, song.name)
        assertEquals("b".repeat(510), song.artist)
        val dirty = "\uFEFFa\uD800b\uDC00\r\nc\u0000\t\u2028\u009F\uFFFE\uFFFF"
        val clean = checkNotNull(LyriconPayload.song(args + mapOf(
            "id" to dirty, "title" to "x".repeat(510) + "😀", "artist" to "x".repeat(1_000_000),
        )))
        assertEquals("a�b� c  ��", clean.id)
        assertEquals("x".repeat(510) + "😀", clean.name)
        assertEquals("x".repeat(512), clean.artist)

        // Extended grapheme boundaries: ZWJ family, skin-tone modifier, regional-indicator flags,
        // and combining mark positioned directly at index 512.
        val family = "a".repeat(506) + "👨\u200D👩\u200D👧\u200D👦"
        val skinTone = "a".repeat(510) + "👍🏽"
        val splitFlag = "a".repeat(509) + "🇨🇳"
        val exactFlag = "a".repeat(508) + "🇨🇳🇺🇸"
        val combiningAtBoundary = "a".repeat(512) + "\u0301"
        val extended = checkNotNull(LyriconPayload.song(metadata(emptyList<Any>()) + mapOf(
            "id" to family,
            "title" to skinTone,
            "artist" to splitFlag,
        )))
        assertEquals("a".repeat(506), extended.id)
        assertEquals("a".repeat(510), extended.name)
        assertEquals("a".repeat(509), extended.artist)

        val flagAndMark = checkNotNull(LyriconPayload.song(metadata(emptyList<Any>()) + mapOf(
            "id" to exactFlag,
            "title" to combiningAtBoundary,
            "artist" to "a".repeat(511) + "e\u0301",
        )))
        assertEquals("a".repeat(508) + "🇨🇳", flagAndMark.id)
        assertEquals("a".repeat(511), flagAndMark.name)
        assertEquals("a".repeat(511), flagAndMark.artist)
    }

    @Test
    fun rejectsUnexpectedTransportTypesChangedCollectionsAndNonIntegralClocks() {
        val bad = object { override fun toString(): String = error("must not stringify a transport object") }
        val input = metadata(emptyList<Any>())
        val playback = mapOf("playing" to true, "positionMs" to 0L)
        for (value in listOf(null, true, "42", 1.0, Float.NaN, Double.POSITIVE_INFINITY, bad, byteArrayOf(1))) {
            assertNull(LyriconDocument.fromChannel(input + ("durationMs" to value)))
            assertNull(LyriconPayload.song(input + ("durationMs" to value)))
            assertNull(LyriconPayload.playback(playback + ("positionMs" to value)))
        }
        val broken = object : Map<String, Any> by input {
            override fun get(key: String): Any? = throw ClassCastException()
        }
        val changed = object : AbstractList<Any>() {
            override val size = Int.MAX_VALUE
            override fun get(index: Int): Any = throw IndexOutOfBoundsException()
        }
        for (value in listOf(null, bad, 1, emptyList<Any>(), broken)) {
            assertNull(LyriconDocument.fromChannel(value))
            assertNull(LyriconPayload.song(value))
            assertNull(LyriconPayload.playback(value))
        }
        assertNull(LyriconPayload.song(metadata(changed)))
        assertNull(LyriconPayload.playback(playback + ("playing" to 1)))
        assertNull(LyriconDocument.fromChannel(input + ("id" to null)))
        assertNull(LyriconDocument.fromChannel(input + ("document" to mapOf("text" to "raw"))))
        val cycle = mutableListOf<Any>()
        cycle.add(cycle)
        val rows = listOf(bad, cycle, timed(0, 5, "not using toString") + ("text" to bad))
        assertNull(checkNotNull(LyriconPayload.song(metadata(rows))).lyrics)
    }

    @Test
    fun collectionGrowthCannotBypassPerLineWordLimit() {
        // A list can advertise a small size while its iterator yields extra tokens.
        val growing = object : AbstractList<Map<String, Any>>() {
            override val size = 1
            override fun get(index: Int) = timed(0, 1, "a")
            override fun iterator() = List(97) { timed(it, it + 1, "a") }.iterator()
        }
        val row = timed(0, 97, "a".repeat(97)) + ("words" to growing)
        val line = checkNotNull(LyriconPayload.song(metadata(listOf(row)))?.lyrics).single()
        assertNull(line.words)
        assertEquals("a".repeat(97), line.text)
    }

    @Test
    fun clampsLongClocksAndRejectsOutOfRangeSpans() {
        for ((value, expected) in listOf(Long.MIN_VALUE to 0L, Long.MAX_VALUE to 2_147_483_647L)) {
            val sample = LyriconPayload.playback(mapOf("playing" to true, "positionMs" to value))
            assertEquals(LyriconPlayback(true, expected), sample)
        }
        val rows = listOf(
            timed(0, 1, "clip") + ("endMs" to Long.MAX_VALUE),
            timed(0, 1, "drop") + ("beginMs" to Long.MIN_VALUE), timed(6, 7, "past duration"),
        )
        val song = checkNotNull(LyriconPayload.song(metadata(rows) + ("durationMs" to 5)))
        assertEquals(5L, song.lyrics?.single()?.end)
    }

    @Test
    fun wordLimitsAreAtomicAndAsciiRebuildPreservesText() {
        val rows = listOf(
            timed(0, 3, "abc") + ("words" to listOf(timed(0, 1, "a"), timed(1, 3, "bc"))),
            timed(3, 4, "y".repeat(129)) + ("words" to listOf(timed(3, 4, "y".repeat(129)))),
            timed(4, 100, "z".repeat(96)) + ("words" to List(96) { timed(4 + it, 5 + it, "z") }),
            timed(100, 197, "z".repeat(97)) + ("words" to List(97) { timed(100 + it, 101 + it, "z") }),
            timed(200, 201, "w".repeat(128)) + ("words" to listOf(timed(200, 201, "w".repeat(128)))),
            timed(202, 205, "bad") + ("words" to listOf(timed(202, 206, "bad"))),
        )
        val song = checkNotNull(LyriconPayload.song(metadata(rows)))
        assertEquals(listOf(2, null, 96, null, 1, null), song.lyrics?.map { it.words?.size })
        val normalized = checkNotNull(song.normalize().lyrics)
        assertEquals("abc", normalized.first().words?.single()?.text)
        assertEquals(song.lyrics?.map { it.text }, normalized.map { it.text })
    }

    @Test
    fun maximumLineWordAndTextBudgetsSurviveSdkWireRoundTrip() {
        // 384 lines, 1024 valid words. Quotes exercise JSON expansion, CJK
        // exercises UTF-8. Words after the first 256 rows must not pass the budget.
        val rows = List(LyriconPayload.MAX_LINES) { i ->
            val begin = 2_000_000_000 + i * 1000
            val count = if (i < 256) 4 else 1
            val tokens = List(count) { j -> timed(begin + j, begin + j + 1, "中") }
            timed(begin, begin + 1000, "中".repeat(count)) + mapOf(
                "translation" to "\"".repeat(if (i < 256) 58 else 59), "words" to tokens,
            )
        }
        val song = checkNotNull(LyriconPayload.song(metadata(rows) + ("durationMs" to Long.MAX_VALUE)))
        val lines = checkNotNull(song.lyrics)
        assertEquals(384, lines.size)
        assertEquals(1024, lines.sumOf { it.words.orEmpty().size })
        assertNull(lines.last().words)
        assertEquals(24_576, lines.sumOf { line ->
            line.text.orEmpty().length + line.translation.orEmpty().length +
                line.words.orEmpty().sumOf { it.text.orEmpty().length }
        })
        val normalized = song.normalize()
        val json = wireJson.encodeToString(Song.serializer(), normalized)
        assertTrue(json.toByteArray().size < 256 * 1024)
        assertTrue(json.length * 2 < 512 * 1024)
        assertEquals(normalized, wireJson.decodeFromString(Song.serializer(), json))
    }

    @Test
    fun overBudgetWordsAndTranslationsDoNotTruncateARow() {
        val full = List(23) { timed(it, it + 1, "x".repeat(512)) + ("translation" to "t".repeat(512)) }
        val tail = listOf(
            timed(30, 31, "a".repeat(512)) + ("translation" to "t".repeat(510)),
            timed(31, 32, "xy") + mapOf("translation" to "no", "words" to listOf(timed(31, 32, "xy"))),
            timed(32, 33, "z"),
        )
        val lines = checkNotNull(LyriconPayload.song(metadata(full + tail))?.lyrics)
        assertEquals(25, lines.size)
        assertEquals("xy", lines.last().text)
        assertNull(lines.last().translation)
        assertNull(lines.last().words)
    }

    private fun metadata(lines: List<*>) = mapOf(
        "id" to "track", "title" to "Title", "artist" to "Artist", "durationMs" to 123_456L, "lines" to lines,
    )

    private fun timed(begin: Int, end: Int, text: String): Map<String, Any> =
        mapOf("beginMs" to begin.toLong(), "endMs" to end, "text" to text)
}
