package rhine.music.database.lyricon

import io.github.proify.lyricon.lyric.model.LyricWord
import io.github.proify.lyricon.lyric.model.RichLyricLine
import io.github.proify.lyricon.lyric.model.Song

internal data class LyriconPlayback(val playing: Boolean, val positionMs: Long)

internal object LyriconPayload {
    // Central 0.1.85 forwards normalized lyrics to subscribers as uncompressed JSON
    // over Binder, so bounding only the compressed provider-side payload is not enough.
    internal const val MAX_LINES = 384
    private const val MAX_WORDS_PER_LINE = 96
    internal const val MAX_WORDS = 1_024
    internal const val MAX_LYRIC_CHARS = 24_576
    private const val MAX_METADATA_CHARS = 512
    private const val MAX_LINE_CHARS = 512
    private const val MAX_WORD_CHARS = 128

    // Match the maximum playback clock used by Lite. Keep all arithmetic in Long.
    internal const val MAX_MILLIS = 2_147_483_647L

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

    fun playback(args: Any?): LyriconPlayback? = readPayload {
        val input = args as? Map<*, *> ?: return null
        val playing = input["playing"] as? Boolean ?: return null
        val position = millis(input["positionMs"]) ?: return null
        LyriconPlayback(playing, position.coerceIn(0L, MAX_MILLIS))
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

    // Bound the work even for huge strings. Avoid cutting through a surrogate pair,
    // a combining sequence or a ZWJ emoji at the metadata boundary.
    private fun metadata(text: String): String {
        var end = minOf(text.length, MAX_METADATA_CHARS)
        if (end < text.length) {
            if (text[end - 1].isHighSurrogate() && text[end].isLowSurrogate()) end--
            while (end > 0) {
                val next = text.codePointAt(end)
                val previous = text.codePointBefore(end)
                val mark = when (Character.getType(next)) {
                    Character.NON_SPACING_MARK.toInt(), Character.COMBINING_SPACING_MARK.toInt(),
                    Character.ENCLOSING_MARK.toInt() -> true
                    else -> false
                }
                if (!mark && next !in 0x1F3FB..0x1F3FF && next != 0x200D && previous != 0x200D) break
                end -= Character.charCount(previous)
            }
        }
        return clean(text.substring(0, end), metadata = true)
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
