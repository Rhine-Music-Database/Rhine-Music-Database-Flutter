package rhine.music.database.lyricon

import io.github.proify.lyricon.lyric.model.Song
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.Executor
import java.util.concurrent.FutureTask

class LyriconPublisherTest {
    @Test
    fun receiptsAcceptDuplicatesButRejectStaleOwnersAndMissingPrerequisites() {
        val h = Harness()
        val owner = h.attach()
        val sample = LyriconPlayback(true, 250)
        assertFalse(h.publisher.setEnabled(0, true))
        assertTrue(h.publisher.setEnabled(owner, false))
        assertFalse(h.publisher.setSong(owner, song("ignored")))
        assertTrue(h.publisher.setEnabled(owner, true))
        assertFalse(h.publisher.setPlayback(owner, sample))
        repeat(2) {
            assertTrue(h.publisher.setEnabled(owner, true))
            assertTrue(h.publisher.setSong(owner, song("a")))
            assertTrue(h.publisher.setPlayback(owner, sample))
        }
        val next = h.attach()
        assertTrue(h.publisher.setEnabled(next, true))
        assertTrue(h.publisher.setSong(next, song("b")))
        assertFalse(h.publisher.setEnabled(owner, false))
        assertFalse(h.publisher.setSong(owner, null))
        assertFalse(h.publisher.setPlayback(owner, sample))
    }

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
        h.reject += "song:a"
        h.publisher.setSong(owner, song("a"))
        h.publisher.setPlayback(owner, LyriconPlayback(true, 200L))
        h.drain()
        h.publisher.setPlayback(owner, LyriconPlayback(true, 300L))
        h.drain()
        assertEquals(listOf("register", "song:a"), h.events)

        h.reject.clear()
        h.ready()
        assertEquals(listOf("song:a", "position:300", "playing:true"), h.events.takeLast(3))
        assertFalse(h.hasRetry)
    }

    @Test
    fun openAndRegisterFailuresDiscardOldCallbacksAndRetryLatestSnapshot() {
        val h = Harness()
        val owner = h.attach()
        h.fail["open"] = NoClassDefFoundError("private device details")
        h.publisher.setEnabled(owner, true)
        h.drain()
        h.fail.clear()
        h.fail["register"] = IllegalStateException("private lyric")
        h.retry()
        assertEquals(listOf("register", "close"), h.events)
        h.publisher.setSong(owner, song("new"))
        h.publisher.setPlayback(owner, LyriconPlayback(true, 123))
        h.ready(0)
        h.ready(1)
        assertEquals(listOf(1_000L, 2_000L), h.delays)
        h.fail.clear()
        h.retry()
        h.ready(1)
        assertEquals(listOf("register", "close", "register"), h.events)
        h.ready(2)
        assertEquals(listOf("song:new", "position:123", "playing:true"), h.events.takeLast(3))
        assertEquals(listOf("open:NoClassDefFoundError", "register:IllegalStateException"), h.warnings)
        assertFalse(h.hasRetry)
    }

    @Test
    fun rejectedRegistrationIsNotAnActiveBindingAndRemoteRetryWaitsForReady() {
        val h = Harness()
        val owner = h.attach()
        h.reject += "register"
        h.publisher.setEnabled(owner, true)
        h.publisher.setSong(owner, song("a"))
        h.drain()
        h.ready(0)
        assertEquals(listOf("register", "close"), h.events)
        h.reject.clear()
        h.retry()
        h.ready()
        assertEquals("song:a", h.events.last())

        h.reject += "registerAfterRemoteLoss"
        h.callback.last()(LyriconConnection.REMOTE_LOST)
        h.drain()
        h.publisher.setSong(owner, song("b"))
        h.drain()
        assertEquals(listOf("register:rejected", "registerAfterRemoteLoss:rejected"), h.warnings)
        h.reject.clear()
        h.retry()
        assertEquals("registerAfterRemoteLoss", h.events.last())
        h.ready()
        assertEquals("song:b", h.events.last())
        assertFalse(h.hasRetry)
    }

    @Test
    fun connectionTimeoutWarnsOnceWithoutDuplicatingSdkRetry() {
        val h = Harness()
        val owner = h.attach()
        h.publisher.setEnabled(owner, true)
        h.drain()
        repeat(2) { h.callback.single()(LyriconConnection.TIMEOUT) }
        h.publisher.setSong(owner, song("a"))
        h.drain()
        assertEquals(listOf("register:timeout"), h.warnings)
        assertEquals(listOf("register"), h.events)
        assertFalse(h.hasRetry)
        h.ready()
        assertEquals("song:a", h.events.last())
    }

    @Test
    fun remoteRegistrationRetriesOnceAndWaitsForReady() {
        val h = Harness()
        val owner = h.connect()
        h.fail["registerAfterRemoteLoss"] = IllegalStateException()
        h.callback.single()(LyriconConnection.REMOTE_LOST)
        h.drain()
        h.publisher.setSong(owner, song("new"))
        h.drain()
        h.fail.clear()
        h.retry()
        assertEquals(listOf("registerAfterRemoteLoss", "registerAfterRemoteLoss"), h.events)
        assertFalse(h.hasRetry)
        h.ready()
        assertEquals("song:new", h.events.last())
    }

    @Test
    fun failedSongBacksOffWithoutPlaybackOrLogFloodAndRecoversWhilePaused() {
        val h = Harness()
        val owner = h.connect()
        h.reject += "song:a"
        h.publisher.setSong(owner, song("a"))
        h.drain()
        repeat(100) {
            h.publisher.setPlayback(owner, LyriconPlayback(false, it.toLong()))
            h.drain()
        }
        assertEquals(listOf("song:a"), h.events)
        repeat(5) { h.retry() }
        assertEquals(listOf("setSong:rejected"), h.warnings)
        h.retry()
        assertEquals(listOf("setSong:rejected", "setSong:rejected"), h.warnings)
        assertEquals(listOf(1_000L, 2_000L, 4_000L, 8_000L, 16_000L, 32_000L, 60_000L), h.delays)
        assertTrue(h.events.all { it == "song:a" })
        h.reject.clear()
        h.retry()
        assertEquals(listOf("song:a", "position:99", "playing:false", "seek:99"), h.events.takeLast(4))
        assertFalse(h.hasRetry)
    }

    @Test
    fun playbackAndSeekRetryOnlyUnacknowledgedState() {
        val h = Harness()
        val owner = h.connect()
        h.fail["position:100"] = IllegalArgumentException("private song")
        h.reject += "playing:false"
        h.reject += "seek:100"
        h.publisher.setSong(owner, song("a"))
        h.publisher.setPlayback(owner, LyriconPlayback(false, 100))
        h.drain()
        assertEquals(listOf("setPosition:IllegalArgumentException", "setPlaying:rejected", "seekTo:rejected"), h.warnings)
        h.fail.clear()
        h.reject -= "playing:false"
        h.events.clear()
        h.retry()
        assertEquals(listOf("position:100", "playing:false", "seek:100"), h.events)
        h.events.clear()
        h.reject.clear()
        h.retry()
        assertEquals(listOf("seek:100"), h.events)
        assertFalse(h.hasRetry)
    }

    @Test
    fun failedClearStaysPendingBeforeReplacementSong() {
        val h = Harness()
        val owner = h.connect()
        h.publisher.setSong(owner, song("old"))
        h.drain()
        h.events.clear()
        h.reject += "song:null"
        h.publisher.setSong(owner, null)
        h.publisher.setSong(owner, song("new"))
        h.drain()
        assertEquals(listOf("song:null"), h.events)
        h.reject.clear()
        h.retry()
        assertEquals(listOf("song:null", "song:null", "song:new"), h.events)
        assertFalse(h.hasRetry)
    }

    @Test
    fun disableCancelsRetryAndCleanupFailuresDoNotBlockNextOwner() {
        val h = Harness()
        val owner = h.connect()
        h.publisher.setSong(owner, song("old"))
        h.publisher.setPlayback(owner, LyriconPlayback(true, 100))
        h.reject += "position:100"
        h.drain()
        assertTrue(h.hasRetry)
        h.events.clear()
        h.reject += "playing:false"
        h.fail["song:null"] = IllegalStateException("private song")
        h.fail["close"] = LinkageError("device details")
        h.publisher.setEnabled(owner, false)
        h.drain()
        h.ready(0)
        assertFalse(h.hasRetry)
        assertEquals(listOf("playing:false", "song:null", "close"), h.events)
        assertEquals(listOf(
            "setPosition:rejected", "stop:rejected", "clear:IllegalStateException", "close:LinkageError",
        ), h.warnings)
        h.publisher.setEnabled(h.attach(), true)
        h.drain()
        assertEquals("register", h.events.last())
    }

    @Test
    fun deathDuringSongDeliveryReplaysOnlyTheLatestSnapshotOnTheSameProvider() {
        val h = Harness()
        val owner = h.connect()
        h.onSend = { event ->
            if (event == "song:first") {
                h.callback.single()(LyriconConnection.REMOTE_LOST)
                h.publisher.setSong(owner, song("last"))
                h.publisher.setPlayback(owner, LyriconPlayback(true, 700))
            }
        }
        h.fail["song:first"] = IllegalStateException("private payload")
        h.publisher.setSong(owner, song("first"))
        h.publisher.setPlayback(owner, LyriconPlayback(true, 10))
        h.drain()
        assertEquals(listOf("song:first", "registerAfterRemoteLoss"), h.events)
        assertFalse(h.hasRetry)
        h.ready()
        assertEquals(listOf("song:last", "position:700", "playing:true"), h.events.takeLast(3))
        assertEquals(listOf("setSong:IllegalStateException"), h.warnings)
        assertEquals(1, h.callback.size)
    }

    @Test
    fun newLinesDuringAnInFlightSongReuseOneSinkAndDoNotReplayOldClocks() {
        val h = Harness()
        val owner = h.connect()
        val documents = mutableListOf<String?>()
        fun update(i: Int) {
            val doc = """{"version":1,"timing":"line","lines":[{"startMs":0,"text":"line $i"}]}"""
            val packet = LyriconDocument.song("same", "title", "artist", 1000, doc)
            h.publisher.setSong(owner, packet)
            h.publisher.setPlayback(owner, LyriconPlayback(true, i.toLong()))
        }
        h.onSong = { packet ->
            documents += packet?.lyrics?.single()?.text
            if (documents.size == 1) {
                for (i in 1..500) update(i)
                assertTrue(h.worker.pending.isEmpty())
            }
        }
        update(0)
        h.drain()
        assertEquals(listOf("line 0", "line 500"), documents)
        assertEquals(listOf("song:same", "song:same", "position:500", "playing:true"), h.events)
        assertEquals(1, h.callback.size)
        assertFalse(h.hasRetry)
    }

    @Test
    fun disconnectInPositionCallCannotLeakPlaybackOrReviveADisabledOwner() {
        val h = Harness()
        val owner = h.connect()
        h.onSend = { event ->
            if (event == "position:600") h.callback.single()(LyriconConnection.REMOTE_LOST)
        }
        h.publisher.setSong(owner, song("a"))
        h.publisher.setPlayback(owner, LyriconPlayback(true, 600))
        h.drain()
        assertEquals(listOf("song:a", "position:600", "registerAfterRemoteLoss"), h.events)
        h.publisher.setEnabled(owner, false)
        h.drain()
        h.events.clear()
        h.ready()
        assertTrue(h.events.isEmpty())
        assertFalse(h.hasRetry)
    }

    @Test
    fun malformedJniClocksAreClampedEvenWithUnknownDuration() {
        val h = Harness()
        val owner = h.connect()
        h.publisher.setSong(owner, song("a", duration = 0))
        h.publisher.setPlayback(owner, LyriconPlayback(true, Long.MIN_VALUE))
        h.drain()
        h.publisher.setPlayback(owner, LyriconPlayback(true, Long.MAX_VALUE))
        h.drain()
        assertEquals(listOf("song:a", "position:0", "playing:true", "position:2147483647"), h.events)
    }

    private fun song(id: String, title: String = id, duration: Long = 1000L) =
        Song(id = id, name = title, duration = duration)

    private class QueueWorker : Executor {
        val pending = ArrayDeque<Runnable>()
        override fun execute(command: Runnable) { pending.addLast(command) }
    }

    private class Harness {
        val worker = QueueWorker()
        val warnings = mutableListOf<String>()
        val delays = mutableListOf<Long>()
        private var delayed: FutureTask<Unit>? = null
        private var timeMs = 0L
        val hasRetry get() = delayed?.isDone == false
        val publisher = LyriconPublisher(
            worker,
            scheduleRetry = { delay, task ->
                check(!hasRetry)
                delays.add(delay)
                FutureTask(task, Unit).also { delayed = it }
            },
            nowMs = { timeMs },
            warn = { operation, reason -> warnings.add("$operation:$reason") },
        )
        val events = mutableListOf<String>()
        val callback = mutableListOf<(LyriconConnection) -> Unit>()
        val reject = mutableSetOf<String>()
        val fail = mutableMapOf<String, Throwable>()
        var onPaused: (() -> Unit)? = null
        var onSend: ((String) -> Unit)? = null
        var onSong: ((Song?) -> Unit)? = null

        fun connect(): Long {
            val owner = attach()
            publisher.setEnabled(owner, true)
            drain()
            ready()
            events.clear()
            return owner
        }

        fun retry() {
            check(hasRetry)
            timeMs += delays.last()
            checkNotNull(delayed).run()
            drain()
        }

        private fun deliver(event: String): Boolean {
            events.add(event)
            onSend?.invoke(event)
            fail[event]?.let { throw it }
            return event !in reject
        }

        fun attach(): Long = publisher.attach { onConnection ->
            callback.add(onConnection)
            fail["open"]?.let { throw it }
            object : LyriconSink {
                override fun register() = deliver("register")
                override fun registerAfterRemoteLoss() = deliver("registerAfterRemoteLoss")
                override fun setSong(song: Song?): Boolean {
                    onSong?.invoke(song)
                    return deliver("song:${song?.id}")
                }
                override fun setPlaying(playing: Boolean): Boolean {
                    val accepted = deliver("playing:$playing")
                    if (!playing) onPaused?.invoke()
                    return accepted
                }
                override fun setPosition(positionMs: Long) = deliver("position:$positionMs")
                override fun seekTo(positionMs: Long) = deliver("seek:$positionMs")
                override fun close() { deliver("close") }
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
