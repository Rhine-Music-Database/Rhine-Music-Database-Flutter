package rhine.music.database.porting

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * `rhine.music/plugin_bridge` 通道：Dart 侧只用三个方法。
 *
 *  - `status`：运行时是否就绪、资源根、插件根、最近错误（面板上要显示真话）。
 *  - `request`：`{provider, operation, args}` → `{ok, value|error, cookies}`，
 *    等价于 Qt `MusicApi::call` 的 `send("/native/<provider>/<operation>", {{args}})`。
 *  - `restart`：插件安装/卸载/启停后重开会话，让 worker 重扫插件目录。
 *
 * 通道回调必须在主线程回复，但 Node 传输是阻塞的，所以真正的工作丢给单线程池；
 * 该线程池只做排队，真正的 IO 在 [PluginBridge] 自己的线程里。
 */
object PluginBridgeChannel {
    private const val channelName = "rhine.music/plugin_bridge"
    private val worker = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "rhine-plugin-channel").apply { isDaemon = true }
    }
    /** 当前装配的 messenger；销毁时只拆自己的，旧宿主的收尾不能动新宿主。 */
    @Volatile
    private var installedMessenger: BinaryMessenger? = null

    fun install(messenger: BinaryMessenger, context: Context) {
        MethodChannel(messenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(PluginBridge.status(context))
                // Qt 的 `ProviderRegistry` 只扫 `<files>/MusicBridge/local-plugins`，
                // 而插件装在外部目录；Dart 侧要把 manifest 软链过去（封面域名白名单
                // 由 Qt 的 descriptor 决定），所以这里把 files 根给出去。
                "filesDir" -> result.success(context.filesDir.absolutePath)
                "request" -> handleRequest(call, result, context)
                "restart" -> worker.execute {
                    runCatching { PluginBridge.restart(context) }
                    android.os.Handler(android.os.Looper.getMainLooper()).post { result.success(null) }
                }
                else -> result.notImplemented()
            }
        }
        installedMessenger = messenger
    }

    /** 归属校验后摘 handler：静态通道对象不能经 MethodChannel 反向握住已销毁的 engine。 */
    fun uninstall(messenger: BinaryMessenger?) {
        if (messenger == null || installedMessenger !== messenger) {
            return
        }
        MethodChannel(messenger, channelName).setMethodCallHandler(null)
        installedMessenger = null
    }

    private fun handleRequest(call: MethodCall, result: MethodChannel.Result, context: Context) {
        val provider = call.argument<String>("provider") ?: ""
        val operation = call.argument<String>("operation") ?: ""
        @Suppress("UNCHECKED_CAST")
        // 位置参数数组（Qt `MusicApi::call` 的 `arguments` 就是数组）。
        val args: Any? = call.argument<Any?>("args")
        // host.cjs 期望 `{name: value}` 对象（数组会被摊成数字键）。
        val cookies = call.argument<Map<String, Any?>>("cookies").orEmpty()
        val environment = call.argument<Map<String, String>>("environment").orEmpty()
        val responseSecretKeys = call.argument<List<String>>("responseSecretKeys").orEmpty()
        if (!provider.matches(Regex("[a-z0-9-]{1,40}")) || operation.isEmpty()) {
            result.success(mapOf("ok" to false, "error" to "缺少 provider 或 operation"))
            return
        }
        worker.execute {
            val reply = runCatching {
                PluginBridge.request(context, provider, operation, args, cookies, environment, responseSecretKeys)
            }
                .getOrElse { error ->
                    mapOf("ok" to false, "error" to (error.message ?: "插件请求失败"))
                }
            android.os.Handler(android.os.Looper.getMainLooper()).post { result.success(reply) }
        }
    }
}
