package rhine.music.database.lyricon

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LyriconDocumentTest {
    @Test
    fun qtRichTimingsUseUnshiftedPositionAndPreserveTranslation() {
        val song = LyriconDocument.song("track", "Title", "Artist", 1850L, """
            {"version":1,"timing":"word","offsetMs":150,"lines":[
              {"startMs":100,"endMs":850,"text":"中文","translation":"Chinese","words":[
                {"startMs":100,"endMs":500,"text":"中"},
                {"startMs":500,"endMs":850,"text":"文"}
              ]},
              {"startMs":1250,"text":"Second line"}
            ]}
        """.trimIndent())
        val lines = checkNotNull(song.lyrics)
        assertEquals(listOf(0L, 1100L), lines.map { it.begin })
        assertEquals(listOf(700L, 1850L), lines.map { it.end })
        assertEquals("Chinese", lines[0].translation)
        assertEquals(listOf(0L, 350L), lines[0].words?.map { it.begin })
        assertEquals(listOf(350L, 700L), lines[0].words?.map { it.end })
    }

    @Test
    fun untimedUnknownMalformedAndOversizeDocumentsPreserveMetadataOnly() {
        val docs = listOf(
            null, "{oops", "[]", "x".repeat(524_289),
            """{"version":2,"timing":"line","lines":[{"startMs":10,"text":"unknown"}]}""",
            """{"version":1,"timing":"none","lines":[{"startMs":0,"text":"plain text"}]}""",
        )
        for (doc in docs) {
            val song = LyriconDocument.song("track", "Title", "Artist", 2000L, doc)
            assertEquals("track", song.id)
            assertEquals("Title", song.name)
            assertEquals("Artist", song.artist)
            assertEquals(2000L, song.duration)
            assertNull(song.lyrics)
        }
    }
}
