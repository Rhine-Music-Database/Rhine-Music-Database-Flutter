package rhine.music.database.lyricon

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

    private fun metadata(lines: List<*>) = mapOf(
        "id" to "track", "title" to "Title", "artist" to "Artist", "durationMs" to 123_456L, "lines" to lines,
    )

    private fun timed(begin: Int, end: Int, text: String): Map<String, Any> =
        mapOf("beginMs" to begin.toLong(), "endMs" to end, "text" to text)
}
