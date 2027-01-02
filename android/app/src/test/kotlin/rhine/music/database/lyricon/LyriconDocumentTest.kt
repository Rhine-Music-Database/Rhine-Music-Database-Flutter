package rhine.music.database.lyricon

import io.github.proify.lyricon.lyric.model.Song
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LyriconDocumentTest {
    @Test
    fun channelAndJniUseTheSameBoundsSortingAndOffsetProjection() {
        val rows = (0..500).reversed().joinToString(",") {
            """{"startMs":${it * 1000},"text":"line$it"}"""
        }
        val doc = """{"version":1,"timing":"line","offsetMs":150,"lines":[$rows]}"""
        val args = mapOf(
            "id" to "track", "title" to "Title", "artist" to "Artist",
            "durationMs" to 501000, "document" to doc,
        )
        val lite = checkNotNull(LyriconDocument.fromChannel(args))
        assertEquals(LyriconDocument.song("track", "Title", "Artist", 501000L, doc), lite)
        val lines = checkNotNull(lite.lyrics)
        assertEquals(LyriconPayload.MAX_LINES, lines.size)
        assertEquals("line0", lines.first().text)
        assertEquals(0L, lines.first().begin)
        assertEquals(850L, lines.first().end)
        assertEquals(382850L, lines.last().begin)
        assertEquals(383850L, lines.last().end)
        assertNull(LyriconDocument.fromChannel(args + ("document" to 1)))
        assertNull(LyriconDocument.fromChannel(args + ("durationMs" to 1.5)))
        assertNull(LyriconDocument.fromChannel(args + ("document" to null))?.lyrics)
    }

    @Test
    fun channelRetainsWordSpansAndUsesShortHoldForUnknownDuration() {
        val doc = """{"version":1,"timing":"word","offsetMs":-300,"lines":[
          {"startMs":1000,"endMs":2400,"text":"alpha beta","words":[
            {"startMs":1000,"endMs":1500,"text":"alpha "},
            {"startMs":1700,"text":"beta"}
          ]},
          {"startMs":3200,"text":"last"}
        ]}"""
        val song = checkNotNull(LyriconDocument.fromChannel(mapOf(
            "id" to "track", "title" to "Title", "artist" to "Artist",
            "durationMs" to 0L, "document" to doc,
        )))
        val lines = checkNotNull(song.lyrics)
        assertEquals(listOf(1300L, 3500L), lines.map { it.begin })
        assertEquals(listOf(2700L, 7500L), lines.map { it.end })
        assertEquals(listOf(1300L, 2000L), lines.first().words?.map { it.begin })
        assertEquals(listOf(1800L, 2700L), lines.first().words?.map { it.end })
    }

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

    @Test
    fun quotedTextIsDataAndNewlinesStayInTheirOwnRow() {
        val literal = """LR [00:12.34] (LRC) {"lines":[{"text":"other"}]} \n " [{{{{{{{{{{"""
        val rows = listOf(
            "one\rtwo" to "one\ntwo", "one\ntwo" to "one\ntwo", "one\r\ntwo" to "one\ntwo",
            "A\u0085B\u2028C\u2029D" to "A\nB\nC\nD",
            "\uFEFF中\u0000文\uFEFF\tÃ©\u001B\u007F\u009F" to "中文 Ã©",
            "👩🏽‍🎤 e\u0301" to "👩🏽‍🎤 e\u0301",
            literal to literal, "null" to "null", "first" to "first", "second" to "second",
        )
        val encoded = rows.mapIndexed { i, (text, _) ->
            """{"startMs":${i * 100},"text":${JsonPrimitive(text)}}"""
        }.joinToString(",")
        val lines = checkNotNull(both("\uFEFF" + document(encoded)).lyrics)
        assertEquals(rows.map { it.second }, lines.map { it.text })
        assertEquals(rows.indices.map { it * 100L }, lines.map { it.begin })
    }

    @Test
    fun escapedAndRawIsolatedSurrogatesAreRepairedAcrossRowsTranslationsAndWords() {
        val doc = document("""
            {"startMs":0,"text":"\uD800a\uDC00\uD83D\uDE00","translation":"\uFEFFb\r\nc\u0000",
             "words":[{"startMs":0,"text":"\uD800a"},{"startMs":100,"text":"\uDC00😀"}]},
            {"startMs":200,"text":"${'\uD800'}x${'\uDC00'}"}
        """)
        val lines = checkNotNull(both(doc).normalize().lyrics)
        assertEquals(listOf("�a�😀", "�x�"), lines.map { it.text })
        assertEquals("b\nc", lines.first().translation)
        assertEquals(listOf("�a", "�😀"), lines.first().words?.map { it.text })
    }

    @Test
    fun invalidRowsDoNotCoerceToStringsAndLastValidDuplicateWins() {
        val doc = document("""
            {"startMs":0,"text":"old"}, {"startMs":-0.0,"text":"winner","endMs":null},
            {"startMs":0,"text":null}, {"startMs":1,"text":true}, {"startMs":2,"text":65},
            {"startMs":3,"text":{"text":"json"}}, {"startMs":4,"text":["nested"]}, null, 1, "row", [],
            {"startMs":"5","text":"bad"}, {"startMs":-1,"text":"bad"}, {"startMs":1e309,"text":"bad"},
            {"startMs":6,"text":"bad","endMs":5}, {"startMs":7,"endMs":"99","text":"bad"},
            {"startMs":20,"text":""}, {"startMs":25,"text":"\u0000\uFEFF\u001B"},
            {"startMs":40,"text":"other","translation":null},
            {"startMs":40,"text":"last","translation":{"extra":1}}
        """)
        val lines = checkNotNull(both(doc).lyrics)
        assertEquals(listOf("winner", "last"), lines.map { it.text })
        assertEquals(listOf(0L, 40L), lines.map { it.begin })
        assertEquals(20L, lines.first().end)
        assertNull(lines.last().translation)
    }

    @Test
    fun corruptedOrIncompleteWordGroupsFallBackToTheWholeLine() {
        val valid = """{"startMs":100,"text":"line"}"""
        for (bad in listOf("null", "[]", "{}", "false",
            """{"startMs":0,"text":null}""", """{"startMs":0,"text":""}""",
            """{"startMs":100,"text":"overwritten"}""", """{"startMs":0,"endMs":0,"text":"x"}""",
        )) {
            val doc = document("""{"startMs":0,"text":"line","words":[$bad,$valid]}""")
            val line = checkNotNull(both(doc).lyrics).single()
            assertEquals("line", line.text)
            assertNull(line.words)
        }
    }

    @Test
    fun rejectsMalformedDocumentsWithoutDroppingSongMetadata() {
        val good = document("""{"startMs":10,"text":"okay"}""")
        val deep = "[".repeat(50_000) + "0" + "]".repeat(50_000)
        val malformed = listOf(
            "null", "false", "123", "[1,2]", JsonPrimitive(good).toString(), good.dropLast(1), good + "{}",
            good.replace("okay", "raw\nnewline"), good.replace("okay", "raw\u0000nul"),
            good.replace("okay", "bad\\u00xy"), good.replace("okay", "bad\\q"),
            good.replace("10", "0x1.0p1"), good.replace("10", "01"), good.replace("10", "9".repeat(100_000)),
            good.replace("10", "0,\"startMs\":10"), good.replace("10", "0,\"st\\u0061rtMs\":10"),
            good.replace("10", "10,\"extra\":$deep"),
            good.replace("10", "10,\"extra\":[" + "{},".repeat(26_000) + "0]"),
            good.replace("10", "10,\"extra\":[" + "0,".repeat(132_000) + "0]"),
            good.replace("10", "10,\"extra\":NaN"),
            good.replace("\"word\"", "{}"), good.replace("1,", "\"1\","),
            document("null,".repeat(5000) + """{"startMs":0,"text":"extra"}"""),
            good.padEnd(524_289),
        ) + listOf("null", "[]", "{}", "false", "\"1\"", "NaN", "Infinity", "1e9999", "-1e30").map {
            good.replace("\"lines\"", "\"offsetMs\":$it,\"lines\"")
        }
        malformed.forEachIndexed { i, value ->
            val song = both(value)
            assertEquals("track", song.id)
            assertEquals("Title", song.name)
            assertEquals("Artist", song.artist)
            assertNull("sample $i", song.lyrics)
        }
        assertEquals("okay", both(good.padEnd(524_288)).lyrics?.single()?.text)
    }

    @Test
    fun extremeTimesCannotOverflowTheClock() {
        val doc = document("""{"startMs":2147483640,"text":"near max"}""")
        for (duration in listOf(Long.MIN_VALUE, 0L, Long.MAX_VALUE)) {
            val song = both(doc, duration)
            assertEquals(if (duration > 0) 2_147_483_647L else 0L, song.duration)
            assertEquals(2_147_483_647L, song.lyrics?.single()?.end)
        }
        val larger = document("""{"startMs":1e200,"text":"huge"}""")
        assertNull(both(larger, Long.MAX_VALUE).lyrics)
    }

    @Test
    fun extraOffsetAndSeqEnvelopeValidateIdenticallyForChannelAndJni() {
        val doc = """{"version":1,"timing":"line","offsetMs":150,"lines":[
          {"startMs":1000,"text":"first"},
          {"startMs":2000,"text":"second"}
        ]}"""
        val args = mapOf(
            "seq" to 7,
            "id" to "track",
            "title" to "Title",
            "artist" to "Artist",
            "durationMs" to 5000,
            "offsetMs" to 350.0,
            "document" to doc,
        )
        val (input, seq) = checkNotNull(LyriconDocument.trackInputFromChannel(args))
        assertEquals(7L, seq)
        assertEquals(350.0, input.offsetMs, 0.0)
        val fromChannel = checkNotNull(LyriconDocument.fromChannel(args))
        val fromJni = LyriconDocument.song("track", "Title", "Artist", 5000L, doc, 350.0)
        assertEquals(fromJni, fromChannel)
        assertEquals(listOf(500L, 1500L), fromChannel.lyrics?.map { it.begin })
        assertNull(LyriconDocument.trackInputFromChannel(args + ("offsetMs" to Double.NaN)))
        assertNull(LyriconDocument.trackInputFromChannel(args + ("offsetMs" to Double.POSITIVE_INFINITY)))
        assertNull(LyriconDocument.trackInputFromChannel(args + ("offsetMs" to Double.NEGATIVE_INFINITY)))
        assertNull(LyriconDocument.trackInputFromChannel(args + ("offsetMs" to Float.NaN)))
        assertNull(LyriconDocument.trackInputFromChannel(args + ("offsetMs" to Float.POSITIVE_INFINITY)))
        assertNull(LyriconDocument.trackInputFromChannel(args + ("offsetMs" to Float.NEGATIVE_INFINITY)))
        assertNull(LyriconDocument.trackInputFromChannel(args + ("offsetMs" to "100")))
        assertNull(LyriconDocument.trackInputFromChannel(args + ("seq" to -1)))
        val overflowDoc = doc.replace("150", "2147483647")
        assertNull(LyriconDocument.song("track", "Title", "Artist", 5000L, overflowDoc, 1.0).lyrics)

        val oversized = args + mapOf(
            "id" to "i".repeat(4_096),
            "title" to "t".repeat(4_096),
            "artist" to "a".repeat(4_096),
            "document" to "x".repeat(LyriconPayload.MAX_DOCUMENT_CHARS + 1),
        )
        val (bounded, _) = checkNotNull(LyriconDocument.trackInputFromChannel(oversized))
        assertEquals(2_048, bounded.id.length)
        assertEquals(2_048, bounded.title.length)
        assertEquals(2_048, bounded.artist.length)
        assertNull(bounded.document)
        assertNull(LyriconDocument.fromChannel(oversized)?.lyrics)
    }

    private fun document(rows: String) = """{"version":1,"timing":"word","lines":[$rows]}"""

    private fun both(document: String, duration: Long = 2000L): Song {
        val full = LyriconDocument.song("track", "Title", "Artist", duration, document)
        val lite = LyriconDocument.fromChannel(mapOf(
            "id" to "track", "title" to "Title", "artist" to "Artist",
            "durationMs" to duration, "document" to document,
        ))
        assertEquals(full, lite)
        return full
    }
}
