package rhine.music.database.lyricon

import android.content.Context

/** JNI entry points for Full mode. The C++ host retains its own ownership token. */
object QtLyriconBridge {
    @JvmStatic
    fun attach(context: Context): Long = LyriconHost.attach(context)

    @JvmStatic
    fun detach(owner: Long) = LyriconHost.publisher.detach(owner)

    @JvmStatic
    fun setEnabled(owner: Long, enabled: Boolean) = LyriconHost.publisher.setEnabled(owner, enabled)

    @JvmStatic
    fun setSong(owner: Long, id: String, title: String, artist: String, durationMs: Long, document: String?) {
        if (!LyriconHost.publisher.isEnabledOwner(owner)) return
        LyriconHost.publisher.setSong(owner, LyriconDocument.song(id, title, artist, durationMs, document))
    }

    @JvmStatic
    fun clearSong(owner: Long) = LyriconHost.publisher.setSong(owner, null)

    @JvmStatic
    fun setPlayback(owner: Long, playing: Boolean, positionMs: Long) =
        LyriconHost.publisher.setPlayback(owner, LyriconPlayback(playing, positionMs.coerceAtLeast(0L)))
}
