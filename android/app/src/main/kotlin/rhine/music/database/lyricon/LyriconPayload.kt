package rhine.music.database.lyricon

import io.github.proify.lyricon.lyric.model.LyricWord
import io.github.proify.lyricon.lyric.model.RichLyricLine
import io.github.proify.lyricon.lyric.model.Song
import java.text.BreakIterator
import java.util.Locale

internal data class LyriconPlayback(val playing: Boolean, val positionMs: Long)

internal data class LyriconTrackInput(
    val id: String,
    val title: String,
    val artist: String,
    val durationMs: Long,
    val document: String?,
    val offsetMs: Double = 0.0,
)

internal object LyriconPayload {
    // Central 0.1.85 forwards normalized lyrics to subscribers as uncompressed JSON
    // over Binder, so bounding only the compressed provider-side payload is not enough.
    internal const val MAX_LINES = 384
    private const val MAX_WORDS_PER_LINE = 96
    internal const val MAX_WORDS = 1_024
    internal const val MAX_LYRIC_CHARS = 24_576
    internal const val MAX_DOCUMENT_CHARS = 512 * 1024
    private const val MAX_INPUT_METADATA_CHARS = 2_048
    private const val MAX_METADATA_CHARS = 512
    private const val METADATA_CLUSTER_WINDOW = 256
    private const val MAX_LINE_CHARS = 512
    private const val MAX_WORD_CHARS = 128

    // Match the maximum playback clock used by Lite. Keep all arithmetic in Long.
    internal const val MAX_MILLIS = 2_147_483_647L

    // Bound untrusted ingress before it enters Desired. The worker still performs
    // complete JSON and lyric validation; this prevents callers from pinning an
    // arbitrarily large document between updates.
    fun LyriconTrackInput.bounded(): LyriconTrackInput = copy(
        id = id.take(MAX_INPUT_METADATA_CHARS),
        title = title.take(MAX_INPUT_METADATA_CHARS),
        artist = artist.take(MAX_INPUT_METADATA_CHARS),
        document = document?.takeIf { it.length <= MAX_DOCUMENT_CHARS },
    )

    // A platform payload may be a raw map with incompatible keys, or a collection
    // that changes during validation. Never pass a partially-built result to the SDK.
    inline fun <T> readPayload(read: () -> T?): T? = try {
        read()
    } catch (_: RuntimeException) {
        null
    }

    fun song(args: Any?): Song? = readPayload {
        val input = args as? Map<*, *> ?: return null
        val id = input["id"] as? String ?: return null
        val title = input["title"] as? String ?: return null
        val artist = input["artist"] as? String ?: return null
        val duration = millis(input["durationMs"]) ?: return null
        val source = input["lines"] as? List<*> ?: return null
        buildSong(id, title, artist, duration, source)
    }

    fun buildSong(id: String, title: String, artist: String, durationMs: Long, source: List<*>): Song {
        val duration = durationMs.coerceIn(0L, MAX_MILLIS)
        val limit = if (duration > 0) duration else MAX_MILLIS
        val count = source.size.coerceIn(0, MAX_LINES)
        val lines = ArrayList<RichLyricLine>(count)
        var remainingChars = MAX_LYRIC_CHARS
        var remainingWords = MAX_WORDS
        for (i in 0 until count) {
            val line = source[i] as? Map<*, *> ?: continue
            val begin = millis(line["beginMs"]) ?: continue
            val end = millis(line["endMs"])?.coerceAtMost(limit) ?: continue
            if (begin < 0 || end <= begin) continue
            val text = boundedText(line["text"], minOf(MAX_LINE_CHARS, remainingChars)) ?: continue
            if (text.isBlank()) continue
            remainingChars -= text.length
            val translation = boundedText(line["translation"], minOf(MAX_LINE_CHARS, remainingChars))
                ?.takeUnless(String::isBlank)
            remainingChars -= translation?.length ?: 0
            val words = words(line["words"], begin, end, remainingWords, remainingChars)
                // 0.1.85 central rebuilds a line by concatenating normalized words.
                ?.takeIf { tokens -> tokens.joinToString("") { it.text.orEmpty() } == text }
            if (words != null) {
                remainingWords -= words.size
                remainingChars -= words.sumOf { it.text?.length ?: 0 }
            }
            lines += RichLyricLine(
                begin = begin, end = end, text = text, words = words, translation = translation,
            )
            if (remainingChars == 0) break
        }
        lines.sortBy { it.begin }
        return Song(
            id = metadata(id),
            name = metadata(title),
            artist = metadata(artist),
            duration = duration,
            lyrics = lines.takeIf { it.isNotEmpty() },
        )
    }

    fun playback(args: Any?): LyriconPlayback? = playbackWithSeq(args)?.first

    fun playbackWithSeq(args: Any?): Pair<LyriconPlayback, Long>? = readPayload {
        val input = args as? Map<*, *> ?: return null
        val playing = input["playing"] as? Boolean ?: return null
        val position = millis(input["positionMs"]) ?: return null
        val seq = seq(input["seq"]) ?: return null
        LyriconPlayback(playing, position.coerceIn(0L, MAX_MILLIS)) to seq
    }

    fun seq(value: Any?): Long? = when (value) {
        null -> 0L
        is Int -> value.toLong().takeIf { it >= 0L }
        is Long -> value.takeIf { it >= 0L }
        else -> null
    }

    fun millis(value: Any?): Long? = when (value) {
        is Int -> value.toLong()
        is Long -> value
        else -> null
    }

    private fun boundedText(value: Any?, max: Int): String? =
        (value as? String)?.takeIf { it.length in 1..max }?.let { clean(it) }?.takeIf { it.isNotEmpty() }

    // The caller has already decoded the bytes. Don't guess an encoding, trim word
    // separators, normalize combining marks, or parse LRC/JSON embedded in the text.
    private fun clean(text: String, metadata: Boolean = false): String = buildString(text.length) {
        var i = 0
        while (i < text.length) {
            val c = text[i++]
            when {
                c == '\r' || c == '\n' || c == '\u0085' || c == '\u2028' || c == '\u2029' -> {
                    if (c == '\r' && text.getOrNull(i) == '\n') i++
                    append(if (metadata) ' ' else '\n')
                }
                c == '\t' -> append(' ')
                c == '\uFEFF' || c.isISOControl() -> Unit
                c.isHighSurrogate() && text.getOrNull(i)?.isLowSurrogate() == true -> append(c).append(text[i++])
                c.isSurrogate() || c == '\uFFFE' || c == '\uFFFF' -> append('\uFFFD')
                else -> append(c)
            }
        }
    }

    // Bound the work even for huge strings. Truncate strictly on extended grapheme
    // cluster boundaries so surrogate pairs, combining marks, skin-tone modifiers,
    // regional-indicator flags and ZWJ emoji are never split.
    private fun metadata(text: String): String {
        if (text.length <= MAX_METADATA_CHARS) return clean(text, metadata = true)
        val rawWindowEnd = minOf(text.length, MAX_METADATA_CHARS + METADATA_CLUSTER_WINDOW)
        val windowEnd = if (
            rawWindowEnd < text.length &&
            text[rawWindowEnd - 1].isHighSurrogate() &&
            text[rawWindowEnd].isLowSurrogate()
        ) {
            rawWindowEnd - 1
        } else {
            rawWindowEnd
        }
        val window = text.substring(0, windowEnd)
        val iterator = BreakIterator.getCharacterInstance(Locale.ROOT)
        iterator.setText(window)
        var end = if (iterator.isBoundary(MAX_METADATA_CHARS)) {
            MAX_METADATA_CHARS
        } else {
            iterator.preceding(MAX_METADATA_CHARS).coerceAtLeast(0)
        }
        // Defensive guard for host JVMs older than JDK 20 where java.text.BreakIterator
        // may not fully implement UAX #29 ZWJ/emoji/regional-indicator clusters.
        if (end > 0 && end < window.length) {
            if (window[end - 1].isHighSurrogate() && window[end].isLowSurrogate()) end--
            while (end > 0) {
                val next = window.codePointAt(end)
                val previous = window.codePointBefore(end)
                val mark = when (Character.getType(next)) {
                    Character.NON_SPACING_MARK.toInt(),
                    Character.COMBINING_SPACING_MARK.toInt(),
                    Character.ENCLOSING_MARK.toInt(),
                    -> true
                    else -> false
                }
                val modifier = next == 0xFE0E || next == 0xFE0F || next in 0x1F3FB..0x1F3FF ||
                    next in 0xE0020..0xE007F
                val splitFlag = next in 0x1F1E6..0x1F1FF && previous in 0x1F1E6..0x1F1FF &&
                    trailingRegionalIndicators(window, end) % 2 == 1
                if (!mark && !modifier && next != 0x200D && previous != 0x200D && !splitFlag) break
                end -= Character.charCount(previous)
            }
        }
        return clean(window.substring(0, end), metadata = true)
    }

    private fun trailingRegionalIndicators(text: String, end: Int): Int {
        var cursor = end
        var count = 0
        while (cursor > 0) {
            val cp = text.codePointBefore(cursor)
            if (cp !in 0x1F1E6..0x1F1FF) break
            count++
            cursor -= Character.charCount(cp)
        }
        return count
    }

    private fun words(
        value: Any?,
        lineBegin: Long,
        lineEnd: Long,
        remainingWords: Int,
        remainingChars: Int,
    ): List<LyricWord>? {
        val source = value as? List<*> ?: return null
        val count = source.size
        if (count !in 1..minOf(MAX_WORDS_PER_LINE, remainingWords)) return null
        var chars = remainingChars
        var lastBegin = lineBegin
        val words = ArrayList<LyricWord>(count)
        for (i in 0 until count) {
            // Partial word lists cause the SDK to rebuild and lose the line text.
            // Keep the whole timed line, without words, if any word cannot be sent.
            val word = source[i] as? Map<*, *> ?: return null
            val begin = millis(word["beginMs"]) ?: return null
            val end = millis(word["endMs"]) ?: return null
            if (begin < lastBegin || end <= begin || end > lineEnd) return null
            val text = boundedText(word["text"], minOf(MAX_WORD_CHARS, chars)) ?: return null
            chars -= text.length
            words += LyricWord(begin = begin, end = end, text = text)
            lastBegin = begin
        }
        return words
    }
}
