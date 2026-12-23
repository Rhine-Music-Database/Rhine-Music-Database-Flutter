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

    fun song(args: Any?): Song? {
        val input = args as? Map<*, *> ?: return null
        val id = input["id"] as? String ?: return null
        val title = input["title"] as? String ?: return null
        val artist = input["artist"] as? String ?: return null
        val duration = millis(input["durationMs"]) ?: return null
        val source = input["lines"] as? List<*> ?: return null
        val lines = ArrayList<RichLyricLine>(minOf(source.size, MAX_LINES))
        var remainingChars = MAX_LYRIC_CHARS
        var remainingWords = MAX_WORDS
        for (i in 0 until minOf(source.size, MAX_LINES)) {
            val line = source[i] as? Map<*, *> ?: continue
            val begin = millis(line["beginMs"]) ?: continue
            val end = millis(line["endMs"]) ?: continue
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
            id = safePrefix(id, MAX_METADATA_CHARS),
            name = safePrefix(title, MAX_METADATA_CHARS),
            artist = safePrefix(artist, MAX_METADATA_CHARS),
            duration = duration.coerceAtLeast(0L),
            lyrics = lines.takeIf { it.isNotEmpty() },
        )
    }

    fun playback(args: Any?): LyriconPlayback? {
        val input = args as? Map<*, *> ?: return null
        val playing = input["playing"] as? Boolean ?: return null
        val position = millis(input["positionMs"]) ?: return null
        return LyriconPlayback(playing, position.coerceAtLeast(0L))
    }

    private fun millis(value: Any?): Long? = when (value) {
        is Int -> value.toLong()
        is Long -> value
        else -> null
    }

    private fun boundedText(value: Any?, max: Int): String? =
        (value as? String)?.takeIf { it.length <= max && it.isNotEmpty() }

    private fun safePrefix(text: String, max: Int): String = when {
        text.length <= max -> text
        text[max - 1].isHighSurrogate() -> text.substring(0, max - 1)
        else -> text.substring(0, max)
    }

    private fun words(
        value: Any?,
        lineBegin: Long,
        lineEnd: Long,
        remainingWords: Int,
        remainingChars: Int,
    ): List<LyricWord>? {
        val source = value as? List<*> ?: return null
        if (source.isEmpty() || source.size > minOf(MAX_WORDS_PER_LINE, remainingWords)) return null
        var chars = remainingChars
        var lastBegin = lineBegin
        val words = ArrayList<LyricWord>(source.size)
        for (entry in source) {
            // Partial word lists cause the SDK to rebuild and lose the line text.
            // Keep the whole timed line, without words, if any word cannot be sent.
            val word = entry as? Map<*, *> ?: return null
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
