package rhine.music.database.lyricon

import android.content.Context
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.proify.lyricon.lyric.model.Song
import io.github.proify.lyricon.provider.ConnectionListener
import io.github.proify.lyricon.provider.ConnectionStatus
import io.github.proify.lyricon.provider.LyriconFactory
import io.github.proify.lyricon.provider.LyriconProvider
import java.util.concurrent.Executors

/** Shared dispatch. Flutter borrows the media-session channel, Qt calls this same host via JNI. */
internal object LyriconHost {
    internal val publisher = LyriconPublisher(Executors.newSingleThreadScheduledExecutor { task ->
        Thread(task, "RhineLyricon")
    })

    @JvmStatic
    fun isSupported(): Boolean = LyriconPlatform.isSupported()

    @JvmStatic
    fun attach(context: Context?): Long {
        if (context == null || !isSupported()) return 0L
        val application = context.applicationContext
        return publisher.attach { listener -> SdkLyriconSink(application, listener) }
    }

    @JvmStatic
    fun detach(owner: Long) = publisher.detach(owner)

    @JvmStatic
    fun setEnabled(owner: Long, enabled: Boolean): Boolean = publisher.setEnabled(owner, enabled)

    @JvmStatic
    fun setSong(owner: Long, id: String?, title: String?, artist: String?, durationMs: Long, document: String?): Boolean {
        if (id == null || title == null || artist == null || !publisher.isEnabledOwner(owner)) return false
        return publisher.setSong(owner, LyriconDocument.song(id, title, artist, durationMs, document))
    }

    @JvmStatic
    fun clearSong(owner: Long): Boolean = publisher.setSong(owner, null)

    @JvmStatic
    fun setPlayback(owner: Long, playing: Boolean, positionMs: Long): Boolean =
        publisher.setPlayback(owner, LyriconPlayback(playing, positionMs))
}

/** No messenger or handler of its own. Only an explicit enable may acquire ownership. */
internal class LyriconMethods(private val context: Context) {
    private var owner = 0L

    fun detach() {
        if (owner != 0L) LyriconHost.detach(owner)
        owner = 0L
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        val accepted = when (call.method) {
            "lyricon.isSupported" -> return result.success(LyriconHost.isSupported())
            "lyricon.setEnabled" -> {
                val enabled = call.arguments as? Boolean ?: return invalid(result)
                if (owner == 0L && enabled) owner = LyriconHost.attach(context)
                if (!enabled && owner == 0L) true else LyriconHost.setEnabled(owner, enabled)
            }
            "lyricon.setSong" -> {
                if (!LyriconHost.publisher.isEnabledOwner(owner)) return unavailable(result)
                val args = call.arguments
                if (args == null) LyriconHost.clearSong(owner) else {
                    val song = LyriconDocument.fromChannel(args) ?: return invalid(result)
                    LyriconHost.publisher.setSong(owner, song)
                }
            }
            "lyricon.setPlayback" -> {
                val sample = LyriconPayload.playback(call.arguments) ?: return invalid(result)
                LyriconHost.setPlayback(owner, sample.playing, sample.positionMs)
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
