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
import android.media.AudioAttributes
import android.media.AudioFocusRequest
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
import kotlin.math.roundToInt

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

    private val channel = MethodChannel(messenger, CHANNEL)
    private val native = MainActivity()
    private val handler = Handler(Looper.getMainLooper())
    private var connection: DirectConnection? = null
    private var permissionReceiver: BroadcastReceiver? = null
    private var pendingPermission: PendingPermission? = null
    private var permissionSequence = 1
    private var hotplugReceiver: BroadcastReceiver? = null
    private var settings: Map<String, Any?> = emptyMap()
    private var selectedFormat: UsbFormat? = null
    private var playbackActive = false
    private var exclusiveLock = false
    private var killUsbOnQuit = true
    private var developerMode = false
    private var audioFocusRequest: AudioFocusRequest? = null
    private var audioFocusGain: Int? = null
    private var systemVolumeSync: Runnable? = null
    @Volatile
    private var nativeReady = false
    private val focusListener =
        AudioManager.OnAudioFocusChangeListener { change ->
            Log.i(TAG, "Direct USB audio focus changed: $change")
        }

    fun attach() {
        registerHotplugReceiver()
        maybeRequestConnectedDevicePermission()
        startSystemVolumeSync()
        notifyChange("attached")
    }

    fun markNativeReady() {
        nativeReady = true
    }

    fun detach() {
        cleanupPermission()
        unregisterHotplugReceiver()
        stopSystemVolumeSync()
        if (killUsbOnQuit) deactivate()
        abandonAudioFocus()
        channel.setMethodCallHandler(null)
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
        if (connection == null) return
        val generation =
            runCatching {
                MainActivity.nativeGetRustDirectUsbHardwareVolumeGeneration(true)
            }.getOrDefault(-1)
        if (generation < 0) return
        runCatching {
            native.nativeSetRustDirectUsbHardwareVolume(fraction, generation, false)
        }
    }

    fun listDevices(): List<Map<String, Any?>> {
        val context = contextProvider() ?: return emptyList()
        val usbManager = context.getSystemService(Context.USB_SERVICE) as? UsbManager
            ?: return emptyList()
        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        val routeDevice = matchingAudioDevice(audioManager, connection?.device)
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
                val formats = buildList {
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
        val request = PendingPermission(++permissionSequence, deviceId, result)
        pendingPermission = request
        permissionReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action != ACTION_USB_PERMISSION) return
                if (intent.getIntExtra(EXTRA_REQUEST_ID, -1) != request.id) return
                val allowed =
                    intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false) &&
                        usbManager.deviceList[deviceId]?.let(usbManager::hasPermission) == true
                finishPermission(allowed)
            }
        }
        val filter = IntentFilter(ACTION_USB_PERMISSION)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(
                permissionReceiver,
                filter,
                Context.RECEIVER_NOT_EXPORTED,
            )
        } else {
            @Suppress("DEPRECATION")
            context.registerReceiver(permissionReceiver, filter)
        }
        val requestIntent = Intent(ACTION_USB_PERMISSION)
            .setPackage(context.packageName)
            .putExtra(EXTRA_REQUEST_ID, request.id)
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            request.id,
            requestIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        usbManager.requestPermission(device, pendingIntent)
        handler.postDelayed({ finishPermission(false) }, 10_000L)
    }

    fun updateSettings(value: Map<String, Any?>) {
        settings = value
        killUsbOnQuit = value["killUsbOnQuit"] != false
        developerMode = value["developerDiagnostics"] == true
        runCatching { native.nativeSetRustDeveloperMode(developerMode) }
        if (connection != null) {
            applyNativeFormat(connection!!, value)
            setExclusiveLock(value["bitPerfect"] == true)
        }
    }

    fun route(deviceId: String?, settingsValue: Map<String, Any?>?): Map<String, Any?> {
        if (deviceId.isNullOrBlank()) {
            return mapOf("error" to "deviceId required", "active" to false)
        }
        settings = settingsValue.orEmpty()
        updateSettings(settings)
        return try {
            activate(deviceId)
        } catch (error: Exception) {
            Log.w(TAG, "Failed to route direct USB DAC", error)
            mapOf(
                "deviceId" to deviceId,
                "connected" to false,
                "active" to false,
                "state" to "error",
                "error" to (error.message ?: error.javaClass.simpleName),
                "directUsbRegistered" to false,
                "usbInterfaceClaimed" to false,
                "externalRoute" to false,
            )
        }
    }

    fun clearRoute(): Map<String, Any?> {
        deactivate()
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

    fun setPlaybackActive(active: Boolean): Boolean {
        playbackActive = active
        updateAudioFocus()
        return true
    }

    fun setExclusiveMode(enabled: Boolean): Boolean {
        setExclusiveLock(enabled)
        updateAudioFocus()
        return true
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
            return runCatching {
                native.nativeSetRustDirectUsbHardwareMute(muted, generation)
            }.getOrDefault(false)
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
        val context = contextProvider() ?: error("Activity unavailable")
        val usbManager = context.getSystemService(Context.USB_SERVICE) as? UsbManager
            ?: error("USB service unavailable")
        val device = usbManager.deviceList[deviceName]
            ?: error("USB device not found: $deviceName")
        if (!usbManager.hasPermission(device)) {
            error("USB permission unavailable for $deviceName")
        }
        if (connection?.device?.deviceName == deviceName) {
            applyNativeFormat(connection!!, settings)
            setExclusiveLock(settings["bitPerfect"] == true)
            playbackActive = true
            updateAudioFocus()
            return activeStatus(connection!!, state = "streaming")
        }
        if (connection != null) deactivate()

        val opened = usbManager.openDevice(device)
            ?: error("Failed to open USB device $deviceName")
        val fileDescriptor = opened.fileDescriptor
        if (fileDescriptor < 0) {
            opened.close()
            error("USB device returned an invalid file descriptor")
        }
        val interfaces = findPlaybackInterfaces(opened, device)
        val claimed = mutableListOf<UsbInterface>()
        try {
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
            connection = active
            applyNativeFormat(active, settings)
            setExclusiveLock(settings["bitPerfect"] == true)
            playbackActive = true
            updateAudioFocus()
            notifyChange("activated")
            return activeStatus(active, state = "streaming")
        } catch (error: Exception) {
            claimed.forEach { usbInterface ->
                runCatching { opened.releaseInterface(usbInterface) }
            }
            runCatching { opened.close() }
            runCatching { native.nativeClearRustDirectUsbPlayback() }
            throw error
        }
    }

    private fun deactivate(): Boolean {
        val active = connection ?: return true
        connection = null
        playbackActive = false
        selectedFormat = null
        abandonAudioFocus()
        runCatching { native.nativeSetRustDirectUsbLockEnabled(false) }
        runCatching { native.nativeClearRustDirectUsbPlayback() }
        runCatching { native.nativeWaitRustDirectUsbSessionStopped(500) }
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
        return true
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
                isDop = values["customIsDop"] == true,
                isNativeDsd = values["customIsNativeDsd"] == true,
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
            sampleRate = rates.maxOrNull() ?: 48000,
            bitDepth = depths.maxOrNull() ?: 24,
            channels = capabilities?.channels?.maxOrNull() ?: 2,
            isDop = false,
            isNativeDsd = false,
        )
    }

    private fun activeStatus(active: DirectConnection, state: String): Map<String, Any?> {
        val format = selectedFormat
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
            "active" to true,
            "state" to state,
            "routeLabel" to "${safeProductName(active.device)} · Flick USB 直传",
            "routeType" to "usb",
            "externallyRouted" to true,
            "externalRoute" to true,
            "directUsbRegistered" to true,
            "usbInterfaceClaimed" to true,
            "preferredUsbDeviceDetected" to true,
            "volumeMode" to if (hardware) "hardware" else "system",
            "hasVolumeControl" to true,
            "volumeControlWritable" to true,
            "volume" to volume,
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
            "warning" to "",
            "error" to "",
        )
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
            )
        }.getOrNull()
    }

    private fun readNativeDebugJson(): String? =
        if (nativeReady) {
            runCatching { native.nativeGetRustAudioDebugStateJson() }.getOrNull()
        } else {
            null
        }

    private fun hasHardwareVolume(): Boolean =
        activeConnectionUsable() &&
            runCatching { native.nativeHasRustDirectUsbHardwareVolume() }.getOrDefault(false)

    private fun activeConnectionUsable(): Boolean = connection != null

    private fun setExclusiveLock(enabled: Boolean) {
        exclusiveLock = enabled
        if (activeConnectionUsable()) {
            runCatching { native.nativeSetRustDirectUsbLockEnabled(enabled) }
        }
    }

    private fun updateAudioFocus() {
        val shouldHold = playbackActive && connection != null
        if (shouldHold) {
            if (audioFocusGain == null) requestAudioFocus()
        } else {
            abandonAudioFocus()
        }
    }

    private fun requestAudioFocus() {
        val context = contextProvider() ?: return
        val manager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(attributes)
                .setOnAudioFocusChangeListener(focusListener)
                .build()
            audioFocusRequest = request
            val result = manager.requestAudioFocus(request)
            audioFocusGain = if (result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
                AudioManager.AUDIOFOCUS_GAIN
            } else {
                null
            }
        } else {
            @Suppress("DEPRECATION")
            val result = manager.requestAudioFocus(
                focusListener,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN,
            )
            audioFocusGain = if (result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
                AudioManager.AUDIOFOCUS_GAIN
            } else {
                null
            }
        }
    }

    private fun abandonAudioFocus() {
        val context = contextProvider()
        val manager = context?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        if (manager != null) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                audioFocusRequest?.let(manager::abandonAudioFocusRequest)
            } else {
                @Suppress("DEPRECATION")
                manager.abandonAudioFocus(focusListener)
            }
        }
        audioFocusRequest = null
        audioFocusGain = null
    }

    private fun registerHotplugReceiver() {
        if (hotplugReceiver != null) return
        val context = contextProvider() ?: return
        hotplugReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                when (intent?.action) {
                    UsbManager.ACTION_USB_DEVICE_ATTACHED -> {
                        maybeRequestConnectedDevicePermission()
                        notifyChange("attached")
                    }
                    UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                        val detached = usbDeviceFromIntent(intent)
                        if (detached?.deviceName == connection?.device?.deviceName) {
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
        if (pendingPermission != null) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action != ACTION_USB_PERMISSION) return
                notifyChange("permission")
            }
        }
        val requestIntent = Intent(ACTION_USB_PERMISSION)
            .setPackage(context.packageName)
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            ++permissionSequence,
            requestIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val filter = IntentFilter(ACTION_USB_PERMISSION)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            context.registerReceiver(receiver, filter)
        }
        manager.requestPermission(device, pendingIntent)
        handler.postDelayed({
            runCatching { context.unregisterReceiver(receiver) }
            notifyChange("permission")
        }, 10_000L)
    }

    private fun finishPermission(granted: Boolean) {
        val request = pendingPermission ?: return
        pendingPermission = null
        permissionReceiver?.let { receiver ->
            runCatching { contextProvider()?.unregisterReceiver(receiver) }
        }
        permissionReceiver = null
        request.result.success(granted)
        if (granted) notifyChange("permission")
    }

    private fun cleanupPermission() {
        finishPermission(false)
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
    }
}
