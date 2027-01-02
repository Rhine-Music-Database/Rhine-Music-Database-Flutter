package rhine.music.database.lyricon

import android.content.Context
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.proify.lyricon.lyric.model.Song
import io.github.proify.lyricon.provider.ConnectionListener
import io.github.proify.lyricon.provider.ConnectionStatus
import io.github.proify.lyricon.provider.LyriconFactory
import io.github.proify.lyricon.provider.LyriconProvider
import rhine.music.database.ModeLaunchSession
import rhine.music.database.RhineMode
import java.util.concurrent.Executors

/** Only the active LiteMode media channel can acquire a Lyricon provider. */
internal object LyriconHost {
    private val worker by lazy {
        Executors.newSingleThreadScheduledExecutor { task -> Thread(task, "RhineLyricon") }
    }
    internal val publisher by lazy { LyriconPublisher(worker) }

    @Volatile private var receiverAvailable = false

    fun hasReceiver(): Boolean = receiverAvailable

    // Only the worker looks up receivers. Never read the main-thread session here.
    @Synchronized
    fun refreshEnvironment(context: Context?): Boolean {
        receiverAvailable = context != null && LyriconPlatform.hasReceiver(context)
        return receiverAvailable
    }

    fun refreshAsync(context: Context, result: MethodChannel.Result) {
        worker.execute { result.success(refreshEnvironment(context)) }
    }

    // Use the live host, not rhine_mode: changing that preference takes effect on cold start.
    fun isSupported(
        mode: RhineMode? = ModeLaunchSession.runningMode(),
        deviceSupported: Boolean = LyriconPlatform.isSupported(),
    ): Boolean = mode == RhineMode.LITE && deviceSupported

    fun attach(context: Context?): Long {
        if (context == null || !hasReceiver() || !isSupported()) return 0L
        val application = context.applicationContext
        return publisher.attach { listener -> SdkLyriconSink(application, listener) }
    }

    fun detach(owner: Long) = publisher.detach(owner)

    fun setEnabled(owner: Long, enabled: Boolean): Boolean =
        (!enabled || (hasReceiver() && isSupported())) && publisher.setEnabled(owner, enabled)

    fun isOwner(owner: Long): Boolean = publisher.isOwner(owner)

    fun submitTrack(
        owner: Long,
        seq: Long,
        id: String?,
        title: String?,
        artist: String?,
        durationMs: Long,
        document: String?,
        offsetMs: Double,
    ): Boolean {
        if (seq < 0L || id == null || title == null || artist == null ||
            !offsetMs.isFinite() || !publisher.isEnabledOwner(owner)
        ) return false
        return publisher.submitTrack(
            owner,
            seq,
            LyriconTrackInput(id, title, artist, durationMs, document, offsetMs),
        )
    }

    fun clearTrack(owner: Long, seq: Long): Boolean =
        if (seq < 0L) false else publisher.clearTrack(owner, seq)

    fun submitPlayback(owner: Long, seq: Long, playing: Boolean, positionMs: Long): Boolean =
        if (seq < 0L) false else publisher.submitPlayback(owner, seq, LyriconPlayback(playing, positionMs))
}

/** No messenger or handler of its own. Only an explicit enable may acquire ownership. */
internal class LyriconMethods(private val context: Context) {
    private var owner = 0L

    fun detach() {
        if (owner != 0L) LyriconHost.detach(owner)
        owner = 0L
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (!LyriconHost.isSupported()) {
            detach()
            when (call.method) {
                "lyricon.isSupported", "lyricon.refreshEnvironment" -> result.success(false)
                else -> unavailable(result)
            }
            return
        }
        val accepted = when (call.method) {
            "lyricon.isSupported" -> return result.success(true)
            "lyricon.refreshEnvironment" -> return LyriconHost.refreshAsync(context, result)
            "lyricon.setEnabled" -> {
                val enabled = call.arguments as? Boolean ?: return invalid(result)
                if (!enabled) {
                    detach()
                    true
                } else {
                    if (owner == 0L || !LyriconHost.isOwner(owner)) {
                        owner = LyriconHost.attach(context)
                    }
                    owner != 0L && LyriconHost.setEnabled(owner, true)
                }
            }
            "lyricon.setSong" -> {
                if (!LyriconHost.publisher.isEnabledOwner(owner)) return unavailable(result)
                val args = call.arguments
                if (args == null) {
                    LyriconHost.clearTrack(owner, 0L)
                } else {
                    val map = args as? Map<*, *> ?: return invalid(result)
                    if (map["clear"] == true) {
                        val seq = LyriconPayload.seq(map["seq"]) ?: return invalid(result)
                        LyriconHost.clearTrack(owner, seq)
                    } else {
                        val (track, seq) = LyriconDocument.trackInputFromChannel(args) ?: return invalid(result)
                        LyriconHost.submitTrack(
                            owner, seq, track.id, track.title, track.artist,
                            track.durationMs, track.document, track.offsetMs,
                        )
                    }
                }
            }
            "lyricon.setPlayback" -> {
                val (sample, seq) = LyriconPayload.playbackWithSeq(call.arguments) ?: return invalid(result)
                LyriconHost.submitPlayback(owner, seq, sample.playing, sample.positionMs)
            }
            else -> return result.notImplemented()
        }
        // Acknowledge local acceptance, not remote rendering.
        if (accepted) result.success(true) else unavailable(result)
    }

    private fun unavailable(result: MethodChannel.Result) {
        result.error("lyricon_unavailable", "Lyricon publisher unavailable", null)
    }

    private fun invalid(result: MethodChannel.Result) {
        result.error("invalid_arguments", "Invalid Lyricon payload", null)
    }
}

private class SdkLyriconSink(context: Context, callback: (LyriconConnection) -> Unit) : LyriconSink {
    private val provider = LyriconFactory.createProvider(context)
    private val connectionListener = object : ConnectionListener {
        override fun onConnected(provider: LyriconProvider) = ready(provider)
        override fun onReconnected(provider: LyriconProvider) = ready(provider)
        override fun onConnectTimeout(provider: LyriconProvider) = callback(LyriconConnection.TIMEOUT)

        override fun onDisconnected(provider: LyriconProvider) {
            when (provider.service.connectionStatus) {
                ConnectionStatus.DISCONNECTED_REMOTE -> callback(LyriconConnection.REMOTE_LOST)
                ConnectionStatus.CONNECTED -> Unit // Notification predated the new connection.
                else -> callback(LyriconConnection.LOST)
            }
        }

        private fun ready(provider: LyriconProvider) {
            if (provider.service.connectionStatus == ConnectionStatus.CONNECTED) {
                callback(LyriconConnection.READY)
            }
        }
    }

    override fun register(): Boolean {
        // 0.1.85 autoSync replays stale playing/position even after setSong(null),
        // and runs its Binder calls on main. Replay our guarded snapshot on the worker instead.
        provider.autoSync = false
        return provider.service.addConnectionListener(connectionListener) && provider.register()
    }

    override fun registerAfterRemoteLoss(): Boolean {
        // SDK retries failed registration and listens for boot, but a plain Binder death
        // does not schedule a new attempt. Do not race an already-started SDK registration.
        if (provider.service.connectionStatus != ConnectionStatus.DISCONNECTED_REMOTE) return true
        return provider.register() || provider.service.connectionStatus != ConnectionStatus.DISCONNECTED_REMOTE
    }

    override fun setSong(song: Song?): Boolean = provider.player.setSong(song)
    override fun setPlaying(playing: Boolean): Boolean = provider.player.setPlaybackState(playing)
    override fun setPosition(positionMs: Long): Boolean = provider.player.setPosition(positionMs)
    override fun seekTo(positionMs: Long): Boolean = provider.player.seekTo(positionMs)

    override fun close() {
        try {
            provider.service.removeConnectionListener(connectionListener)
        } finally {
            provider.destroy() // Also cancels registration/retries and disconnects the remote link.
        }
    }
}
