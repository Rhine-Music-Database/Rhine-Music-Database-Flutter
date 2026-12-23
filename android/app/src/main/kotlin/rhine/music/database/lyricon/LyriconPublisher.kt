package rhine.music.database.lyricon

import io.github.proify.lyricon.lyric.model.Song
import java.util.concurrent.Executor

internal enum class LyriconConnection { READY, LOST, REMOTE_LOST }

internal interface LyriconSink {
    fun register()
    fun registerAfterRemoteLoss()
    fun setSong(song: Song?): Boolean
    fun setPlaying(playing: Boolean): Boolean
    fun setPosition(positionMs: Long): Boolean
    fun seekTo(positionMs: Long): Boolean
    fun close()
}

internal typealias LyriconSinkFactory = ((LyriconConnection) -> Unit) -> LyriconSink

/** One latest snapshot and one drain task, even if a Binder call is slow. */
internal class LyriconPublisher(private val worker: Executor) {
    private class Registration(val open: LyriconSinkFactory)

    private data class Desired(
        val registration: Registration,
        val song: Song? = null,
        val playback: LyriconPlayback? = null,
        val clearSerial: Long = 0,
        val connectionSerial: Long = 0,
        val connected: Boolean = false,
        val remoteLossSerial: Long = 0,
    )

    private class Binding(val registration: Registration, val sink: LyriconSink) {
        var connectionSerial = 0L
        var remoteLossSerial = 0L
        var clearSerial = 0L
        var attemptedSong: Song? = null
        var songAccepted = false
        var playing: Boolean? = null
        var positionMs: Long? = null
    }

    private val lock = Any()
    private var nextOwner = 0L
    private var owner = 0L
    private var factory: LyriconSinkFactory? = null
    private var desired: Desired? = null
    private var scheduled = false
    private var binding: Binding? = null // Worker only.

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

    fun setEnabled(requester: Long, enabled: Boolean) = synchronized(lock) {
        if (requester == 0L || owner != requester || enabled == (desired != null)) return@synchronized
        update(if (enabled) Desired(Registration(checkNotNull(factory))) else null)
    }

    fun isEnabledOwner(requester: Long): Boolean = synchronized(lock) {
        owner == requester && desired != null
    }

    fun setSong(requester: Long, song: Song?) = synchronized(lock) {
        if (owner != requester) return@synchronized
        val current = desired ?: return@synchronized
        if (song != null && current.song == song) return@synchronized
        update(current.copy(
            song = song,
            playback = current.playback.takeIf { song != null && current.song?.id == song.id },
            clearSerial = if (song == null) current.clearSerial + 1 else current.clearSerial,
        ))
    }

    fun setPlayback(requester: Long, playback: LyriconPlayback) = synchronized(lock) {
        if (owner != requester) return@synchronized
        val current = desired ?: return@synchronized
        val song = current.song ?: return@synchronized
        val sample = clampPlayback(playback, song)
        if (current.playback != sample) update(current.copy(playback = sample))
    }

    private fun clampPlayback(playback: LyriconPlayback, song: Song): LyriconPlayback =
        if (song.duration > 0L && playback.positionMs > song.duration) {
            playback.copy(positionMs = song.duration)
        } else playback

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
        })
    }

    // Called with lock held. Binder calls never take place under this lock.
    private fun update(next: Desired?) {
        if (next === desired) return
        desired = next
        if (scheduled) return
        scheduled = true
        worker.execute(::drain)
    }

    private fun drain() {
        while (true) {
            val snapshot = synchronized(lock) { desired }
            reconcile(snapshot)
            synchronized(lock) {
                if (snapshot === desired) {
                    scheduled = false
                    return
                }
            }
        }
    }

    private fun reconcile(snapshot: Desired?) {
        if (binding?.registration !== snapshot?.registration) {
            binding?.let(::close)
            binding = null
        }
        if (snapshot == null || !belongsTo(snapshot)) return
        val live = binding ?: open(snapshot) ?: return
        if (live.remoteLossSerial != snapshot.remoteLossSerial) {
            live.remoteLossSerial = snapshot.remoteLossSerial
            if (!snapshot.connected && belongsTo(snapshot)) safely { live.sink.registerAfterRemoteLoss() }
        }
        if (!snapshot.connected || !canPublish(snapshot)) return

        if (live.connectionSerial != snapshot.connectionSerial) {
            live.connectionSerial = snapshot.connectionSerial
            live.attemptedSong = null
            live.songAccepted = false
            live.playing = null
            live.positionMs = null
            // Preserve pending clears on initial connect; reconnect replays the latest state.
            if (live.connectionSerial > 1L && snapshot.song != null) {
                live.clearSerial = snapshot.clearSerial
            } else if (snapshot.song == null) {
                live.clearSerial = 0
            }
        }
        if (live.clearSerial != snapshot.clearSerial) {
            live.clearSerial = snapshot.clearSerial
            // A newer song can arrive while stopping the old one. The queued
            // clear still precedes it, provided this connection is current.
            clear(live) { isCurrentConnection(snapshot) }
        }
        val song = snapshot.song ?: return
        if (!canPublish(snapshot)) return
        if (live.attemptedSong !== song) {
            live.attemptedSong = song
            live.songAccepted = safely { live.sink.setSong(song) } == true
            live.positionMs = null // Sink resets its lyric clock on a Song event.
            live.playing = null
        }
        val playback = snapshot.playback?.let { clampPlayback(it, song) } ?: return
        if (!live.songAccepted || !canPublishPlayback(snapshot)) return

        val positionChanged = live.positionMs != playback.positionMs
        if (positionChanged && safely { live.sink.setPosition(playback.positionMs) } == true) {
            live.positionMs = playback.positionMs
        }
        val stateChanged = live.playing != playback.playing
        if (stateChanged && canPublishPlayback(snapshot) && safely { live.sink.setPlaying(playback.playing) } == true) {
            live.playing = playback.playing
        }
        // Shared memory is polled only while playing by 0.1.85 central. Keep the
        // paused session position accurate for sinks that also handle seek events.
        if (!playback.playing && (positionChanged || stateChanged) && canPublishPlayback(snapshot)) {
            safely { live.sink.seekTo(playback.positionMs) }
        }
    }

    private fun open(snapshot: Desired): Binding? {
        val token = snapshot.registration
        val sink = safely { token.open { onConnection(token, it) } } ?: return null
        val live = Binding(token, sink)
        binding = live
        if (belongsTo(snapshot)) safely { sink.register() }
        return live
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

    private fun clear(live: Binding, stillCurrent: () -> Boolean) {
        // Stop an existing song before removing it; never announce playback after the clear.
        if (live.playing == true && stillCurrent()) safely { live.sink.setPlaying(false) }
        if (stillCurrent()) safely { live.sink.setSong(null) }
        live.attemptedSong = null
        live.songAccepted = false
        live.playing = null
        live.positionMs = null
    }

    private fun close(live: Binding) {
        if (live.attemptedSong != null) clear(live) { true }
        safely { live.sink.close() }
    }

    // Optional integration: no SDK exceptions or content should reach the player or logs.
    private inline fun <T> safely(action: () -> T): T? = try {
        action()
    } catch (_: Exception) {
        null
    } catch (_: LinkageError) {
        null
    }
}
