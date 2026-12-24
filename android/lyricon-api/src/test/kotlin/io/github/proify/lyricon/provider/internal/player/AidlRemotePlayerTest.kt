package io.github.proify.lyricon.provider.internal.player

import io.github.proify.lyricon.provider.IRemotePlayer
import java.lang.reflect.Proxy
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class AidlRemotePlayerTest {
    private fun remote(call: (String) -> Unit = {}): IRemotePlayer = Proxy.newProxyInstance(
        IRemotePlayer::class.java.classLoader, arrayOf(IRemotePlayer::class.java),
    ) { _, method, _ ->
        call(method.name)
        null
    } as IRemotePlayer

    @Test
    fun missingMappingAndFailedCommandsPropagateThroughPlayer() {
        val channel = AidlRemotePlayer()
        val player = ReplayingPlayer(channel)
        channel.isSendingEnabled = true
        channel.attachPlayer(remote()) // Binder present, getPositionMemory returned null.
        assertFalse(player.setPosition(42))
        assertTrue(player.seekTo(42))
        channel.attachPlayer(remote { error("private song text") })
        assertFalse(player.setPosition(42))
        assertFalse(player.setSong(null))
        assertFalse(player.setPlaybackState(true))
        assertFalse(player.seekTo(42))
    }

    @Test
    fun onlyCompletedWritesCountAndEachMappingIsReleasedOnce() {
        val short = ByteBuffer.allocate(1)
        val valid = ByteBuffer.allocate(Long.SIZE_BYTES)
        val released = mutableListOf<ByteBuffer>()
        var buffer = short
        val channel = AidlRemotePlayer({ buffer }, { released.add(it) })
        val binder = remote()
        channel.attachPlayer(binder)
        channel.isSendingEnabled = true
        assertFalse(channel.setPosition(100))
        buffer = valid
        channel.attachPlayer(binder)
        assertTrue(channel.setPosition(100))
        assertEquals(100L, valid.getLong(0))
        channel.isSendingEnabled = false
        assertFalse(channel.setPosition(500))
        assertEquals(100L, valid.getLong(0))
        channel.isSendingEnabled = true
        assertTrue(channel.setPosition(-1))
        assertEquals(0L, valid.getLong(0))
        channel.attachPlayer(null)
        channel.attachPlayer(null)
        assertFalse(channel.setPosition(1))
        assertEquals(2, released.size)
        assertSame(short, released[0])
        assertSame(valid, released[1])
    }

    @Test
    fun unavailableMappingCanRecoverWithoutChangingTheConnection() {
        val valid = ByteBuffer.allocate(Long.SIZE_BYTES)
        var attempts = 0
        val channel = AidlRemotePlayer({ if (++attempts < 3) null else valid }, {})
        channel.isSendingEnabled = true
        channel.attachPlayer(remote())
        assertFalse(channel.setPosition(11))
        assertTrue(channel.setPosition(22))
        assertTrue(channel.setPosition(33))
        assertEquals(3, attempts)
        assertEquals(33L, valid.getLong(0))
    }

    @Test
    fun slowMappingCannotOverwriteAReconnectToTheSameBinder() {
        val started = CountDownLatch(1)
        val finish = CountDownLatch(1)
        val stale = ByteBuffer.allocate(Long.SIZE_BYTES)
        val current = ByteBuffer.allocate(Long.SIZE_BYTES)
        val released = mutableListOf<ByteBuffer>()
        val channel = AidlRemotePlayer({
            if (started.count == 0L) current else {
                started.countDown()
                check(finish.await(5, TimeUnit.SECONDS))
                stale
            }
        }, { released.add(it) })
        val binder = remote()
        channel.isSendingEnabled = true
        val first = FutureTask { channel.attachPlayer(binder) }
        Thread(first).start()
        try {
            assertTrue(started.await(5, TimeUnit.SECONDS))
            channel.attachPlayer(binder)
        } finally {
            finish.countDown()
            first.get(5, TimeUnit.SECONDS)
        }
        assertSame(stale, released.single())
        assertTrue(channel.setPosition(123))
        assertEquals(123L, current.getLong(0))
        assertEquals(0L, stale.getLong(0))
    }

    @Test
    fun commandCompletingOnAnOldConnectionDoesNotReportSuccess() {
        val channel = AidlRemotePlayer()
        val binder = remote { if (it == "seekTo") channel.attachPlayer(null) }
        channel.attachPlayer(binder)
        channel.isSendingEnabled = true
        assertFalse(ReplayingPlayer(channel).seekTo(300))
    }
}
