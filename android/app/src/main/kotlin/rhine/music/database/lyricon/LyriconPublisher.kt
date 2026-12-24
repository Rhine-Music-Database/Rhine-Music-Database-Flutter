package rhine.music.database.lyricon

import android.util.Log
import io.github.proify.lyricon.lyric.model.Song
import java.util.concurrent.Executor
import java.util.concurrent.Future
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

internal enum class LyriconConnection { READY, LOST, REMOTE_LOST, TIMEOUT }

internal interface LyriconSink {
    fun register(): Boolean
    fun registerAfterRemoteLoss(): Boolean
    fun setSong(song: Song?): Boolean
    fun setPlaying(playing: Boolean): Boolean
    fun setPosition(positionMs: Long): Boolean
    fun seekTo(positionMs: Long): Boolean
    fun close()
}

internal typealias LyriconSinkFactory = ((LyriconConnection) -> Unit) -> LyriconSink

/** One latest snapshot and one drain task, even if a Binder call is slow. */
internal class LyriconPublisher(
    private val worker: Executor,
    private val scheduleRetry: (Long, Runnable) -> Future<*>,
    private val nowMs: () -> Long = { System.nanoTime() / 1_000_000 },
    private val warn: (String, String) -> Unit = { operation, reason ->
        Log.w("RhineLyricon", "$operation: $reason")
    },
) {
    constructor(worker: ScheduledExecutorService) : this(worker, { delayMs, task ->
        worker.schedule(task, delayMs, TimeUnit.MILLISECONDS)
    })

    private class Registration(val open: LyriconSinkFactory)

    private data class Desired(
        val registration: Registration,
        val song: Song? = null,
        val playback: LyriconPlayback? = null,
        val clearSerial: Long = 0,
        val connectionSerial: Long = 0,
        val connected: Boolean = false,
        val remoteLossSerial: Long = 0,
    ) {
        // A new owner, connection, song or pause/resume supersedes the backoff.
        // During registration, even song changes must not trigger another open.
        fun sharesRetryWith(other: Desired?): Boolean =
            other != null && other.registration === registration && other.connected == connected &&
                other.connectionSerial == connectionSerial && (!connected ||
                    (other.song === song && (playback == null || other.playback?.playing == playback.playing)))
    }

    private class Binding(val registration: Registration, val sink: LyriconSink) {
        var connectionSerial = 0L
        var remoteLossSerial = 0L
        var clearSerial = 0L
        var attemptedSong: Song? = null
        var songAccepted = false
        var playing: Boolean? = null
        var positionMs: Long? = null
        var seekPending = false
    }

    private val lock = Any()
    private var nextOwner = 0L
    private var owner = 0L
    private var factory: LyriconSinkFactory? = null
    private var desired: Desired? = null
    private var scheduled = false

    // Worker only, including the delayed wake-up. Never retain a queue of samples.
    private var binding: Binding? = null
    private var retryFor: Desired? = null
    private var retryTask: Future<*>? = null
    private var retryDelayMs = 1_000L
    private val lastWarning = mutableMapOf<String, Long>()

    fun attach(open: LyriconSinkFactory): Long = synchronized(lock) {
        owner = ++nextOwner
        factory = open
        update(null)
        owner
    }

    fun detach(requester: Long) = synchronized(lock) {
        if (owner != requester) return@synchronized
        owner = 0
        factory = null
        update(null)
    }

    fun setEnabled(requester: Long, enabled: Boolean): Boolean = synchronized(lock) {
        if (requester == 0L || owner != requester) return@synchronized false
        if (enabled != (desired != null)) {
            update(if (enabled) Desired(Registration(checkNotNull(factory))) else null)
        }
        true
    }

    fun isEnabledOwner(requester: Long): Boolean = synchronized(lock) {
        owner == requester && desired != null
    }

    fun setSong(requester: Long, song: Song?): Boolean = synchronized(lock) {
        if (owner != requester) return@synchronized false
        val current = desired ?: return@synchronized false
        if (song != null && current.song == song) return@synchronized true
        update(current.copy(
            song = song,
            playback = current.playback.takeIf { song != null && current.song?.id == song.id },
            clearSerial = if (song == null) current.clearSerial + 1 else current.clearSerial,
        ))
        true
    }

    fun setPlayback(requester: Long, playback: LyriconPlayback): Boolean = synchronized(lock) {
        if (owner != requester) return@synchronized false
        val current = desired ?: return@synchronized false
        val song = current.song ?: return@synchronized false
        val sample = clampPlayback(playback, song)
        if (current.playback != sample) update(current.copy(playback = sample))
        true
    }

    private fun clampPlayback(playback: LyriconPlayback, song: Song): LyriconPlayback {
        val max = LyriconPayload.MAX_MILLIS
        val limit = if (song.duration > 0L) minOf(song.duration, max) else max
        return playback.copy(positionMs = playback.positionMs.coerceIn(0L, limit))
    }

    private fun onConnection(registration: Registration, event: LyriconConnection) = synchronized(lock) {
        val current = desired ?: return@synchronized
        if (registration !== current.registration) return@synchronized
        update(when (event) {
            LyriconConnection.READY -> current.copy(
                connectionSerial = current.connectionSerial + 1, connected = true,
            )
            LyriconConnection.LOST -> current.copy(connected = false)
            LyriconConnection.REMOTE_LOST -> current.copy(
                connected = false, remoteLossSerial = current.remoteLossSerial + 1,
            )
            LyriconConnection.TIMEOUT -> {
                // The SDK owns the timeout retry. A late notice must not undo READY.
                worker.execute {
                    if (belongsTo(current)) report("register", "timeout")
                }
                return@synchronized
            }
        })
    }

    // Called with lock held. Binder calls never take place under this lock.
    private fun update(next: Desired?) {
        if (next === desired) return
        desired = next
        scheduleDrain()
    }

    private fun scheduleDrain() {
        if (scheduled) return
        scheduled = true
        worker.execute(::drain)
    }

    private fun drain() {
        while (true) {
            val snapshot = synchronized(lock) { desired }
            val failed = retryFor
            if (failed != null && !failed.sharesRetryWith(snapshot)) {
                retryTask?.cancel(false)
                retryTask = null
                retryFor = null
            }
            if (retryTask == null) {
                if (retryFor == null) retryDelayMs = 1_000L
                retryFor = null
                reconcile(snapshot)
            }
            synchronized(lock) {
                if (snapshot === desired) {
                    scheduled = false
                    return
                }
            }
        }
    }

    // Flutter and Qt deduplicate samples, so even a paused song may need a wake-up.
    // Schedule on the same worker, re-reading desired rather than replaying a stale call.
    private fun retry(snapshot: Desired) {
        if (retryTask != null) return
        retryFor = snapshot
        retryTask = scheduleRetry(retryDelayMs, Runnable {
            retryTask = null
            synchronized(lock) { scheduleDrain() }
        })
        retryDelayMs = (retryDelayMs * 2).coerceAtMost(60_000L)
    }

    private fun reconcile(snapshot: Desired?) {
        if (binding?.registration !== snapshot?.registration) {
            binding?.let(::close)
            binding = null
        }
        if (snapshot == null || !belongsTo(snapshot)) return
        val live = binding ?: open(snapshot) ?: return
        if (live.remoteLossSerial != snapshot.remoteLossSerial) {
            val disconnected = synchronized(lock) {
                desired?.registration === snapshot.registration && desired?.connected == false
            }
            if (!snapshot.connected && disconnected &&
                !send("registerAfterRemoteLoss") { live.sink.registerAfterRemoteLoss() }
            ) return retry(snapshot)
            live.remoteLossSerial = snapshot.remoteLossSerial
        }
        if (!snapshot.connected || !canPublish(snapshot)) return

        if (live.connectionSerial != snapshot.connectionSerial) {
            live.connectionSerial = snapshot.connectionSerial
            live.attemptedSong = null
            live.songAccepted = false
            live.playing = null
            live.positionMs = null
            live.seekPending = false
            // Preserve pending clears on initial connect; reconnect replays the latest state.
            if (live.connectionSerial > 1L && snapshot.song != null) {
                live.clearSerial = snapshot.clearSerial
            } else if (snapshot.song == null) {
                live.clearSerial = 0
            }
        }
        if (live.clearSerial != snapshot.clearSerial) {
            // A newer song can arrive while stopping the old one. The queued
            // clear still precedes it, provided this connection is current.
            if (!clear(live) { isCurrentConnection(snapshot) }) return retry(snapshot)
            live.clearSerial = snapshot.clearSerial
        }
        val song = snapshot.song ?: return
        if (!canPublish(snapshot)) return
        if (live.attemptedSong !== song || !live.songAccepted) {
            live.attemptedSong = song
            live.songAccepted = send("setSong") { live.sink.setSong(song) }
            if (!live.songAccepted) return retry(snapshot)
            live.positionMs = null // Sink resets its lyric clock on a Song event.
            live.playing = null
            live.seekPending = false
        }
        val playback = snapshot.playback?.let { clampPlayback(it, song) } ?: return
        if (!canPublishPlayback(snapshot)) return

        val positionChanged = live.positionMs != playback.positionMs
        if (positionChanged) {
            if (send("setPosition") { live.sink.setPosition(playback.positionMs) }) {
                live.positionMs = playback.positionMs
            } else retry(snapshot)
        }
        val stateChanged = live.playing != playback.playing
        if (stateChanged && canPublishPlayback(snapshot)) {
            if (send("setPlaying") { live.sink.setPlaying(playback.playing) }) {
                live.playing = playback.playing
            } else retry(snapshot)
        }
        // Shared memory is polled only while playing by 0.1.85 central. Keep the
        // paused session position accurate for sinks that also handle seek events.
        if (!playback.playing && (positionChanged || stateChanged || live.seekPending) &&
            canPublishPlayback(snapshot)
        ) {
            live.seekPending = !send("seekTo") { live.sink.seekTo(playback.positionMs) }
            if (live.seekPending) retry(snapshot)
        }
    }

    private fun open(snapshot: Desired): Binding? {
        val token = snapshot.registration
        val sink = safely("open") { token.open { onConnection(token, it) } }
        if (sink != null && belongsTo(snapshot) && send("register") { sink.register() }) {
            return Binding(token, sink).also { binding = it }
        }
        // Even a failed registration may have installed a listener or signalled READY.
        // Invalidate it before cleanup; keep samples that arrived during the call.
        val next = synchronized(lock) {
            desired?.takeIf { it.registration === token }?.copy(
                registration = Registration(token.open), connected = false,
                connectionSerial = 0, remoteLossSerial = 0,
            )?.also { update(it) }
        }
        if (sink != null) safely("close") { sink.close() }
        if (next != null) retry(next)
        return null
    }

    private fun belongsTo(snapshot: Desired): Boolean = synchronized(lock) {
        desired?.registration === snapshot.registration
    }

    private fun isCurrentConnection(snapshot: Desired): Boolean = synchronized(lock) {
        val latest = desired
        latest?.registration === snapshot.registration && latest.connected &&
            latest.connectionSerial == snapshot.connectionSerial
    }

    private fun canPublish(snapshot: Desired): Boolean = synchronized(lock) {
        isCurrentConnection(snapshot) && desired?.clearSerial == snapshot.clearSerial &&
            desired?.song === snapshot.song
    }

    private fun canPublishPlayback(snapshot: Desired): Boolean = synchronized(lock) {
        canPublish(snapshot) && desired?.playback == snapshot.playback
    }

    private fun clear(live: Binding, stillCurrent: () -> Boolean): Boolean {
        // Stop an existing song before removing it; never announce playback after the clear.
        if (live.playing == true && stillCurrent() && send("stop") { live.sink.setPlaying(false) }) {
            live.playing = false
        }
        if (!stillCurrent() || !send("clear") { live.sink.setSong(null) }) return false
        live.attemptedSong = null
        live.songAccepted = false
        live.playing = null
        live.positionMs = null
        live.seekPending = false
        return true
    }

    private fun close(live: Binding) {
        if (live.attemptedSong != null) clear(live) { true }
        safely("close") { live.sink.close() }
    }

    private inline fun send(operation: String, action: () -> Boolean): Boolean {
        val accepted = safely(operation, action) ?: return false
        if (!accepted) report(operation, "rejected")
        return accepted
    }

    private inline fun <T> safely(operation: String, action: () -> T): T? = try {
        action()
    } catch (failure: Exception) {
        report(operation, failure.javaClass.simpleName)
        null
    } catch (failure: LinkageError) {
        report(operation, failure.javaClass.simpleName)
        null
    }

    // SDK exception messages and stack traces can contain lyrics or device details.
    private fun report(operation: String, reason: String) {
        val now = nowMs()
        val last = lastWarning[operation]
        if (last != null && now - last < 60_000L) return
        lastWarning[operation] = now
        warn(operation, reason)
    }
}
