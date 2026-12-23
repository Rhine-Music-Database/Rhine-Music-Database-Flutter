package rhine.music.database.lyricon

import io.github.proify.lyricon.lyric.model.Song
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.Executor

class LyriconPublisherTest {
    @Test
    fun disabledByDefaultAndNeitherConnectNorClearReplaysPlaybackWithoutSong() {
        val h = Harness()
        val owner = h.attach()
        h.publisher.setSong(owner, song("ignored"))
        h.publisher.setPlayback(owner, LyriconPlayback(true, 250))
        h.drain()
        assertTrue(h.events.isEmpty())

        h.publisher.setEnabled(owner, true)
        h.drain()
        h.ready()
        h.publisher.setPlayback(owner, LyriconPlayback(true, 250))
        h.drain()
        assertEquals(listOf("register"), h.events)

        h.publisher.setSong(owner, song("a"))
        h.publisher.setPlayback(owner, LyriconPlayback(true, 250))
        h.drain()
        assertEquals(listOf("register", "song:a", "position:250", "playing:true"), h.events)

        h.events.clear()
        h.publisher.setSong(owner, null)
        h.publisher.setPlayback(owner, LyriconPlayback(true, 500))
        h.drain()
        h.ready()
        assertTrue(h.events.first() == "playing:false")
        assertTrue(h.events.drop(1).isNotEmpty())
        assertTrue(h.events.drop(1).all { it == "song:null" })
    }

    @Test
    fun queuesOneDrainAndReplaysLatestSongAndPlaybackAfterRemoteLoss() {
        val h = Harness()
        val owner = h.attach()
        h.publisher.setEnabled(owner, true)
        h.publisher.setSong(owner, song("a"))
        repeat(1_000) { h.publisher.setPlayback(owner, LyriconPlayback(true, it.toLong())) }
        assertEquals(1, h.worker.pending.size)
        h.drain()
        h.ready()
        assertEquals(listOf("register", "song:a", "position:999", "playing:true"), h.events)

        h.events.clear()
        h.callback.single()(LyriconConnection.REMOTE_LOST)
        h.drain()
        h.publisher.setSong(owner, song("b"))
        h.publisher.setPlayback(owner, LyriconPlayback(false, 1500))
        h.drain()
        assertEquals(listOf("registerAfterRemoteLoss"), h.events)
        h.ready()
        assertEquals(listOf(
            "registerAfterRemoteLoss", "song:b", "position:1000", "playing:false", "seek:1000",
        ), h.events)
    }

    @Test
    fun metadataUpdateWithSameIdReanchorsClockButNewSongDoesNotInheritPosition() {
        val h = Harness()
        val owner = h.attach()
        h.publisher.setEnabled(owner, true)
        h.drain()
        h.ready()
        h.publisher.setSong(owner, song("a"))
        h.publisher.setPlayback(owner, LyriconPlayback(true, 800L))
        h.drain()

        h.events.clear()
        h.publisher.setSong(owner, song("a", title = "updated", duration = 500L))
        h.drain()
        h.publisher.setSong(owner, song("b"))
        h.drain()
        assertEquals(listOf("song:a", "position:500", "playing:true", "song:b"), h.events)
    }

    @Test
    fun ownerHandoffClosesOldSinkAndIgnoresOldDetachCallsAndCallbacks() {
        val h = Harness()
        val oldOwner = h.attach()
        h.publisher.setEnabled(oldOwner, true)
        h.drain()
        h.ready()
        h.publisher.setSong(oldOwner, song("old"))
        h.publisher.setPlayback(oldOwner, LyriconPlayback(true, 100L))
        h.drain()
        h.events.clear()

        val newOwner = h.attach()
        h.publisher.setEnabled(newOwner, true)
        h.publisher.setSong(newOwner, song("new"))
        h.publisher.detach(oldOwner)
        h.publisher.setEnabled(oldOwner, false)
        h.publisher.setSong(oldOwner, song("ignored"))
        h.ready(0)
        assertEquals(listOf("playing:false", "song:null", "close", "register"), h.events)
        h.ready(1)
        assertEquals("song:new", h.events.last())

        h.publisher.setEnabled(newOwner, false)
        h.drain()
        assertEquals(listOf("song:null", "close"), h.events.takeLast(2))
        val size = h.events.size
        h.ready(1)
        assertEquals(size, h.events.size)
    }

    @Test
    fun queuedClearPrecedesNewSongEvenWhenItArrivesWhileStoppingOldSong() {
        val h = Harness()
        val owner = h.attach()
        h.publisher.setEnabled(owner, true)
        h.drain()
        h.ready()
        h.publisher.setSong(owner, song("old"))
        h.publisher.setPlayback(owner, LyriconPlayback(true, 100L))
        h.drain()
        h.events.clear()

        h.onPaused = {
            h.publisher.setSong(owner, song("new"))
            h.publisher.setPlayback(owner, LyriconPlayback(true, 3L))
        }
        h.publisher.setSong(owner, null)
        h.drain()
        assertEquals(listOf("playing:false", "song:null", "song:new", "position:3", "playing:true"), h.events)
    }

    @Test
    fun rejectedSongDoesNotPublishPlaybackAndCanRecoverOnReconnect() {
        val h = Harness()
        val owner = h.attach()
        h.publisher.setEnabled(owner, true)
        h.drain()
        h.ready()
        h.rejectSong = true
        h.publisher.setSong(owner, song("a"))
        h.publisher.setPlayback(owner, LyriconPlayback(true, 200L))
        h.drain()
        h.publisher.setPlayback(owner, LyriconPlayback(true, 300L))
        h.drain()
        assertEquals(listOf("register", "song:a"), h.events)

        h.rejectSong = false
        h.ready()
        assertEquals(listOf("song:a", "position:300", "playing:true"), h.events.takeLast(3))
    }

    private fun song(id: String, title: String = id, duration: Long = 1000L) =
        Song(id = id, name = title, duration = duration)

    private class QueueWorker : Executor {
        val pending = ArrayDeque<Runnable>()
        override fun execute(command: Runnable) { pending.addLast(command) }
    }

    private class Harness {
        val worker = QueueWorker()
        val publisher = LyriconPublisher(worker)
        val events = mutableListOf<String>()
        val callback = mutableListOf<(LyriconConnection) -> Unit>()
        var rejectSong = false
        var onPaused: (() -> Unit)? = null

        fun attach(): Long = publisher.attach { onConnection ->
            callback.add(onConnection)
            object : LyriconSink {
                override fun register() { events.add("register") }
                override fun registerAfterRemoteLoss() { events.add("registerAfterRemoteLoss") }
                override fun setSong(song: Song?): Boolean {
                    events.add("song:${song?.id}")
                    return !rejectSong
                }
                override fun setPlaying(playing: Boolean): Boolean {
                    events.add("playing:$playing")
                    if (!playing) onPaused?.invoke()
                    return true
                }
                override fun setPosition(positionMs: Long) = events.add("position:$positionMs")
                override fun seekTo(positionMs: Long) = events.add("seek:$positionMs")
                override fun close() { events.add("close") }
            }
        }

        fun drain() {
            while (worker.pending.isNotEmpty()) worker.pending.removeFirst().run()
        }

        fun ready(index: Int = callback.lastIndex) {
            callback[index](LyriconConnection.READY)
            drain()
        }
    }
}
