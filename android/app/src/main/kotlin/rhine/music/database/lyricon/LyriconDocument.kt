package rhine.music.database.lyricon

import io.github.proify.lyricon.lyric.model.Song
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlin.math.roundToLong

/** Maps Qt’s v1 document onto the same unshifted playback clock as Flutter. */
internal object LyriconDocument {
    private const val MAX_DOCUMENT_CHARS = 512 * 1024
    private const val MAX_SOURCE_LINES = 5000
    private const val MAX_SOURCE_WORDS_PER_LINE = 96
    private const val UNKNOWN_DURATION_HOLD_MS = 4000.0

    fun song(id: String, title: String, artist: String, durationMs: Long, document: String?): Song {
        val duration = durationMs.coerceAtLeast(0L)
        val lines = document?.takeIf { it.length <= MAX_DOCUMENT_CHARS }?.let { text ->
            val json = try {
                Json.parseToJsonElement(text) as? JsonObject
            } catch (_: IllegalArgumentException) {
                null
            }
            json?.let { timeline(it, duration) }
        }.orEmpty()
        return checkNotNull(LyriconPayload.song(mapOf(
            "id" to id, "title" to title, "artist" to artist, "durationMs" to duration, "lines" to lines,
        )))
    }

    private data class Row(val start: Double, val end: Double?, val text: String, val source: JsonObject)

    private fun timeline(document: JsonObject, duration: Long): List<Map<String, Any?>> {
        val version = document["version"] as? JsonPrimitive ?: return emptyList()
        if (version.isString || version.intOrNull != 1) return emptyList()
        val timing = document.string("timing")
        if (timing != "line" && timing != "word") return emptyList()
        val offset = document.number("offsetMs") ?: 0.0
        val source = rows(document["lines"], MAX_SOURCE_LINES)
        val result = ArrayList<Map<String, Any?>>(minOf(source.size, LyriconPayload.MAX_LINES))
        val max = if (duration > 0L) duration else Long.MAX_VALUE
        for ((i, row) in source.withIndex()) {
            if (result.size == LyriconPayload.MAX_LINES) break
            val boundary = source.getOrNull(i + 1)?.start ?: if (duration > 0L) {
                duration.toDouble() + offset
            } else {
                row.start + UNKNOWN_DURATION_HOLD_MS
            }
            val begin = clock(row.start - offset, max)
            val end = clock(minOf(row.end ?: boundary, boundary) - offset, max)
            if (end <= begin || row.text.isBlank()) continue
            val words = if (timing == "word") mappedWords(row, offset, begin, end) else null
            result += mapOf(
                "beginMs" to begin, "endMs" to end, "text" to row.text,
                "translation" to row.source.string("translation"), "words" to words,
            )
        }
        return result
    }

    private fun mappedWords(row: Row, offset: Double, begin: Long, end: Long): List<Map<String, Any?>>? {
        val source = row.source["words"] as? JsonArray ?: return null
        if (source.size > MAX_SOURCE_WORDS_PER_LINE) return null
        val words = rows(source, MAX_SOURCE_WORDS_PER_LINE)
        return words.mapIndexedNotNull { i, word ->
            val start = clock(word.start - offset, end).coerceAtLeast(begin)
            val stop = word.end ?: words.getOrNull(i + 1)?.start ?: (end.toDouble() + offset)
            val finish = clock(stop - offset, end).coerceAtLeast(begin)
            if (finish <= start || word.text.isEmpty()) null else mapOf(
                "beginMs" to start, "endMs" to finish, "text" to word.text,
            )
        }
    }

    private fun rows(source: JsonElement?, max: Int): List<Row> {
        val input = source as? JsonArray ?: return emptyList()
        val byStart = HashMap<Double, Row>()
        for (i in 0 until minOf(max, input.size)) {
            val item = input[i] as? JsonObject ?: continue
            val start = item.number("startMs") ?: continue
            val text = item.string("text") ?: continue
            byStart[start] = Row(start, item.number("endMs")?.takeIf { it > start }, text, item)
        }
        return byStart.values.sortedBy { it.start }
    }

    private fun clock(time: Double, max: Long): Long = time.coerceIn(0.0, max.toDouble()).roundToLong()

    private fun JsonObject.string(key: String): String? =
        (get(key) as? JsonPrimitive)?.takeIf { it.isString }?.content

    private fun JsonObject.number(key: String): Double? =
        (get(key) as? JsonPrimitive)?.takeUnless { it.isString }?.doubleOrNull?.takeIf { it.isFinite() }
}
