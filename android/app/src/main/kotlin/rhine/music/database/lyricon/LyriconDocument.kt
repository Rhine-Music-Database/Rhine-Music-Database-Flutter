package rhine.music.database.lyricon

import io.github.proify.lyricon.lyric.model.Song
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlin.math.roundToLong

/** Shared v1 timeline conversion for both Flutter MethodChannel and Qt JNI. */
internal object LyriconDocument {
    private const val MAX_DOCUMENT_CHARS = 512 * 1024
    private const val MAX_SOURCE_LINES = 5000
    private const val MAX_SOURCE_WORDS_PER_LINE = 96
    private const val UNKNOWN_DURATION_HOLD_MS = 4000.0

    // V1 goes five containers deep (root, lines, line, words, word). Bound work
    // *before* building the JsonElement tree, including unrelated/unknown fields.
    private const val MAX_DEPTH = 8
    private const val MAX_CONTAINERS = 24 * 1024 // A compact timed row already needs >20 chars.
    private const val MAX_TOKENS = 128 * 1024
    private val numberToken = Regex("-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?")

    // Reject an invalid channel envelope. A missing or invalid *document* is
    // different: publish metadata alone so an old song's lyrics cannot linger.
    fun fromChannel(args: Any?): Song? = LyriconPayload.readPayload {
        val input = args as? Map<*, *> ?: return null
        val id = input["id"] as? String ?: return null
        val title = input["title"] as? String ?: return null
        val artist = input["artist"] as? String ?: return null
        val duration = LyriconPayload.millis(input["durationMs"]) ?: return null
        val document = input["document"]
        if (document != null && document !is String) return null
        song(id, title, artist, duration, document)
    }

    fun song(id: String, title: String, artist: String, durationMs: Long, document: String?): Song {
        val duration = durationMs.coerceIn(0L, LyriconPayload.MAX_MILLIS)
        val lines = document?.takeIf { it.length <= MAX_DOCUMENT_CHARS }?.let { text ->
            LyriconPayload.readPayload {
                parse(text.removePrefix("\uFEFF"))?.let { timeline(it, duration) }
            }
        }.orEmpty()
        return LyriconPayload.buildSong(id, title, artist, duration, lines)
    }

    // parseToJsonElement can accept non-JSON literals (including JVM number forms)
    // and overwrite duplicate keys. Check tokens, never interpret quoted contents.
    // Delimiter pairing, escapes and the JSON grammar remain the parser's job.
    private fun parse(text: String): JsonObject? {
        var i = 0
        var depth = 0
        var containers = 0
        var tokens = 0
        var keys = 0
        while (i < text.length) {
            when (text[i++]) {
                ' ', '\t', '\n', '\r', ',' -> continue
                ':' -> {
                    keys++
                    continue
                }
                '}', ']' -> {
                    if (--depth < 0) return null
                    continue
                }
                '{', '[' -> if (++depth > MAX_DEPTH || ++containers > MAX_CONTAINERS) return null
                '"' -> while (i < text.length) {
                    when (text[i++]) {
                        '"' -> break
                        '\\' -> i++
                        in '\u0000'..'\u001F' -> return null
                    }
                }
                else -> {
                    val start = i - 1
                    while (i < text.length && text[i] !in "{}[],:\" \t\r\n") i++
                    if (i - start > 64) return null
                    val token = text.substring(start, i)
                    when (token) {
                        "null", "true", "false" -> Unit
                        else -> if (!numberToken.matches(token)) return null
                    }
                }
            }
            if (++tokens > MAX_TOKENS) return null
        }
        if (depth != 0) return null
        val obj = Json.parseToJsonElement(text) as? JsonObject ?: return null
        return obj.takeIf { memberCount(it) == keys }
    }

    private fun memberCount(node: JsonElement): Int = when (node) {
        is JsonObject -> node.size + node.values.sumOf { memberCount(it) }
        is JsonArray -> node.sumOf { memberCount(it) }
        else -> 0
    }

    private data class Row(val start: Double, val end: Double?, val text: String, val source: JsonObject)

    private fun timeline(document: JsonObject, duration: Long): List<Map<String, Any?>> {
        val version = document["version"] as? JsonPrimitive ?: return emptyList()
        if (version.isString || version.intOrNull != 1) return emptyList()
        val timing = document.string("timing")
        if (timing != "line" && timing != "word") return emptyList()
        val offset = if ("offsetMs" in document) {
            document.number("offsetMs") ?: return emptyList()
        } else 0.0
        val input = document["lines"] as? JsonArray ?: return emptyList()
        if (input.size > MAX_SOURCE_LINES) return emptyList()
        val source = rows(input)
        val result = ArrayList<Map<String, Any?>>(minOf(source.size, LyriconPayload.MAX_LINES))
        val max = if (duration > 0L) duration else LyriconPayload.MAX_MILLIS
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
        val words = rows(source)
        // No partial word groups, even if the remaining words happen to match.
        if (words.size != source.size) return null
        return words.mapIndexed { i, word ->
            val start = clock(word.start - offset, end).coerceAtLeast(begin)
            val stop = word.end ?: words.getOrNull(i + 1)?.start ?: (end.toDouble() + offset)
            val finish = clock(stop - offset, end).coerceAtLeast(begin)
            if (finish <= start || word.text.isEmpty()) return null
            mapOf(
                "beginMs" to start, "endMs" to finish, "text" to word.text,
            )
        }
    }

    private fun rows(input: JsonArray): List<Row> {
        val byStart = HashMap<Double, Row>()
        for (item in input) {
            if (item !is JsonObject) continue
            val start = item.number("startMs")?.takeIf { it >= 0.0 } ?: continue
            val text = item.string("text") ?: continue
            // V1 LRC rows can explicitly carry a null end. Other malformed ends
            // must not silently turn into an unbounded hold.
            val end = when (item["endMs"]) {
                null, JsonNull -> null
                else -> item.number("endMs")?.takeIf { it > start } ?: continue
            }
            // Both players choose the last row at the same start (including -0).
            // Blank rows still provide a boundary for the preceding line.
            byStart[if (start == 0.0) 0.0 else start] = Row(start, end, text, item)
        }
        return byStart.values.sortedBy { it.start }
    }

    private fun clock(time: Double, max: Long): Long = time.coerceIn(0.0, max.toDouble()).roundToLong()

    private fun JsonObject.string(key: String): String? =
        (get(key) as? JsonPrimitive)?.takeIf { it.isString }?.content

    private fun JsonObject.number(key: String): Double? =
        (get(key) as? JsonPrimitive)?.takeUnless { it.isString }?.doubleOrNull
            ?.takeIf { kotlin.math.abs(it) <= LyriconPayload.MAX_MILLIS }
}
