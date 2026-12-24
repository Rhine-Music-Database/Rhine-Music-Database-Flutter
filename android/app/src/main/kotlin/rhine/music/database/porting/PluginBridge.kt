package rhine.music.database.porting

import android.content.Context
import android.util.Base64
import android.util.Log
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.BufferedReader
import java.io.BufferedWriter
import java.io.File
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.zip.CRC32

/**
 * 插件平台的 Node 传输桥。
 *
 * 协议真值是 `MusicBridge/ios-runtime.cjs`：Node 启动后连回本机 ServerSocket，
 * 首帧 `{token}` 握手，之后一行一个 JSON。请求 `{id, route, params:{args}}`，
 * 响应 `{id, body, cookies}`，`body.code` 非 200 视为失败。
 * 这条通道只服务用户安装的插件平台。
 */
object PluginBridge {
    private const val tag = "RhinePluginBridge"
    private const val handshakeTimeoutMs = 90_000L
    private const val requestTimeoutMs = 60_000L

    private val io = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "rhine-plugin-bridge").apply { isDaemon = true }
    }
    private val pending = ConcurrentHashMap<Int, CompletableFuture<JSONObject>>()
    private val sequence = AtomicInteger(1)
    private val outbox = LinkedBlockingQueue<String>()

    @Volatile private var server: ServerSocket? = null
    @Volatile private var writer: BufferedWriter? = null
    @Volatile private var session: String = ""
    @Volatile private var lastError: String = ""

    /** 启动互斥：同一时刻只有一次 `node::Start`，其余调用等它握手完成。 */
    private val startLock = Any()
    @Volatile private var starting = false
    @Volatile private var workerOnline = false
    @Volatile private var ready = java.util.concurrent.CountDownLatch(1)

    /** 资源根：Qt 侧 `AndroidAssets` 解包出来的 `MusicBridge/` 就在这下面。 */
    fun resourcesRoot(context: Context): File = File(context.filesDir, "resources")

    /** 用户插件目录：与 `PluginManager` 安装的位置保持一致（外部 `file/plugin`）。 */
    fun pluginRoot(context: Context): File {
        val external = context.getExternalFilesDir(null)
        return external?.parentFile?.let { File(File(it, "file"), "plugin") }
            ?: File(context.filesDir, "plugins")
    }

    /** 通用 CLI 环境的 HOME 只落应用私有目录；Android 的 os.homedir() 可能指向不可写的 /data。 */
    private fun cliHome(context: Context): File =
        File(context.filesDir, "plugin-data/cli").apply { mkdirs() }

    fun status(context: Context): Map<String, Any?> {
        val root = resourcesRoot(context)
        return mapOf(
            // TCP 握手只说明 ios-runtime 已连上；必须等它拉起业务 Worker 并回报
            // started，才把桥视为可用，避免首轮账号/搜索请求撞上未初始化的 stdin。
            "running" to (writer != null && workerOnline && !starting),
            "session" to session,
            "error" to lastError,
            "resources" to root.absolutePath,
            "plugins" to pluginRoot(context).absolutePath,
            "worker" to File(root, "MusicBridge/worker.cjs").exists(),
        )
    }

    /**
     * 首次调用才真正起 Node，之后只回报状态。
     * 第一次调用阻塞到业务 Worker online，否则并发请求会误判运行时不可用。
     */
    fun ensureStarted(context: Context): Map<String, Any?> {
        if (writer != null && workerOnline && !starting) {
            return status(context)
        }
        val latch: java.util.concurrent.CountDownLatch
        synchronized(startLock) {
            if (writer != null && workerOnline && !starting) {
                return status(context)
            }
            if (!starting) {
                if (writer != null) {
                    // ios-runtime 仍活着但业务 Worker 已退出：node::Start 只能起一次，
                    // 如实回报失败，不能再叠一套监听 socket。
                    return status(context)
                }
                starting = true
                workerOnline = false
                ready = java.util.concurrent.CountDownLatch(1)
                spawnLocked(context)
            }
            latch = ready
        }
        if (!latch.await(handshakeTimeoutMs, TimeUnit.MILLISECONDS)) {
            lastError = "插件运行时启动超时"
        }
        return status(context)
    }

    /**
     * 行动模式的运行时兜底：APK assets 里带一份与 qrc /rhine-assets 同源的
     * `MusicBridge/`（android/app/build.gradle.kts 的 syncMusicBridgeAssets 从
     * output/android-resources 镜像而来）。磁盘缺 ios-runtime.cjs / worker.cjs，
     * 或内容指纹（版本|文件数|CRC32）与 APK 不符（升级/开发迭代换了脚本）时，
     * 整目录从 assets 重建。返回重建后运行时是否可用。
     */
    private fun ensureBundledBridge(context: Context, runtime: File, worker: File): Boolean {
        val assets = mutableListOf<String>()
        listAssetTree(context, "MusicBridge", assets)
        if (assets.isEmpty()) {
            // 没有随包资源（老包/异构构建）时保持旧行为：交给调用方报缺失。
            return runtime.isFile && worker.isFile
        }
        val stamp = File(resourcesRoot(context), "MusicBridge/.rhine-bridge-assets")
        val expected = "${assets.size}|${assetChecksum(context, assets)}"
        if (runtime.isFile && worker.isFile) {
            val recorded = runCatching { stamp.readText().trim() }.getOrNull()
            if (recorded == expected) {
                return true
            }
        }
        val target = File(resourcesRoot(context), "MusicBridge")
        // 整目录重建：增量覆盖会把已删除的脚本留在解包结果里（AndroidAssets.cpp 同一取舍）。
        runCatching { target.deleteRecursively() }
        if (!target.isDirectory && !target.mkdirs()) {
            return false
        }
        try {
            for (path in assets) {
                val file = File(target, path.removePrefix("MusicBridge/"))
                file.parentFile?.mkdirs()
                context.assets.open(path).use { input ->
                    file.outputStream().use { output -> input.copyTo(output) }
                }
            }
            stamp.writeText(expected)
        } catch (error: Exception) {
            Log.w(tag, "bridge assets extract failed: ${error.message}")
            runCatching { stamp.delete() }
            return false
        }
        Log.i(tag, "bundled bridge extracted: ${assets.size} files -> ${target.absolutePath}")
        return true
    }

    /** 递归列出 assets 子树里的文件路径（不含目录；空目录在本资源树里不存在）。 */
    private fun listAssetTree(context: Context, path: String, out: MutableList<String>) {
        val names = runCatching { context.assets.list(path) }.getOrNull() ?: return
        for (name in names) {
            val child = "$path/$name"
            val children = runCatching { context.assets.list(child) }.getOrNull()
            if (children != null && children.isNotEmpty()) {
                listAssetTree(context, child, out)
            } else {
                out.add(child)
            }
        }
    }

    /** assets 文件集合的 CRC32（逐文件流式累加）；任一文件读取失败返回 0 表示“不可比对”。 */
    private fun assetChecksum(context: Context, paths: List<String>): Long {
        val crc = CRC32()
        val buffer = ByteArray(1 shl 16)
        for (path in paths) {
            val ok = runCatching {
                context.assets.open(path).use { input ->
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        crc.update(buffer, 0, read)
                    }
                }
            }.isSuccess
            if (!ok) {
                return 0L
            }
        }
        return crc.value
    }

    /** 真正的启动动作；调用方必须持有 `startLock` 且已置 `starting = true`。 */
    private fun spawnLocked(context: Context) {
        val root = resourcesRoot(context)
        val runtime = File(root, "MusicBridge/ios-runtime.cjs")
        val worker = File(root, "MusicBridge/worker.cjs")
        // files/resources/ 只有 Qt 的 AndroidAssets 会解包，行动模式没有 Qt。
        // 磁盘缺运行时或内容与 APK 不符时，从随包 assets 兜底重建（见 ensureBundledBridge）。
        if (!ensureBundledBridge(context, runtime, worker)) {
            lastError = "缺少 MusicBridge 运行时：${runtime.absolutePath}"
            finishStart()
            return
        }
        val plugins = pluginRoot(context)
        val disabled = readDisabledPlugins(plugins)
        val token = UUID.randomUUID().toString().replace("-", "")
        val socket = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))
        server = socket
        session = UUID.randomUUID().toString()
        lastError = ""
        val started = NodeHost.startNode(runtime.absolutePath, socket.localPort, token, root.absolutePath)
        if (!started) {
            lastError = "Node 运行时启动失败"
            runCatching { socket.close() }
            server = null
            finishStart()
            return
        }
        io.execute {
            try {
                socket.soTimeout = handshakeTimeoutMs.toInt()
                val client: Socket = socket.accept()
                client.soTimeout = 0
                val reader = BufferedReader(InputStreamReader(client.getInputStream(), Charsets.UTF_8))
                val line = reader.readLine()
                if (line == null || !line.contains(token)) {
                    lastError = "运行时握手失败"
                    runCatching { client.close() }
                    finishStart()
                    return@execute
                }
                val out = BufferedWriter(OutputStreamWriter(client.getOutputStream(), Charsets.UTF_8))
                synchronized(startLock) { writer = out }
                Log.i(tag, "handshake ok, port=${socket.localPort}")
                out.write(JSONObject(
                    mapOf(
                        "type" to "start",
                        "session" to session,
                        "script" to worker.absolutePath,
                        "stderrLog" to true,
                        "env" to mapOf(
                            "RHINE_USER_PLUGINS" to plugins.absolutePath,
                            "RHINE_DISABLED_PLUGINS" to disabled,
                            "RHINE_CLI_HOME" to cliHome(context).absolutePath,
                            "TMPDIR" to File(context.cacheDir, "rhine-node").apply { mkdirs() }.absolutePath,
                        ),
                    )
                ).toString())
                out.write("\n")
                out.flush()
                runCatching { socket.close() }  // 握手后不再需要监听套接字
                // 写线程：所有请求都排队到这里，避免多线程写乱序。
                val writerThread = Thread({
                    while (true) {
                        val payload = outbox.take()
                        // 真值：`MusicBridge/ios-runtime.cjs` 只把 `{type:'input',data:base64}`
                        // 写进 worker 的 stdin；业务请求必须先 base64 再套一层信封。
                        val envelope = JSONObject(
                            mapOf(
                                "type" to "input",
                                "session" to session,
                                "data" to Base64.encodeToString(
                                    (payload + "\n").toByteArray(Charsets.UTF_8),
                                    Base64.NO_WRAP,
                                ),
                            )
                        ).toString()
                        // restart 可能并发写 start 帧：与它共用 out 的对象锁，避免交错出半行。
                        synchronized(out) {
                            out.write(envelope)
                            out.write("\n")
                            out.flush()
                        }
                    }
                }, "rhine-plugin-writer").apply { isDaemon = true }
                writerThread.start()
                val workerLine = ByteArrayOutputStream()
                var outputSession = ""
                while (true) {
                    val reply = reader.readLine() ?: break
                    if (reply.isBlank()) continue
                    val json = runCatching { JSONObject(reply) }.getOrNull() ?: continue
                    when (json.optString("type")) {
                        "output" -> {
                            val frameSession = json.optString("session")
                            if (frameSession != session) continue
                            if (outputSession != frameSession) {
                                workerLine.reset()
                                outputSession = frameSession
                            }
                            val bytes = runCatching {
                                Base64.decode(json.optString("data"), Base64.NO_WRAP)
                            }.getOrNull() ?: continue
                            // stdout chunks can split JSON lines and UTF-8 characters.
                            var start = 0
                            for (index in bytes.indices) {
                                if (bytes[index] != '\n'.code.toByte()) continue
                                workerLine.write(bytes, start, index - start)
                                val payload = runCatching {
                                    JSONObject(workerLine.toString(Charsets.UTF_8.name()))
                                }.getOrNull()
                                workerLine.reset()
                                start = index + 1
                                if (payload != null && payload.has("id")) {
                                    pending.remove(payload.optInt("id"))?.complete(payload)
                                }
                            }
                            workerLine.write(bytes, start, bytes.size - start)
                        }
                        "error" -> {
                            val detail = json.optString("detail")
                            val frameSession = json.optString("session")
                            Log.w(tag, "runtime error: ${detail.take(400)}")
                            synchronized(startLock) {
                                if (frameSession == session) {
                                    lastError = detail.take(200)
                                    if (!workerOnline) {
                                        starting = false
                                        ready.countDown()
                                    }
                                }
                            }
                        }
                        "finished" -> {
                            val exitCode = json.optInt("exitCode")
                            Log.w(tag, "worker exited: $exitCode")
                            val frameSession = json.optString("session")
                            synchronized(startLock) {
                                if (frameSession == session) {
                                    lastError = "插件 Worker 已退出（$exitCode）"
                                    workerOnline = false
                                    starting = false
                                    ready.countDown()
                                }
                            }
                        }
                        "started" -> {
                            val frameSession = json.optString("session")
                            val accepted = synchronized(startLock) {
                                if (frameSession == session) {
                                    workerOnline = true
                                    starting = false
                                    lastError = ""
                                    ready.countDown()
                                    true
                                } else {
                                    false
                                }
                            }
                            if (accepted) {
                                Log.i(tag, "worker online")
                            }
                        }
                        "stderr" -> {
                            val text = runCatching {
                                String(Base64.decode(json.optString("data"), Base64.NO_WRAP), Charsets.UTF_8)
                            }.getOrDefault("")
                            Log.w(tag, "worker stderr: ${text.take(400)}")
                        }
                        else -> Unit
                    }
                }
            } catch (error: Throwable) {
                lastError = "传输中断：${error.message}"
                Log.w(tag, "bridge loop ended", error)
            } finally {
                synchronized(startLock) {
                    writer = null
                    workerOnline = false
                    starting = false
                    ready.countDown()
                }
                pending.values.forEach { it.completeExceptionally(IllegalStateException(lastError)) }
                pending.clear()
            }
        }
    }

    /** 启动失败/中断时收尾：放开互斥并唤醒等待者。 */
    private fun finishStart() {
        synchronized(startLock) {
            starting = false
            ready.countDown()
        }
    }

    /**
     * 插件目录变化后重开会话：向运行时重发一帧 `start`（`ios-runtime.cjs` 收到
     * `start` 会 terminate 旧 worker，再按新 env 拉起新 worker），新 worker 在首个
     * 请求时重扫插件目录。`worker.cjs` 的 registry 在进程内只构建一次，不重开
     * 会话的话，安装/卸载/启停后请求会一直打到旧 registry（表现为「插件不可用」）。
     * 运行中才需要重开；从未启动或正在启动时交给 [ensureStarted]。
     */
    fun restart(context: Context) {
        val out = writer
        if (out == null) {
            if (!starting) {
                ensureStarted(context)
            }
            return
        }
        val plugins = pluginRoot(context)
        val disabled = readDisabledPlugins(plugins)
        val newSession = UUID.randomUUID().toString()
        synchronized(startLock) {
            session = newSession
            workerOnline = false
            starting = true
            ready = java.util.concurrent.CountDownLatch(1)
        }
        // 与 writer 线程互斥：同一 BufferedWriter 的两次 write 绝不能交错出半行。
        try {
            synchronized(out) {
                out.write(JSONObject(
                    mapOf(
                        "type" to "start",
                        "session" to newSession,
                        "script" to File(resourcesRoot(context), "MusicBridge/worker.cjs").absolutePath,
                        "stderrLog" to true,
                        "env" to mapOf(
                            "RHINE_USER_PLUGINS" to plugins.absolutePath,
                            "RHINE_DISABLED_PLUGINS" to disabled,
                            "RHINE_CLI_HOME" to cliHome(context).absolutePath,
                            "TMPDIR" to File(context.cacheDir, "rhine-node").apply { mkdirs() }.absolutePath,
                        ),
                    )
                ).toString())
                out.write("\n")
                out.flush()
            }
        } catch (error: Throwable) {
            lastError = "插件运行时重载失败：${error.message}"
            synchronized(startLock) {
                if (session == newSession) {
                    starting = false
                    ready.countDown()
                }
            }
            return
        }
        // 旧会话的在途请求立刻失败，不逼用户等 60s 超时；新请求走新 worker。
        pending.values.forEach { it.completeExceptionally(IllegalStateException("插件运行时已重载")) }
        pending.clear()
    }

    /** 发一条 `/native/<provider>/<operation>` 请求，返回 `body`（已校验 code）。 */
    fun request(
        context: Context,
        provider: String,
        operation: String,
        args: Any?,
        cookies: Map<String, Any?>,
        environment: Map<String, String>,
        responseSecretKeys: List<String>,
    ): Map<String, Any?> {
        val ready = ensureStarted(context)
        if (ready["running"] != true) {
            return mapOf("ok" to false, "error" to (lastError.ifEmpty { "插件运行时不可用" }))
        }
        val env = environment.mapValues { (_, value) ->
            if (value.contains("\$dataDir")) {
                val dataDir = File(context.filesDir, "plugin-data/$provider").apply { mkdirs() }
                value.replace("\$dataDir", dataDir.absolutePath)
            } else {
                value
            }
        }
        val id = sequence.getAndIncrement()
        val future = CompletableFuture<JSONObject>()
        pending[id] = future
        outbox.put(
            JSONObject(
                mapOf(
                    "id" to id,
                    "route" to "/native/$provider/$operation",
                    "params" to mapOf("args" to args),
                    "cookies" to cookies,
                    "env" to env,
                )
            ).toString()
        )
        val reply = try {
            future.get(requestTimeoutMs, TimeUnit.MILLISECONDS)
        } catch (error: Throwable) {
            pending.remove(id)
            return mapOf("ok" to false, "error" to (lastError.ifEmpty { error.message ?: "插件请求超时" }))
        }
        val body = reply.optJSONObject("body") ?: JSONObject()
        val code = if (body.has("code")) body.optInt("code", 200) else 200
        val credentials = mapOf(
            "cookies" to jsonToPlain(reply.opt("cookies")),
            "secrets" to responseSecretKeys.filter { it !in protocolFields && reply.has(it) }
                .associateWith { jsonToPlain(reply.opt(it)) },
        )
        if (code != 200) {
            val message = body.optString("message").ifEmpty { body.optString("errorKey") }
            return mapOf(
                "ok" to false,
                "error" to message.ifEmpty { "插件返回 $code" },
                "errorKey" to body.optString("errorKey"),
                "code" to code,
            ) + credentials
        }
        val value = body.opt("value")
        return mapOf(
            "ok" to true,
            "value" to jsonToPlain(value),
        ) + credentials
    }

    private val protocolFields = setOf("id", "body", "cookies", "_epoch", "_credentialKey", "_metadataCacheHit", "_pluginLoadFailure")

    private fun jsonToPlain(value: Any?): Any? = when (value) {
        null, JSONObject.NULL -> null
        is JSONObject -> value.keys().asSequence().associateWith { jsonToPlain(value.opt(it)) }
        is org.json.JSONArray -> (0 until value.length()).map { jsonToPlain(value.opt(it)) }
        else -> value
    }

    private fun readDisabledPlugins(root: File): String {
        val state = File(root, "plugins-state.json")
        if (!state.exists()) return ""
        return runCatching {
            val json = JSONObject(state.readText())
            val array = json.optJSONArray("disabled") ?: return ""
            (0 until array.length()).joinToString(",") { array.optString(it) }
        }.getOrDefault("")
    }
}
