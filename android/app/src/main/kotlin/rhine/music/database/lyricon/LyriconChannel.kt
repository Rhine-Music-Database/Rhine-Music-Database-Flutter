package rhine.music.database.lyricon

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.proify.lyricon.lyric.model.Song
import io.github.proify.lyricon.provider.ConnectionListener
import io.github.proify.lyricon.provider.ConnectionStatus
import io.github.proify.lyricon.provider.LyriconFactory
import io.github.proify.lyricon.provider.LyriconProvider
import java.util.concurrent.Executors

/** Channel install, uninstall, and method dispatch run on Flutter’s platform thread. */
internal class LyriconChannel private constructor(messenger: BinaryMessenger, private val owner: Long) {
    private val channel = MethodChannel(messenger, CHANNEL)

    fun uninstall() {
        if (active !== this) return // Even two hosts on one messenger have distinct owners.
        active = null
        LyriconHost.publisher.detach(owner)
        channel.setMethodCallHandler(null)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (active !== this) {
            result.success(null)
            return
        }
        when (call.method) {
            "setEnabled" -> {
                val enabled = call.arguments as? Boolean ?: return invalid(result)
                LyriconHost.publisher.setEnabled(owner, enabled)
            }
            "setSong" -> {
                if (!LyriconHost.publisher.isEnabledOwner(owner)) {
                    result.success(null)
                    return
                }
                val args = call.arguments
                val song = if (args == null) null else LyriconPayload.song(args) ?: return invalid(result)
                LyriconHost.publisher.setSong(owner, song)
            }
            "setPlayback" -> {
                val sample = LyriconPayload.playback(call.arguments) ?: return invalid(result)
                LyriconHost.publisher.setPlayback(owner, sample)
            }
            else -> {
                result.notImplemented()
                return
            }
        }
        // Receipt only: Binder/registration work never blocks Flutter’s result or player.
        result.success(null)
    }

    private fun invalid(result: MethodChannel.Result) {
        result.error("invalid_arguments", "Invalid Lyricon payload", null)
    }

    companion object {
        private const val CHANNEL = "rhine.music.database/lyricon"
        private var active: LyriconChannel? = null

        fun install(messenger: BinaryMessenger, context: Context): LyriconChannel {
            active?.uninstall()
            val installed = LyriconChannel(messenger, LyriconHost.attach(context))
            active = installed
            installed.channel.setMethodCallHandler(installed::handle)
            return installed
        }
    }
}

internal object LyriconHost {
    val publisher = LyriconPublisher(Executors.newSingleThreadExecutor { task ->
        Thread(task, "RhineLyricon")
    })

    fun attach(context: Context): Long {
        val application = context.applicationContext
        return publisher.attach { listener -> SdkLyriconSink(application, listener) }
    }
}

private class SdkLyriconSink(context: Context, callback: (LyriconConnection) -> Unit) : LyriconSink {
    private val provider = LyriconFactory.createProvider(context)
    private val connectionListener = object : ConnectionListener {
        override fun onConnected(provider: LyriconProvider) = ready(provider)
        override fun onReconnected(provider: LyriconProvider) = ready(provider)
        override fun onConnectTimeout(provider: LyriconProvider) = Unit // SDK retries with backoff.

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

    override fun register() {
        // 0.1.85 autoSync replays stale playing/position even after setSong(null),
        // and runs its Binder calls on main. Replay our guarded snapshot on the worker instead.
        provider.autoSync = false
        provider.service.addConnectionListener(connectionListener)
        provider.register()
    }

    override fun registerAfterRemoteLoss() {
        // SDK retries failed registration and listens for boot, but a plain Binder death
        // does not schedule a new attempt. Do not race an already-started SDK registration.
        if (provider.service.connectionStatus == ConnectionStatus.DISCONNECTED_REMOTE) provider.register()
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
