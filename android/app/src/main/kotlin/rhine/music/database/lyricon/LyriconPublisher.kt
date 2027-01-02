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

/**
 * Asynchronous Lyricon transport for Flutter LiteMode.
 *
 * The Android main thread only performs O(1) envelope
 * validation and latest-wins slot updates under [lock]. All JSON parsing, Song building,
 * position throttling, retry backoff and Binder IPC run exclusively on [worker].
 */
internal class LyriconPublisher(
    private val worker: Executor,
    private val scheduleRetry: (Long, Runnable) -> Future<*>,
    private val nowMs: () -> Long = { System.nanoTime() / 1_000_000 },
    private val warn: (String, String) -> Unit = { operation, reason ->
        Log.w("RhineLyricon", "$operation: $reason")
    },
    private val positionThrottleMs: Long = 0L,
    private val scheduleThrottle: (Long, Runnable) -> Future<*> = scheduleRetry,
    private val resolveSong: (LyriconTrackInput) -> Song = { input ->
        LyriconDocument.song(
            input.id,
            input.title,
            input.artist,
            input.durationMs,
            input.document,
            input.offsetMs,
        )
    },
) {
    constructor(worker: ScheduledExecutorService) : this(
        worker = worker,
        scheduleRetry = { delayMs, task -> worker.schedule(task, delayMs, TimeUnit.MILLISECONDS) },
        positionThrottleMs = DEFAULT_POSITION_THROTTLE_MS,
        scheduleThrottle = { delayMs, task -> worker.schedule(task, delayMs, TimeUnit.MILLISECONDS) },
    )

    companion object {
        internal const val DEFAULT_POSITION_THROTTLE_MS = 150L
        internal const val SEEK_JUMP_THRESHOLD_MS = 1_000L
    }

    private class Registration(val open: LyriconSinkFactory)

    private data class Desired(
        val registration: Registration,
        val trackSerial: Long = 0L,
        val trackInput: LyriconTrackInput? = null,
        val directSong: Song? = null,
        val playback: LyriconPlayback? = null,
        val clearSerial: Long = 0,
        val connectionSerial: Long = 0,
        val connected: Boolean = false,
        val remoteLossSerial: Long = 0,
    ) {
        val hasTrack: Boolean get() = trackInput != null || directSong != null
        val trackId: String? get() = trackInput?.id ?: directSong?.id
        val trackDurationMs: Long
            get() = (trackInput?.durationMs ?: directSong?.duration ?: 0L)
                .coerceIn(0L, LyriconPayload.MAX_MILLIS)

        // A new owner, connection, song or pause/resume supersedes the backoff.
        // During registration, even song changes must not trigger another open.
        fun sharesRetryWith(other: Desired?): Boolean =
            other != null && other.registration === registration && other.connected == connected &&
                other.connectionSerial == connectionSerial && (!connected ||
                    (other.trackSerial == trackSerial && other.directSong === directSong &&
                        (playback == null || (
                            other.playback != null &&
                                other.playback.playing == playback.playing &&
                                kotlin.math.abs(other.playback.positionMs - playback.positionMs) <
                                    SEEK_JUMP_THRESHOLD_MS
                        ))))
    }

    private class Binding(val registration: Registration, val sink: LyriconSink) {
        var connectionSerial = 0L
        var remoteLossSerial = 0L
        var clearSerial = 0L
        var attemptedTrackSerial = -1L
        var attemptedSong: Song? = null
        var songAccepted = false
        var playing: Boolean? = null
        var positionMs: Long? = null
        var lastPositionSentMs = Long.MIN_VALUE
        var seekPending = false
    }

    private val lock = Any()
    private var nextOwner = 0L
    private var owner = 0L
    private var lastSeq = 0L
    private var staleDrops = 0L
    private var factory: LyriconSinkFactory? = null
    private var desired: Desired? = null
    private var scheduled = false
    private var pendingTimeoutRegistration: Registration? = null

    // Worker only, including delayed wake-ups. Never retain a queue of samples.
    private var binding: Binding? = null
    private var resolvedTrackSerial = -1L
    private var resolvedSong: Song? = null
    private var retryFor: Desired? = null
    private var retryTask: Future<*>? = null
    private var throttleTask: Future<*>? = null
    private var retryDelayMs = 1_000L
    private val lastWarning = mutableMapOf<String, Long>()

    internal fun staleDroppedCount(): Long = synchronized(lock) { staleDrops }

    fun attach(open: LyriconSinkFactory): Long = synchronized(lock) {
        owner = ++nextOwner
        lastSeq = 0L
        factory = open
        update(null)
        owner
    }

    fun detach(requester: Long) = synchronized(lock) {
        if (owner != requester) return@synchronized
        owner = 0
        lastSeq = 0L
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

    fun isOwner(requester: Long): Boolean = synchronized(lock) {
        requester != 0L && owner == requester && factory != null
    }

    fun submitTrack(requester: Long, seq: Long, input: LyriconTrackInput): Boolean {
        if (seq < 0L || !input.offsetMs.isFinite()) return false
        val safeInput = LyriconPayload.run { input.bounded() }
        return synchronized(lock) {
            if (owner != requester) return@synchronized false
            val current = desired ?: return@synchronized false
            if (!acceptSeq(seq)) return@synchronized true
            val sameTrackId = current.trackId == safeInput.id
            update(current.copy(
                trackSerial = current.trackSerial + 1L,
                trackInput = safeInput,
                directSong = null,
                playback = current.playback.takeIf { sameTrackId },
            ))
            true
        }
    }

    fun clearTrack(requester: Long, seq: Long = 0L): Boolean {
        if (seq < 0L) return false
        return synchronized(lock) {
            if (owner != requester) return@synchronized false
            val current = desired ?: return@synchronized false
            if (!acceptSeq(seq)) return@synchronized true
            update(current.copy(
                trackSerial = current.trackSerial + 1L,
                trackInput = null,
                directSong = null,
                playback = null,
                clearSerial = current.clearSerial + 1,
            ))
            true
        }
    }

    fun submitPlayback(requester: Long, seq: Long, playback: LyriconPlayback): Boolean {
        if (seq < 0L) return false
        return synchronized(lock) {
            if (owner != requester) return@synchronized false
            val current = desired ?: return@synchronized false
            if (!current.hasTrack) return@synchronized false
            if (!acceptSeq(seq)) return@synchronized true
            val sample = clampPlayback(playback, current.trackDurationMs)
            if (current.playback != sample) update(current.copy(playback = sample))
            true
        }
    }

    fun setSong(requester: Long, song: Song?): Boolean = synchronized(lock) {
        if (song == null) return@synchronized clearTrack(requester, 0L)
        if (owner != requester) return@synchronized false
        val current = desired ?: return@synchronized false
        if (current.trackInput == null && current.directSong === song) return@synchronized true
        val sameTrackId = current.trackId == song.id
        update(current.copy(
            trackSerial = current.trackSerial + 1L,
            trackInput = null,
            directSong = song,
            playback = current.playback.takeIf { sameTrackId },
        ))
        true
    }

    fun setPlayback(requester: Long, playback: LyriconPlayback): Boolean =
        submitPlayback(requester, 0L, playback)

    private fun acceptSeq(seq: Long): Boolean {
        if (seq == 0L) return true
        if (seq < 0L) return false
        if (seq <= lastSeq) {
            staleDrops++
            return false
        }
        lastSeq = seq
        return true
    }

    private fun clampPlayback(playback: LyriconPlayback, durationMs: Long): LyriconPlayback {
        val max = LyriconPayload.MAX_MILLIS
        val limit = if (durationMs > 0L) minOf(durationMs, max) else max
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
                // The SDK owns the timeout retry. Coalesce notices through the
                // single drain so callbacks cannot queue unbounded worker tasks.
                pendingTimeoutRegistration = registration
                scheduleDrain()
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
            val timeoutRegistration = synchronized(lock) {
                pendingTimeoutRegistration.also { pendingTimeoutRegistration = null }
            }
            if (timeoutRegistration != null && synchronized(lock) {
                    desired?.registration === timeoutRegistration
                }
            ) {
                report("register", "timeout")
            }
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
                if (snapshot === desired && pendingTimeoutRegistration == null) {
                    scheduled = false
                    return
                }
            }
        }
    }

    // Flutter deduplicates samples, so even a paused song may need a wake-up.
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

    private fun scheduleThrottleWake(delayMs: Long) {
        if (throttleTask != null) return
        throttleTask = scheduleThrottle(delayMs.coerceAtLeast(1L), Runnable {
            throttleTask = null
            synchronized(lock) { scheduleDrain() }
        })
    }

    private fun cancelThrottle() {
        throttleTask?.cancel(false)
        throttleTask = null
    }

    private fun reconcile(snapshot: Desired?) {
        if (binding?.registration !== snapshot?.registration) {
            cancelThrottle()
            resolvedTrackSerial = -1L
            resolvedSong = null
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
            cancelThrottle()
            live.connectionSerial = snapshot.connectionSerial
            live.attemptedTrackSerial = -1L
            live.attemptedSong = null
            live.songAccepted = false
            live.playing = null
            live.positionMs = null
            live.lastPositionSentMs = Long.MIN_VALUE
            live.seekPending = false
            // Preserve pending clears on initial connect; reconnect replays the latest state.
            if (live.connectionSerial > 1L && snapshot.hasTrack) {
                live.clearSerial = snapshot.clearSerial
            } else if (!snapshot.hasTrack) {
                live.clearSerial = 0
            }
        }
        if (live.clearSerial != snapshot.clearSerial) {
            cancelThrottle()
            // A newer song can arrive while stopping the old one. The queued
            // clear still precedes it, provided this connection is current.
            if (!clear(live) { isCurrentConnection(snapshot) }) return retry(snapshot)
            live.clearSerial = snapshot.clearSerial
        }
        if (!snapshot.hasTrack) {
            cancelThrottle()
            return
        }
        if (!canPublish(snapshot)) return

        val song = snapshot.directSong ?: if (resolvedTrackSerial == snapshot.trackSerial && resolvedSong != null) {
            resolvedSong!!
        } else {
            val input = snapshot.trackInput ?: return
            val built = safely("parseDocument") { resolveSong(input) }
                ?: LyriconPayload.buildSong(
                    input.id, input.title, input.artist, input.durationMs, emptyList<Any>(),
                )
            resolvedTrackSerial = snapshot.trackSerial
            resolvedSong = built
            built
        }
        if (!canPublish(snapshot)) return

        if (live.attemptedTrackSerial != snapshot.trackSerial || !live.songAccepted) {
            cancelThrottle()
            if (live.songAccepted && live.attemptedSong == song) {
                live.attemptedTrackSerial = snapshot.trackSerial
            } else {
                live.attemptedTrackSerial = snapshot.trackSerial
                live.attemptedSong = song
                live.songAccepted = send("setSong") { live.sink.setSong(song) }
                if (!live.songAccepted) return retry(snapshot)
                live.positionMs = null // Sink resets its lyric clock on a Song event.
                live.lastPositionSentMs = Long.MIN_VALUE
                live.playing = null
                live.seekPending = false
            }
        }
        val playback = snapshot.playback?.let { clampPlayback(it, song.duration) } ?: return
        if (!canPublishPlayback(snapshot)) return

        val positionChanged = live.positionMs != playback.positionMs
        val stateChanged = live.playing != playback.playing
        val seekJump = positionChanged && live.positionMs != null &&
            kotlin.math.abs(playback.positionMs - live.positionMs!!) >= SEEK_JUMP_THRESHOLD_MS
        if (positionChanged && !stateChanged && playback.playing && live.playing == true &&
            live.positionMs != null && !seekJump && positionThrottleMs > 0L &&
            live.lastPositionSentMs != Long.MIN_VALUE
        ) {
            val elapsed = nowMs() - live.lastPositionSentMs
            if (elapsed in 0 until positionThrottleMs) {
                scheduleThrottleWake(positionThrottleMs - elapsed)
                return
            }
        }
        cancelThrottle()

        if (positionChanged) {
            if (send("setPosition") { live.sink.setPosition(playback.positionMs) }) {
                live.positionMs = playback.positionMs
                live.lastPositionSentMs = nowMs()
            } else retry(snapshot)
        }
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
            desired?.trackSerial == snapshot.trackSerial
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
        live.attemptedTrackSerial = -1L
        live.attemptedSong = null
        live.songAccepted = false
        live.playing = null
        live.positionMs = null
        live.lastPositionSentMs = Long.MIN_VALUE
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
