package rhine.music.database.lite

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.media.AudioFormat
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.mossapps.flick.MainActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import rhine.music.database.lite.MainActivity as LiteMainActivity
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.roundToInt

internal fun uac2NativeDsdCarrierRate(wireFrameRate: Int, subslotSize: Int): Int =
    wireFrameRate * subslotSize.coerceIn(1, 4)

internal fun soundExDacOutputSupported(
    sampleRate: Int,
    bitDepth: Int,
    channels: Int,
    isDop: Boolean = false,
    isNativeDsd: Boolean = false,
): Boolean =
    !isDop &&
        !isNativeDsd &&
        channels == 2 &&
        sampleRate >= 48_000 &&
        bitDepth >= 24

internal fun uac2PermissionCallbackTarget(
    callbackRequestId: Int,
    pendingRequestId: Int?,
    expiredRequestIds: Set<Int>,
): Boolean =
    pendingRequestId == callbackRequestId || callbackRequestId in expiredRequestIds

internal fun uac2CanJoinAutoPermissionRequest(
    requestedDeviceName: String,
    autoPermissionDeviceName: String?,
    hasActiveTimeout: Boolean,
): Boolean =
    requestedDeviceName == autoPermissionDeviceName && hasActiveTimeout

internal fun uac2AutoPermissionBlocksDifferentDevice(
    requestedDeviceName: String,
    autoPermissionDeviceName: String?,
    hasActiveTimeout: Boolean,
): Boolean =
    requestedDeviceName != autoPermissionDeviceName && hasActiveTimeout

internal fun uac2RouteFailureHoldsInterface(
    hasConnection: Boolean,
    hasPendingReleaseConnection: Boolean,
): Boolean =
    hasConnection || hasPendingReleaseConnection

internal fun uac2HardwareMuteTarget(
    volumeFraction: Double,
    systemMuted: Boolean,
    explicitHardwareMute: Boolean?,
): Boolean = explicitHardwareMute ?: (volumeFraction <= 0.0 || systemMuted)

internal class FlickUac2Backend(
    messenger: BinaryMessenger,
    private val contextProvider: () -> Context?,
) {
    private data class PendingPermission(
        val id: Int,
        val deviceName: String,
        val result: MethodChannel.Result,
    )

    private data class DirectConnection(
        val device: UsbDevice,
        val connection: UsbDeviceConnection,
        val interfaces: List<UsbInterface>,
    )

    private data class UsbFormat(
        val sampleRate: Int,
        val bitDepth: Int,
        val channels: Int,
        val isDop: Boolean,
        val isNativeDsd: Boolean,
    )

    private data class DirectAltCapability(
        val formatTag: String,
        val bitResolution: Int,
        val channels: Int,
        val sampleRates: List<Int>,
    )

    private val channel = MethodChannel(messenger, CHANNEL)
    private val native = MainActivity()
    private val handler = Handler(Looper.getMainLooper())
    private var connection: DirectConnection? = null
    private var pendingPermission: PendingPermission? = null
    private val permissionReceivers = mutableMapOf<Int, BroadcastReceiver>()
    private val permissionTimeouts = mutableMapOf<Int, Runnable>()
    private val expiredPermissionRequestIds = mutableSetOf<Int>()
    private val expiredPermissionDeviceNames = mutableMapOf<Int, String>()
    private var autoPermissionReceiver: BroadcastReceiver? = null
    private var autoPermissionTimeout: Runnable? = null
    private var autoPermissionDeviceName: String? = null
    private val autoPermissionWaiters = mutableListOf<MethodChannel.Result>()
    private var hotplugReceiver: BroadcastReceiver? = null
    private var settings: Map<String, Any?> = emptyMap()
    private var selectedFormat: UsbFormat? = null
    private var playbackActive = false
    private var exclusiveLock = false
    private var killUsbOnQuit = true
    private var developerMode = false
    private var systemVolumeSync: Runnable? = null
    private var explicitHardwareMute: Boolean? = null
    private val volumeSyncWorker = Executors.newSingleThreadExecutor { task ->
        Thread(task, "lite-uac2-volume-sync").apply { isDaemon = true }
    }
    private val volumeSyncInFlight = AtomicBoolean(false)
    private var deferredDeactivate: Runnable? = null
    private var stoppingConnection: DirectConnection? = null
    private var deactivateRetryCount = 0
    private var stopFailureReason = ""
    private var adoptedRetainedConnection = false
    private var pendingRetainedDiscard: PendingRetainedDiscard? = null
    @Volatile
    private var nativeReady = false

    fun attach() {
        resumePendingRelease()
        adoptRetainedConnection()
        registerHotplugReceiver()
        maybeRequestConnectedDevicePermission()
        startSystemVolumeSync()
        notifyChange("attached")
    }

    fun markNativeReady() {
        nativeReady = true
        pendingRetainedDiscard?.let(::startRetainedDiscard)
        if (stoppingConnection != null && deferredDeactivate == null) deactivate()
        reregisterAdoptedConnection()
    }

    fun detach() {
        cleanupPermission()
        cleanupAutoPermission()
        unregisterHotplugReceiver()
        stopSystemVolumeSync()
        volumeSyncWorker.shutdownNow()
        if (killUsbOnQuit) {
            pendingRetainedDiscard?.let(::startRetainedDiscard)
            deactivate()
        } else {
            retainConnectionForNextAttach()
        }
        channel.setMethodCallHandler(null)
    }

    private fun adoptRetainedConnection() {
        if (connection != null) return
        val active = retainedConnection ?: return
        val retainedFormatValue = retainedFormat
        val retainedSettingsValue = retainedSettings
        val stopping = retainedStopping
        retainedConnection = null
        retainedFormat = null
        retainedSettings = emptyMap()
        retainedStopping = false

        val context = contextProvider()
        val manager = context?.getSystemService(Context.USB_SERVICE) as? UsbManager
        val devicePresent = manager?.deviceList?.get(active.device.deviceName)
            ?.let { manager.hasPermission(it) } == true
        if (!devicePresent) {
            val discard = PendingRetainedDiscard(
                active = active,
                format = retainedFormatValue,
                settings = retainedSettingsValue,
            )
            if (nativeReady) {
                startRetainedDiscard(discard)
            } else {
                pendingRetainedDiscard = discard
            }
            return
        }

        connection = active
        selectedFormat = retainedFormatValue
        settings = retainedSettingsValue
        killUsbOnQuit = retainedSettingsValue["killUsbOnQuit"] != false
        playbackActive = false
        adoptedRetainedConnection = true
        if (stopping) {
            stoppingConnection = active
            stopFailureReason = "保留的 Flick USB 会话仍未停止"
        }
    }

    private fun resumePendingRelease() {
        if (connection != null) return
        val active = pendingReleaseConnection ?: return
        pendingReleaseConnection = null
        connection = active
        playbackActive = false
        stoppingConnection = active
        stopFailureReason = "继续释放上一次退出时未停止的 Flick USB 会话"
        if (nativeReady) deactivate()
    }

    private fun reregisterAdoptedConnection() {
        if (!nativeReady || !adoptedRetainedConnection) return
        val active = connection ?: return
        if (stoppingConnection === active) return
        try {
            val alreadyRegistered = nativeDirectRegistered() ?: false
            if (!alreadyRegistered) {
                val registered = native.nativeRegisterRustDirectUsbDevice(
                    active.connection.fileDescriptor,
                    active.device.vendorId,
                    active.device.productId,
                    safeProductName(active.device),
                    active.device.deviceName,
                    active.interfaces.map { it.id }.toIntArray(),
                )
                check(registered) { "Flick Rust rejected retained direct USB registration" }
            }
            applyNativeFormat(active, settings)
            val exclusiveRequested = settings["bitPerfect"] == true
            val exclusiveApplied = setExclusiveLock(exclusiveRequested)
            if (exclusiveRequested && !exclusiveApplied) {
                error("Flick Rust rejected retained USB exclusive mode")
            }
            adoptedRetainedConnection = false
            notifyChange("retained-reregistered")
        } catch (error: Exception) {
            Log.w(TAG, "Failed to restore retained UAC2 registration", error)
            adoptedRetainedConnection = false
            runCatching { native.nativeClearRustDirectUsbPlayback() }
            deactivate()
        }
    }

    private fun retainConnectionForNextAttach() {
        pendingRetainedDiscard?.let { discard ->
            pendingRetainedDiscard = null
            retainedConnection = discard.active
            retainedFormat = discard.format
            retainedSettings = discard.settings
            retainedStopping = true
            connection = null
            selectedFormat = null
            playbackActive = false
            adoptedRetainedConnection = false
            stoppingConnection = null
            return
        }
        val active = connection ?: return
        deferredDeactivate?.let(handler::removeCallbacks)
        deferredDeactivate = null
        retainedConnection = active
        retainedFormat = selectedFormat
        retainedSettings = settings
        retainedStopping = stoppingConnection === active
        connection = null
        selectedFormat = null
        playbackActive = false
        adoptedRetainedConnection = false
        stoppingConnection = null
    }

    private data class PendingRetainedDiscard(
        val active: DirectConnection,
        val format: UsbFormat?,
        val settings: Map<String, Any?>,
    )

    private fun startRetainedDiscard(discard: PendingRetainedDiscard) {
        if (pendingRetainedDiscard === discard) pendingRetainedDiscard = null
        if (connection != null) return
        connection = discard.active
        selectedFormat = discard.format
        settings = discard.settings
        adoptedRetainedConnection = false
        deactivate()
    }

    /**
     * 每 250ms 把系统媒体音量百分比镜像到 DAC 硬件音量。
     *
     * 直连 USB 绕过了 Android 混音器，音量键改的系统音量不再影响 DAC 输出；
     * 这个循环让硬件音量持续跟随系统媒体音量。它刻意不检查 exclusiveLock 或
     * 播放状态：只要直连 FD 还注册着就写入，未接入或无硬件音量时原生调用
     * 自行返回失败，循环本身保持运行。
     */
    private fun startSystemVolumeSync() {
        stopSystemVolumeSync()
        val task =
            object : Runnable {
                override fun run() {
                    syncDacToSystemVolume()
                    handler.postDelayed(this, SYSTEM_VOLUME_SYNC_INTERVAL_MS)
                }
            }
        systemVolumeSync = task
        handler.post(task)
    }

    private fun stopSystemVolumeSync() {
        systemVolumeSync?.let(handler::removeCallbacks)
        systemVolumeSync = null
    }

    private fun syncDacToSystemVolume() {
        val context = contextProvider() ?: return
        val manager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return
        val max = manager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        val fraction =
            manager.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max
        val systemMuted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            manager.isStreamMute(AudioManager.STREAM_MUSIC)
        } else {
            false
        }
        val hardwareMute = uac2HardwareMuteTarget(
            fraction,
            systemMuted,
            explicitHardwareMute,
        )
        if (connection == null || stoppingConnection != null) return
        if (!volumeSyncInFlight.compareAndSet(false, true)) return
        try {
            volumeSyncWorker.execute {
                try {
                    val generation =
                        runCatching {
                            MainActivity.nativeGetRustDirectUsbHardwareVolumeGeneration(true)
                        }.getOrDefault(-1)
                    if (generation < 0) return@execute
                    runCatching {
                        native.nativeSetRustDirectUsbHardwareVolume(
                            fraction,
                            generation,
                            false,
                        )
                    }
                    runCatching {
                        native.nativeSetRustDirectUsbHardwareMute(hardwareMute, generation)
                    }
                } finally {
                    volumeSyncInFlight.set(false)
                }
            }
        } catch (error: Exception) {
            volumeSyncInFlight.set(false)
            Log.w(TAG, "Failed to schedule UAC2 hardware volume sync", error)
        }
    }

    fun listDevices(): List<Map<String, Any?>> {
        resumePendingRelease()
        val context = contextProvider() ?: return emptyList()
        val usbManager = context.getSystemService(Context.USB_SERVICE) as? UsbManager
            ?: return emptyList()
        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        val capabilities = nativeCapabilities()
        val systemMax = audioManager
            ?.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
            ?.coerceAtLeast(1)
        val systemVolume = audioManager?.getStreamVolume(AudioManager.STREAM_MUSIC)
        val directHardwareVolume = activeConnectionUsable() &&
            runCatching { native.nativeHasRustDirectUsbHardwareVolume() }.getOrDefault(false)

        return usbManager.deviceList.values
            .filter(::isLikelyUac2Device)
            .sortedBy { it.deviceName }
            .map { device ->
                val isActive = connection?.device?.deviceName == device.deviceName
                val routeDevice = matchingAudioDevice(audioManager, device)
                val altFormats: List<Map<String, Any?>> = if (isActive) {
                    capabilities?.altSettings
                        ?.filter { it.formatTag == "PCM" }
                        ?.flatMap { alt ->
                            alt.sampleRates.map { rate ->
                                mapOf(
                                    "sampleRate" to rate,
                                    "bitDepth" to alt.bitResolution,
                                    "channels" to alt.channels,
                                    "isDop" to false,
                                    "isNativeDsd" to false,
                                )
                            }
                        }
                        .orEmpty()
                } else {
                    emptyList()
                }
                val supportedRates = if (isActive && capabilities?.sampleRates?.isNotEmpty() == true) {
                    capabilities.sampleRates
                } else {
                    routeDevice?.sampleRates?.toList()?.filter { it > 0 }.orEmpty()
                }.ifEmpty { listOf(48000) }
                val supportedDepths = if (isActive && capabilities?.bitDepths?.isNotEmpty() == true) {
                    capabilities.bitDepths
                } else {
                    routeDevice?.encodings
                        ?.toList()
                        ?.mapNotNull(::bitDepthForEncoding)
                        ?.distinct()
                        .orEmpty()
                }.ifEmpty { listOf(24) }
                val channels = if (isActive && capabilities?.channels?.isNotEmpty() == true) {
                    capabilities.channels.maxOrNull() ?: 2
                } else {
                    routeDevice?.channelCounts?.maxOrNull()?.toInt() ?: 2
                }
                val volume = when {
                    isActive && directHardwareVolume ->
                        runCatching { native.nativeGetRustDirectUsbHardwareVolume() }.getOrNull()
                            ?.takeIf { it.isFinite() }
                    systemMax != null && systemVolume != null ->
                        (systemVolume.toDouble() / systemMax).coerceIn(0.0, 1.0)
                    else -> null
                }
                val formats = if (altFormats.isNotEmpty()) {
                    altFormats.distinct()
                } else {
                    buildList {
                        for (rate in supportedRates) {
                            for (depth in supportedDepths) {
                                add(
                                    mapOf(
                                        "sampleRate" to rate,
                                        "bitDepth" to depth,
                                        "channels" to channels,
                                        "isDop" to false,
                                        "isNativeDsd" to false,
                                    ),
                                )
                            }
                        }
                    }
                }
                mapOf(
                    "id" to device.deviceName,
                    "name" to safeProductName(device),
                    "manufacturer" to safeManufacturer(device),
                    "productName" to safeProductName(device),
                    "serial" to safeSerial(device),
                    "vendorId" to device.vendorId,
                    "productId" to device.productId,
                    "deviceType" to if (device.deviceClass == UsbConstants.USB_CLASS_AUDIO) {
                        "UAC2"
                    } else {
                        "USB DAC"
                    },
                    "isExternal" to true,
                    "sampleRates" to supportedRates,
                    "bitDepths" to supportedDepths,
                    "channels" to channels,
                    "formats" to formats,
                    "volumeFraction" to volume,
                    "volumeMode" to if (directHardwareVolume) "hardware" else "system",
                    "muted" to (
                        audioManager?.isStreamMute(AudioManager.STREAM_MUSIC) == true ||
                            (
                                isActive && directHardwareVolume &&
                                    runCatching { native.nativeGetRustDirectUsbHardwareMute() }
                                        .getOrDefault(-1) == 1
                                )
                        ),
                    "active" to isActive,
                    "hasPermission" to usbManager.hasPermission(device),
                )
            }
    }

    fun requestPermission(deviceId: String?, result: MethodChannel.Result) {
        if (deviceId.isNullOrBlank()) {
            result.error("INVALID_ARGUMENT", "deviceId is required", null)
            return
        }
        val context = contextProvider()
        val usbManager = context?.getSystemService(Context.USB_SERVICE) as? UsbManager
        val device = usbManager?.deviceList?.get(deviceId)
        if (context == null || usbManager == null || device == null) {
            result.success(false)
            return
        }
        if (usbManager.hasPermission(device)) {
            cleanupExpiredPermission()
            result.success(true)
            return
        }
        if (pendingPermission != null) {
            result.error(
                "USB_PERMISSION_PENDING",
                "Another USB permission request is pending",
                null,
            )
            return
        }
        if (autoPermissionReceiver != null) {
            if (
                uac2CanJoinAutoPermissionRequest(
                    deviceId,
                    autoPermissionDeviceName,
                    autoPermissionTimeout != null,
                )
            ) {
                autoPermissionWaiters += result
                scheduleAutoPermissionTimeout()
                return
            }
            if (
                uac2AutoPermissionBlocksDifferentDevice(
                    deviceId,
                    autoPermissionDeviceName,
                    autoPermissionTimeout != null,
                )
            ) {
                result.error(
                    "USB_PERMISSION_PENDING",
                    "Another USB permission request is pending",
                    null,
                )
                return
            }
            // The automatic request timed out but its receiver was retained for
            // a late answer. A new user action must issue a fresh system request
            // instead of waiting forever on that expired PendingIntent.
            finishAutoPermission(false)
        }
        // A fresh user request supersedes any timed-out dialog callbacks. Drop
        // their receivers so repeated retries cannot accumulate registrations.
        cleanupExpiredPermission()
        val request = PendingPermission(nextPermissionRequestId(), deviceId, result)
        pendingPermission = request
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action != ACTION_USB_PERMISSION) return
                if (intent.getIntExtra(EXTRA_REQUEST_ID, -1) != request.id) return
                if (usbDeviceFromIntent(intent)?.deviceName != deviceId) return
                val allowed =
                    intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false) &&
                        usbManager.deviceList[deviceId]?.let(usbManager::hasPermission) == true
                if (uac2PermissionCallbackTarget(
                        request.id,
                        pendingPermission?.id,
                        expiredPermissionRequestIds,
                    )
                ) {
                    finishPermissionRegistration(allowed, request.id)
                }
            }
        }
        permissionReceivers[request.id] = receiver
        val filter = IntentFilter(ACTION_USB_PERMISSION)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(
                    receiver,
                    filter,
                    Context.RECEIVER_NOT_EXPORTED,
                )
            } else {
                @Suppress("DEPRECATION")
                context.registerReceiver(receiver, filter)
            }
            val requestIntent = Intent(ACTION_USB_PERMISSION)
                .setPackage(context.packageName)
                .putExtra(EXTRA_REQUEST_ID, request.id)
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                request.id,
                requestIntent,
                PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_ONE_SHOT,
            )
            usbManager.requestPermission(device, pendingIntent)
            val timeout = Runnable {
                if (pendingPermission?.id == request.id) {
                    pendingPermission = null
                    expiredPermissionRequestIds += request.id
                    expiredPermissionDeviceNames[request.id] = deviceId
                    permissionTimeouts.remove(request.id)
                    request.result.success(false)
                    // Keep the receiver until the user answers; the system
                    // permission dialog may remain open beyond this deadline.
                    notifyChange("permission-timeout")
                }
            }
            permissionTimeouts[request.id] = timeout
            handler.postDelayed(timeout, 10_000L)
        } catch (error: Exception) {
            Log.w(TAG, "Failed to request USB permission", error)
            finishPermission(false)
        }
    }

    fun updateSettings(value: Map<String, Any?>) {
        storeSettings(value)
        connection?.let { active ->
            applyNativeFormat(active, value)
            setExclusiveLock(value["bitPerfect"] == true)
        }
    }

    private fun storeSettings(value: Map<String, Any?>) {
        settings = value
        killUsbOnQuit = value["killUsbOnQuit"] != false
        developerMode = value["developerDiagnostics"] == true
        runCatching { native.nativeSetRustDeveloperMode(developerMode) }
    }

    fun route(deviceId: String?, settingsValue: Map<String, Any?>?): Map<String, Any?> {
        if (deviceId.isNullOrBlank()) {
            return mapOf("error" to "deviceId required", "active" to false)
        }
        // Apply settings to the routed device after activation. Applying them to
        // the currently connected DAC first can reject an otherwise valid switch
        // when the old device does not support the new device's format.
        storeSettings(settingsValue.orEmpty())
        return try {
            activate(deviceId)
        } catch (error: Exception) {
            Log.w(TAG, "Failed to route direct USB DAC", error)
            routeFailureStatus(deviceId, error)
        }
    }

    private fun routeFailureStatus(
        deviceId: String,
        error: Exception,
    ): Map<String, Any?> {
        val active = connection ?: pendingReleaseConnection
        val failure = error.message ?: error.javaClass.simpleName
        if (
            !uac2RouteFailureHoldsInterface(
                connection != null,
                pendingReleaseConnection != null,
            )
        ) {
            return mapOf(
                "deviceId" to deviceId,
                "connected" to false,
                "active" to false,
                "state" to "error",
                "error" to failure,
                "directUsbRegistered" to false,
                "usbInterfaceClaimed" to false,
                "externalRoute" to false,
            )
        }
        val held = checkNotNull(active)
        val registered = nativeDirectRegistered()
            ?: (connection === held && stoppingConnection !== held)
        return mapOf(
            "deviceId" to held.device.deviceName,
            "connected" to true,
            "active" to false,
            "state" to "error",
            "routeLabel" to "${safeProductName(held.device)} · Flick USB 直传",
            "error" to failure,
            "directUsbRegistered" to registered,
            "usbInterfaceClaimed" to true,
            "externalRoute" to registered,
        )
    }

    fun clearRoute(): Map<String, Any?> {
        val released = deactivate()
        if (!released) {
            return mapOf(
                "deviceId" to connection?.device?.deviceName.orEmpty(),
                "connected" to true,
                "active" to true,
                "state" to "error",
                "error" to "等待 Flick USB 会话停止，暂未释放设备",
                "directUsbRegistered" to true,
                "usbInterfaceClaimed" to true,
                "externalRoute" to true,
            )
        }
        return mapOf(
            "deviceId" to "",
            "connected" to false,
            "active" to false,
            "state" to "idle",
            "routeLabel" to "系统默认输出",
            "directUsbRegistered" to false,
            "usbInterfaceClaimed" to false,
            "externalRoute" to false,
        )
    }

    fun diagnostics(): Map<String, Any?> = mapOf(
        "settings" to settings,
        "activeDeviceId" to connection?.device?.deviceName,
        "activeDeviceName" to connection?.device?.let(::safeProductName),
        "playbackActive" to playbackActive,
        "exclusiveLock" to exclusiveLock,
        "selectedFormat" to selectedFormat?.let {
            mapOf(
                "sampleRate" to it.sampleRate,
                "bitDepth" to it.bitDepth,
                "channels" to it.channels,
                "isDop" to it.isDop,
                "isNativeDsd" to it.isNativeDsd,
            )
        },
        "rust" to readNativeDebugJson(),
    )

    fun status(): Map<String, Any?> {
        resumePendingRelease()
        val active = connection ?: return mapOf(
            "deviceId" to "",
            "connected" to false,
            "active" to false,
            "state" to "idle",
            "routeLabel" to "系统默认输出",
            "directUsbRegistered" to false,
            "usbInterfaceClaimed" to false,
            "externalRoute" to false,
        )
        return activeStatus(
            active,
            state = if (playbackActive) "streaming" else "connected",
        )
    }

    fun isDacExclusiveActive(): Boolean {
        val active = connection ?: return false
        if (stoppingConnection === active) return false
        if (nativeDirectRegistered() == false) return false
        val format = nativeCurrentFormat() ?: selectedFormat ?: return false
        return soundExDacOutputSupported(
            format.sampleRate,
            format.bitDepth,
            format.channels,
            format.isDop,
            format.isNativeDsd,
        )
    }

    fun setPlaybackActive(active: Boolean): Boolean {
        playbackActive = active
        return true
    }

    fun setExclusiveMode(enabled: Boolean): Boolean {
        if (!activeConnectionUsable()) return false
        val applied = setExclusiveLock(enabled)
        return applied
    }

    fun setVolume(
        volume: Double?,
        hardwareOnly: Boolean,
        sliderCurve: Boolean,
    ): Boolean {
        if (volume == null || !volume.isFinite() || volume !in 0.0..1.0) {
            return false
        }
        val hardware = activeConnectionUsable() && hasHardwareVolume()
        if (hardware) {
            val generation = runCatching {
                MainActivity.nativeGetRustDirectUsbHardwareVolumeGeneration(true)
            }.getOrDefault(-1)
            if (generation < 0) return false
            return runCatching {
                native.nativeSetRustDirectUsbHardwareVolume(volume, generation, sliderCurve)
            }.getOrDefault(false)
        }
        if (hardwareOnly) return false
        val context = contextProvider() ?: return false
        val manager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return false
        val max = manager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        manager.setStreamVolume(
            AudioManager.STREAM_MUSIC,
            (volume * max).roundToInt().coerceIn(0, max),
            0,
        )
        return true
    }

    fun getVolume(hardwareOnly: Boolean): Double? {
        if (activeConnectionUsable() && hasHardwareVolume()) {
            return runCatching { native.nativeGetRustDirectUsbHardwareVolume() }
                .getOrNull()
                ?.takeIf { it.isFinite() }
        }
        if (hardwareOnly) return null
        val context = contextProvider() ?: return null
        val manager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return null
        val max = manager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        return manager.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max
    }

    fun setMuted(muted: Boolean, hardwareOnly: Boolean): Boolean {
        if (activeConnectionUsable() && hasHardwareVolume()) {
            val generation = runCatching {
                MainActivity.nativeGetRustDirectUsbHardwareVolumeGeneration(true)
            }.getOrDefault(-1)
            if (generation < 0) return false
            val previous = explicitHardwareMute
            explicitHardwareMute = muted
            val applied = runCatching {
                native.nativeSetRustDirectUsbHardwareMute(muted, generation)
            }.getOrDefault(false)
            if (!applied) explicitHardwareMute = previous
            return applied
        }
        if (hardwareOnly) return false
        val context = contextProvider() ?: return false
        val manager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return false
        return runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                manager.adjustStreamVolume(
                    AudioManager.STREAM_MUSIC,
                    if (muted) AudioManager.ADJUST_MUTE else AudioManager.ADJUST_UNMUTE,
                    0,
                )
            } else {
                return false
            }
            true
        }.getOrDefault(false)
    }

    fun getMuted(hardwareOnly: Boolean): Boolean? {
        if (activeConnectionUsable() && hasHardwareVolume()) {
            return when (
                runCatching { native.nativeGetRustDirectUsbHardwareMute() }
                    .getOrDefault(-1)
            ) {
                1 -> true
                0 -> false
                else -> null
            }
        }
        if (hardwareOnly) return null
        val context = contextProvider() ?: return null
        val manager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return null
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            manager.isStreamMute(AudioManager.STREAM_MUSIC)
        } else {
            null
        }
    }

    private fun activate(deviceName: String): Map<String, Any?> {
        resumePendingRelease()
        val context = contextProvider() ?: error("Activity unavailable")
        val usbManager = context.getSystemService(Context.USB_SERVICE) as? UsbManager
            ?: error("USB service unavailable")
        val device = usbManager.deviceList[deviceName]
            ?: error("USB device not found: $deviceName")
        if (!usbManager.hasPermission(device)) {
            error("USB permission unavailable for $deviceName")
        }
        if (connection?.device?.deviceName == deviceName) {
            if (stoppingConnection === connection) {
                if (deferredDeactivate == null) {
                    deactivate()
                    if (connection == null) return activate(deviceName)
                }
                return activeStatus(connection!!, state = "error")
            }
            applyNativeFormat(connection!!, settings)
            val exclusiveRequested = settings["bitPerfect"] == true
            val exclusiveApplied = setExclusiveLock(exclusiveRequested)
            if (exclusiveRequested && !exclusiveApplied) {
                error("Flick Rust rejected USB exclusive mode")
            }
            playbackActive = true
            return activeStatus(connection!!, state = "streaming")
        }
        if (connection != null && !deactivate()) {
            error("Previous Flick USB session is still stopping")
        }
        explicitHardwareMute = null

        val opened = usbManager.openDevice(device)
            ?: error("Failed to open USB device $deviceName")
        val fileDescriptor = opened.fileDescriptor
        if (fileDescriptor < 0) {
            opened.close()
            error("USB device returned an invalid file descriptor")
        }
        val claimed = mutableListOf<UsbInterface>()
        var pendingConnection: DirectConnection? = null
        try {
            val interfaces = findPlaybackInterfaces(opened, device)
            for (usbInterface in interfaces) {
                check(opened.claimInterface(usbInterface, true)) {
                    "Could not claim USB audio interface ${usbInterface.id} on ${safeProductName(device)}"
                }
                claimed += usbInterface
            }
            val registered = native.nativeRegisterRustDirectUsbDevice(
                fileDescriptor,
                device.vendorId,
                device.productId,
                safeProductName(device),
                deviceName,
                interfaces.map { it.id }.toIntArray(),
            )
            check(registered) { "Flick Rust rejected direct USB registration" }
            val active = DirectConnection(device, opened, interfaces)
            pendingConnection = active
            connection = active
            applyNativeFormat(active, settings)
            val exclusiveRequested = settings["bitPerfect"] == true
            val exclusiveApplied = setExclusiveLock(exclusiveRequested)
            if (exclusiveRequested && !exclusiveApplied) {
                error("Flick Rust rejected USB exclusive mode")
            }
            playbackActive = true
            notifyChange("activated")
            return activeStatus(active, state = "streaming")
        } catch (error: Exception) {
            val active = pendingConnection
            if (active != null && connection === active) {
                // Deactivation first asks Rust to stop and retains ownership
                // of the FD until the direct session has actually stopped.
                deactivate()
            } else {
                runCatching { native.nativeClearRustDirectUsbPlayback() }
                claimed.forEach { usbInterface ->
                    runCatching { opened.releaseInterface(usbInterface) }
                }
                runCatching { opened.close() }
            }
            throw error
        }
    }

    private fun deactivate(): Boolean {
        resumePendingRelease()
        val active = connection ?: return true
        if (stoppingConnection === active && deferredDeactivate != null) return false
        playbackActive = false
        selectedFormat = null
        stoppingConnection = active
        deactivateRetryCount = 0
        stopFailureReason = "等待 Flick USB 会话停止，暂未释放设备"
        runCatching { native.nativeSetRustDirectUsbLockEnabled(false) }
        runCatching { native.nativeClearRustDirectUsbPlayback() }
        deferredDeactivate?.let(handler::removeCallbacks)
        val stopped = runCatching {
            native.nativeWaitRustDirectUsbSessionStopped(0)
        }.getOrDefault(false)
        if (!stopped) {
            val retry = object : Runnable {
                override fun run() {
                    if (connection !== active) return
                    val ready = runCatching {
                        native.nativeWaitRustDirectUsbSessionStopped(0)
                    }.getOrDefault(false)
                    if (ready) {
                        releaseDirectConnection(active)
                    } else if (++deactivateRetryCount < DEACTIVATE_MAX_RETRIES) {
                        handler.postDelayed(this, DEACTIVATE_POLL_INTERVAL_MS)
                    } else {
                        if (deferredDeactivate === this) deferredDeactivate = null
                        stopFailureReason =
                            "Flick USB 会话在 $DEACTIVATE_TIMEOUT_MS ms 内未停止"
                        if (connection === active) {
                            pendingReleaseConnection = active
                            connection = null
                            selectedFormat = null
                            playbackActive = false
                            stoppingConnection = null
                            adoptedRetainedConnection = false
                        }
                        notifyChange("stop-timeout")
                    }
                }
            }
            deferredDeactivate = retry
            handler.postDelayed(retry, DEACTIVATE_POLL_INTERVAL_MS)
            return false
        }
        releaseDirectConnection(active)
        return true
    }

    private fun releaseDirectConnection(active: DirectConnection) {
        if (connection !== active) return
        deferredDeactivate?.let(handler::removeCallbacks)
        deferredDeactivate = null
        stoppingConnection = null
        deactivateRetryCount = 0
        stopFailureReason = ""
        adoptedRetainedConnection = false
        connection = null
        selectedFormat = null
        explicitHardwareMute = null
        if (pendingReleaseConnection === active) pendingReleaseConnection = null
        if (retainedConnection === active) retainedConnection = null
        retainedFormat = null
        retainedSettings = emptyMap()
        retainedStopping = false
        active.interfaces.forEach { usbInterface ->
            if (
                usbInterface.interfaceSubclass == USB_SUBCLASS_AUDIOSTREAMING &&
                usbInterface.alternateSetting == 0
            ) {
                runCatching { active.connection.setInterface(usbInterface) }
            }
            runCatching { active.connection.releaseInterface(usbInterface) }
        }
        runCatching { active.connection.close() }
        notifyChange("detached")
    }

    private fun applyNativeFormat(active: DirectConnection, values: Map<String, Any?>) {
        val format = chooseFormat(active.device, values)
        val accepted = native.nativeSetRustDirectUsbPlaybackFormat(
            format.sampleRate,
            format.bitDepth,
            format.channels,
            format.isDop,
            format.isNativeDsd,
        )
        check(accepted) {
            "Unsupported direct USB format ${format.sampleRate}Hz/${format.bitDepth}-bit/${format.channels}ch"
        }
        selectedFormat = format
    }

    private fun chooseFormat(
        device: UsbDevice,
        values: Map<String, Any?>,
    ): UsbFormat {
        val preference = values["formatPreference"] as? String ?: "highestQuality"
        if (preference == "custom") {
            return UsbFormat(
                sampleRate = intValue(values["customSampleRate"], 48000),
                bitDepth = intValue(values["customBitDepth"], 24),
                channels = intValue(values["customChannels"], 2),
                // DSD transport is controlled by the dedicated output mode.
                // The legacy custom flags remain persisted for compatibility,
                // but must not create a competing PCM/DSD request.
                isDop = false,
                isNativeDsd = false,
            )
        }
        if (preference == "compatibility") {
            return UsbFormat(
                sampleRate = 48000,
                bitDepth = 16,
                channels = 2,
                isDop = false,
                isNativeDsd = false,
            )
        }
        val capabilities = nativeCapabilities()
        val bestPcmAlt = capabilities?.altSettings
            ?.filter { it.formatTag == "PCM" }
            ?.maxWithOrNull(
                compareBy<DirectAltCapability> { it.sampleRates.maxOrNull() ?: 0 }
                    .thenBy { it.bitResolution }
                    .thenBy { it.channels },
            )
        val rates = capabilities?.sampleRates?.takeIf { it.isNotEmpty() }
            ?: matchingAudioDevice(
                contextProvider()?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager,
                device,
            )?.sampleRates?.toList()
            ?: listOf(48000)
        val depths = capabilities?.bitDepths?.takeIf { it.isNotEmpty() }
            ?: matchingAudioDevice(
                contextProvider()?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager,
                device,
            )?.encodings?.toList()?.mapNotNull(::bitDepthForEncoding)
            ?: listOf(24)
        return UsbFormat(
            sampleRate = bestPcmAlt?.sampleRates?.maxOrNull()
                ?: rates.maxOrNull()
                ?: 48000,
            bitDepth = bestPcmAlt?.bitResolution ?: depths.maxOrNull() ?: 24,
            channels = bestPcmAlt?.channels ?: capabilities?.channels?.maxOrNull() ?: 2,
            isDop = false,
            isNativeDsd = false,
        )
    }

    private fun activeStatus(active: DirectConnection, state: String): Map<String, Any?> {
        val format = nativeCurrentFormat() ?: selectedFormat
        val actualState = nativeDirectState(fallback = state)
        val hardware = hasHardwareVolume()
        val volume = if (hardware) {
            runCatching { native.nativeGetRustDirectUsbHardwareVolume() }
                .getOrNull()
                ?.takeIf { it.isFinite() }
        } else {
            getVolume(hardwareOnly = false)
        }
        return mapOf(
            "deviceId" to active.device.deviceName,
            "connected" to true,
            "active" to actualState.active,
            "state" to actualState.state,
            "routeLabel" to "${safeProductName(active.device)} · Flick USB 直传",
            "routeType" to "usb",
            "externallyRouted" to actualState.active,
            "externalRoute" to actualState.active,
            "directUsbRegistered" to actualState.registered,
            "usbInterfaceClaimed" to true,
            "preferredUsbDeviceDetected" to true,
            "volumeMode" to if (hardware) "hardware" else "system",
            "hasVolumeControl" to true,
            "volumeControlWritable" to true,
            "volumeFraction" to volume,
            "muted" to getMuted(hardwareOnly = false),
            "hardwareVolumeGeneration" to if (hardware) {
                runCatching {
                    MainActivity.nativeGetRustDirectUsbHardwareVolumeGeneration(true)
                }.getOrNull()
            } else {
                null
            },
            "currentFormat" to format?.let {
                mapOf(
                    "sampleRate" to it.sampleRate,
                    "bitDepth" to it.bitDepth,
                    "channels" to it.channels,
                    "isDop" to it.isDop,
                    "isNativeDsd" to it.isNativeDsd,
                )
            },
            "compatibilityNotice" to if (hardware) {
                "USB DAC 硬件音量可用；播放数据经 Flick UAC2 等时传输直出。"
            } else {
                "USB DAC 未暴露硬件音量，Flick 将使用系统媒体音量层。"
            },
            "warning" to actualState.warning,
            "error" to actualState.error,
        )
    }

    private data class DirectState(
        val state: String,
        val warning: String = "",
        val error: String = "",
        val active: Boolean = true,
        val registered: Boolean = true,
    )

    private fun nativeDirectState(fallback: String): DirectState {
        if (stoppingConnection != null) {
            return DirectState(
                state = "error",
                error = stopFailureReason,
                active = false,
            )
        }
        val root = nativeDebugRoot() ?: return DirectState(fallback)
        val direct = root.optJSONObject("direct_usb") ?: return DirectState(fallback)
        val registered = if (direct.has("registered")) {
            direct.optBoolean("registered", false)
        } else {
            true
        }
        if (!registered) {
            return DirectState(
                state = "error",
                error = "Flick USB native registration unavailable",
                active = false,
                registered = false,
            )
        }
        val engineState = direct.optString("engine_state").lowercase()
        val reason = direct.optString("engine_state_reason").takeIf { it.isNotBlank() }
        if (engineState == "error") {
            return DirectState(
                state = "error",
                error = reason ?: "Flick USB 直传失败",
                active = false,
            )
        }
        if (engineState == "fallback") {
            return DirectState(
                state = "error",
                warning = reason ?: "Flick USB 直传已回退到系统输出",
                active = false,
            )
        }
        val streamActive = if (direct.has("stream_active")) {
            direct.optBoolean("stream_active", false)
        } else {
            null
        }
        return when {
            streamActive == true -> DirectState("streaming")
            fallback == "streaming" -> DirectState("connected")
            else -> DirectState(fallback)
        }
    }

    private fun findPlaybackInterfaces(
        connection: UsbDeviceConnection,
        device: UsbDevice,
    ): List<UsbInterface> {
        val configurations = (0 until device.configurationCount).map(device::getConfiguration)
        val configuration = configurations.singleOrNull() ?: run {
            val value = ByteArray(1)
            val read = connection.controlTransfer(
                UsbConstants.USB_DIR_IN,
                0x08,
                0,
                0,
                value,
                1,
                500,
            )
            configurations.firstOrNull {
                read == 1 && it.id == (value[0].toInt() and 0xff)
            } ?: error("Could not read active USB configuration")
        }
        val audioInterfaces = (0 until configuration.interfaceCount)
            .map(configuration::getInterface)
            .filter { it.interfaceClass == UsbConstants.USB_CLASS_AUDIO }
        val control = audioInterfaces.filter {
            it.interfaceSubclass == USB_SUBCLASS_AUDIOCONTROL
        }
        val streaming = audioInterfaces
            .filter { it.interfaceSubclass == USB_SUBCLASS_AUDIOSTREAMING }
            .groupBy { it.id }
            .values
            .mapNotNull { alternates ->
                alternates.firstOrNull(::hasIsochronousOutput) ?: return@mapNotNull null
                alternates.firstOrNull { it.alternateSetting == 0 }
                    ?: alternates.first(::hasIsochronousOutput)
            }
        check(control.isNotEmpty() && streaming.isNotEmpty()) {
            "No UAC control and playback interfaces found"
        }
        return (control + streaming).distinctBy { it.id }
    }

    private fun hasIsochronousOutput(usbInterface: UsbInterface): Boolean =
        (0 until usbInterface.endpointCount).any { index ->
            val endpoint = usbInterface.getEndpoint(index)
            endpoint.direction == UsbConstants.USB_DIR_OUT &&
                endpoint.type == UsbConstants.USB_ENDPOINT_XFER_ISOC
        }

    private fun isLikelyUac2Device(device: UsbDevice): Boolean {
        if (device.deviceClass == UsbConstants.USB_CLASS_AUDIO) return true
        return (0 until device.interfaceCount).any { index ->
            val value = device.getInterface(index)
            value.interfaceClass == UsbConstants.USB_CLASS_AUDIO &&
                value.interfaceSubclass in setOf(
                    USB_SUBCLASS_AUDIOCONTROL,
                    USB_SUBCLASS_AUDIOSTREAMING,
                    USB_SUBCLASS_MIDISTREAMING,
                )
        }
    }

    private fun matchingAudioDevice(
        manager: AudioManager?,
        usb: UsbDevice?,
    ): android.media.AudioDeviceInfo? {
        if (manager == null || usb == null) return null
        val names = listOf(safeProductName(usb), safeManufacturer(usb)).map(::normalize)
        return manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            .filter {
                it.type == android.media.AudioDeviceInfo.TYPE_USB_DEVICE ||
                    it.type == android.media.AudioDeviceInfo.TYPE_USB_HEADSET
            }
            .firstOrNull { candidate ->
                val value = normalize(candidate.productName?.toString().orEmpty())
                names.any { it.isNotEmpty() && (value.contains(it) || it.contains(value)) }
            }
    }

    private fun nativeCapabilities(): DirectCapabilities? {
        val json = readNativeDebugJson() ?: return null
        return runCatching {
            val root = JSONObject(json)
            val direct = root.optJSONObject("direct_usb") ?: return null
            DirectCapabilities(
                sampleRates = direct.intList("supported_sample_rates"),
                bitDepths = direct.intList("supported_bit_depths"),
                channels = direct.intList("supported_channels"),
                altSettings = buildList {
                    val array = direct.optJSONArray("available_alt_settings")
                    for (index in 0 until (array?.length() ?: 0)) {
                        val item = array?.optJSONObject(index) ?: continue
                        add(
                            DirectAltCapability(
                                formatTag = item.optString("format_tag"),
                                bitResolution = item.optInt("bit_resolution", 0),
                                channels = item.optInt("channels", 0),
                                sampleRates = item
                                    .optJSONArray("sample_rates")
                                    ?.let { rates ->
                                        buildList {
                                            for (rateIndex in 0 until rates.length()) {
                                                val rate = rates.optInt(rateIndex, 0)
                                                if (rate > 0) add(rate)
                                            }
                                        }
                                    }
                                    .orEmpty(),
                            ),
                        )
                    }
                },
            )
        }.getOrNull()
    }

    private fun nativeCurrentFormat(): UsbFormat? {
        val root = nativeDebugRoot() ?: return null
        val engine = root.optJSONObject("engine")
        val direct = root.optJSONObject("direct_usb") ?: return null
        val sampleRate = direct.optInt("playback_format_sample_rate", 0)
        val bitDepth = direct.optInt("playback_format_bit_depth", 0)
        val channels = direct.optInt("playback_format_channels", 0)
        if (sampleRate <= 0 || bitDepth <= 0 || channels <= 0) return null
        val transport = direct.optString("transport_format").lowercase()
        val effectiveDsdMode = engine?.optString("dsd_effective_mode").orEmpty().lowercase()
        val isDop = effectiveDsdMode == "dop"
        val isNativeDsd = effectiveDsdMode == "native" ||
            (effectiveDsdMode.isEmpty() && transport == "dsd")
        val effectiveSampleRate = if (isNativeDsd) {
            val subslot = direct.optInt("transport_subslot_size", 4).coerceIn(1, 4)
            // The Dart format model applies the native DSD factor of eight.
            // Restore only the Rust wire frame to its DSD bit-rate carrier here.
            uac2NativeDsdCarrierRate(sampleRate, subslot)
        } else {
            sampleRate
        }
        return UsbFormat(
            sampleRate = effectiveSampleRate,
            bitDepth = if (isNativeDsd) 1 else bitDepth,
            channels = channels,
            isDop = isDop,
            isNativeDsd = isNativeDsd,
        )
    }

    private fun readNativeDebugJson(): String? =
        if (nativeReady) {
            runCatching { native.nativeGetRustAudioDebugStateJson() }.getOrNull()
        } else {
            null
        }

    private fun nativeDebugRoot(): JSONObject? =
        readNativeDebugJson()?.let { runCatching { JSONObject(it) }.getOrNull() }

    private fun nativeDirectRegistered(): Boolean? {
        val root = nativeDebugRoot() ?: return null
        val direct = root.optJSONObject("direct_usb") ?: return null
        return if (direct.has("registered")) {
            direct.optBoolean("registered", false)
        } else {
            null
        }
    }

    private fun hasHardwareVolume(): Boolean =
        activeConnectionUsable() &&
            runCatching { native.nativeHasRustDirectUsbHardwareVolume() }.getOrDefault(false)

    private fun activeConnectionUsable(): Boolean = connection != null

    private fun setExclusiveLock(enabled: Boolean): Boolean {
        if (!activeConnectionUsable()) {
            exclusiveLock = false
            return false
        }
        val applied = runCatching {
            native.nativeSetRustDirectUsbLockEnabled(enabled)
        }.getOrDefault(false)
        exclusiveLock = applied
        return applied
    }

    private fun registerHotplugReceiver() {
        if (hotplugReceiver != null) return
        val context = contextProvider() ?: return
        hotplugReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (isUsbDeviceStateChange(intent?.action)) {
                    (contextProvider() as? LiteMainActivity)
                        ?.showUsbChangeNotice()
                }
                when (intent?.action) {
                    UsbManager.ACTION_USB_DEVICE_ATTACHED -> {
                        maybeRequestConnectedDevicePermission()
                        notifyChange("attached")
                    }
                    UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                        val detached = usbDeviceFromIntent(intent)
                        val detachedName = detached?.deviceName
                        if (detachedName != null && pendingPermission?.deviceName == detachedName) {
                            finishPermission(false)
                        }
                        if (detachedName != null && autoPermissionDeviceName == detachedName) {
                            finishAutoPermission()
                        }
                        if (detachedName != null) {
                            cleanupExpiredPermission(detachedName)
                        }
                        if (detachedName == connection?.device?.deviceName) {
                            deactivate()
                        }
                        notifyChange("detached")
                    }
                }
            }
        }
        val filter = IntentFilter().apply {
            addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(
                hotplugReceiver,
                filter,
                Context.RECEIVER_NOT_EXPORTED,
            )
        } else {
            @Suppress("DEPRECATION")
            context.registerReceiver(hotplugReceiver, filter)
        }
    }

    private fun unregisterHotplugReceiver() {
        hotplugReceiver?.let { receiver ->
            runCatching { contextProvider()?.unregisterReceiver(receiver) }
        }
        hotplugReceiver = null
    }

    private fun maybeRequestConnectedDevicePermission() {
        val context = contextProvider() ?: return
        val manager = context.getSystemService(Context.USB_SERVICE) as? UsbManager ?: return
        val device = manager.deviceList.values
            .firstOrNull { isLikelyUac2Device(it) && !manager.hasPermission(it) }
            ?: return
        if (pendingPermission != null || autoPermissionReceiver != null) return
        val requestId = nextPermissionRequestId()
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action != ACTION_USB_PERMISSION) return
                if (intent.getIntExtra(EXTRA_REQUEST_ID, -1) != requestId) return
                if (usbDeviceFromIntent(intent)?.deviceName != device.deviceName) return
                val allowed =
                    intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false) &&
                        manager.deviceList[device.deviceName]
                            ?.let(manager::hasPermission) == true
                finishAutoPermission(allowed)
                notifyChange("permission")
            }
        }
        autoPermissionReceiver = receiver
        autoPermissionDeviceName = device.deviceName
        val requestIntent = Intent(ACTION_USB_PERMISSION)
            .setPackage(context.packageName)
            .putExtra(EXTRA_REQUEST_ID, requestId)
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            requestId,
            requestIntent,
            PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_ONE_SHOT,
        )
        try {
            val filter = IntentFilter(ACTION_USB_PERMISSION)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("DEPRECATION")
                context.registerReceiver(receiver, filter)
            }
            manager.requestPermission(device, pendingIntent)
            scheduleAutoPermissionTimeout()
        } catch (error: Exception) {
            Log.w(TAG, "Failed to request automatic USB permission", error)
            finishAutoPermission(false)
            notifyChange("permission")
        }
    }

    private fun finishPermission(granted: Boolean) {
        val request = pendingPermission ?: return
        finishPermissionRegistration(granted, request.id)
    }

    private fun finishPermissionRegistration(granted: Boolean, requestId: Int) {
        val matchedPending = pendingPermission?.takeIf { it.id == requestId }
        if (matchedPending == null && requestId !in expiredPermissionRequestIds) return
        if (matchedPending != null) pendingPermission = null
        expiredPermissionRequestIds.remove(requestId)
        expiredPermissionDeviceNames.remove(requestId)
        cleanupPermissionRequest(requestId)
        matchedPending?.result?.success(granted)
        if (granted) notifyChange("permission")
    }

    private fun cleanupPermission() {
        if (pendingPermission != null) {
            finishPermission(false)
        }
        cleanupExpiredPermission()
    }

    private fun cleanupExpiredPermission(deviceName: String? = null) {
        val requestIds = expiredPermissionRequestIds.filter { requestId ->
            deviceName == null || expiredPermissionDeviceNames[requestId] == deviceName
        }
        requestIds.forEach { requestId ->
            cleanupPermissionRequest(requestId)
            expiredPermissionRequestIds.remove(requestId)
            expiredPermissionDeviceNames.remove(requestId)
        }
    }

    private fun cleanupPermissionRequest(requestId: Int) {
        permissionTimeouts.remove(requestId)?.let(handler::removeCallbacks)
        val receiver = permissionReceivers.remove(requestId)
        receiver?.let { registeredReceiver ->
            runCatching { contextProvider()?.unregisterReceiver(registeredReceiver) }
        }
        if (pendingPermission?.id == requestId) pendingPermission = null
    }

    private fun finishAutoPermission(granted: Boolean = false) {
        autoPermissionTimeout?.let(handler::removeCallbacks)
        autoPermissionTimeout = null
        autoPermissionReceiver?.let { receiver ->
            runCatching { contextProvider()?.unregisterReceiver(receiver) }
        }
        autoPermissionReceiver = null
        autoPermissionDeviceName = null
        val waiters = autoPermissionWaiters.toList()
        autoPermissionWaiters.clear()
        waiters.forEach { it.success(granted) }
    }

    private fun scheduleAutoPermissionTimeout() {
        autoPermissionTimeout?.let(handler::removeCallbacks)
        val timeout = Runnable {
            autoPermissionTimeout = null
            val waiters = autoPermissionWaiters.toList()
            autoPermissionWaiters.clear()
            waiters.forEach { it.success(false) }
            // Keep the receiver for a late grant. The permission dialog
            // belongs to the system and can outlive the Dart-facing wait.
            notifyChange("permission-timeout")
        }
        autoPermissionTimeout = timeout
        handler.postDelayed(timeout, 10_000L)
    }

    private fun cleanupAutoPermission() {
        if (
            autoPermissionReceiver != null ||
            autoPermissionTimeout != null ||
            autoPermissionWaiters.isNotEmpty()
        ) {
            finishAutoPermission(false)
        }
    }

    private fun notifyChange(reason: String) {
        runCatching {
            channel.invokeMethod(
                "uac2Changed",
                mapOf("reason" to reason, "devices" to listDevices()),
            )
        }
    }

    private fun usbDeviceFromIntent(intent: Intent?): UsbDevice? {
        if (intent == null) return null
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(UsbManager.EXTRA_DEVICE, UsbDevice::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(UsbManager.EXTRA_DEVICE)
        }
    }

    private fun safeProductName(device: UsbDevice): String =
        device.productName?.takeIf { it.isNotBlank() } ?: "USB Audio Device"

    private fun safeManufacturer(device: UsbDevice): String =
        device.manufacturerName?.takeIf { it.isNotBlank() }.orEmpty()

    private fun safeSerial(device: UsbDevice): String =
        runCatching { device.serialNumber }
            .getOrNull()
            ?.takeIf { it.isNotBlank() }
            ?: device.deviceName

    private fun normalize(value: String): String =
        value.lowercase().replace(Regex("[^a-z0-9]+"), " ").trim()

    private fun nextPermissionRequestId(): Int = permissionSequence.getAndIncrement()

    private fun bitDepthForEncoding(encoding: Int): Int? = when (encoding) {
        AudioFormat.ENCODING_PCM_8BIT -> 8
        AudioFormat.ENCODING_PCM_16BIT -> 16
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> 24
        AudioFormat.ENCODING_PCM_32BIT -> 32
        else -> null
    }

    private fun intValue(value: Any?, fallback: Int): Int =
        (value as? Number)?.toInt() ?: fallback

    private data class DirectCapabilities(
        val sampleRates: List<Int>,
        val bitDepths: List<Int>,
        val channels: List<Int>,
        val altSettings: List<DirectAltCapability>,
    )

    private fun JSONObject.intList(key: String): List<Int> {
        val array = optJSONArray(key) ?: return emptyList()
        return (0 until array.length()).mapNotNull { index ->
            array.optInt(index, 0).takeIf { it > 0 }
        }
    }

    private companion object {
        const val TAG = "LiteUac2"
        const val CHANNEL = "rhine.music.database/lite_audio"
        const val ACTION_USB_PERMISSION = "rhine.music.database.lite.USB_PERMISSION"
        const val EXTRA_REQUEST_ID = "requestId"
        const val USB_SUBCLASS_AUDIOCONTROL = 0x01
        const val USB_SUBCLASS_AUDIOSTREAMING = 0x02
        const val USB_SUBCLASS_MIDISTREAMING = 0x03
        const val SYSTEM_VOLUME_SYNC_INTERVAL_MS = 250L
        const val DEACTIVATE_POLL_INTERVAL_MS = 50L
        const val DEACTIVATE_MAX_RETRIES = 100
        const val DEACTIVATE_TIMEOUT_MS = DEACTIVATE_MAX_RETRIES * DEACTIVATE_POLL_INTERVAL_MS
        private val permissionSequence = AtomicInteger(1)
        /**
         * Application-process owner for the explicit "do not stop USB on exit"
         * mode. It intentionally contains no Activity/Context references.
         */
        private var retainedConnection: DirectConnection? = null
        private var retainedFormat: UsbFormat? = null
        private var retainedSettings: Map<String, Any?> = emptyMap()
        private var retainedStopping = false
        private var pendingReleaseConnection: DirectConnection? = null
    }
}
