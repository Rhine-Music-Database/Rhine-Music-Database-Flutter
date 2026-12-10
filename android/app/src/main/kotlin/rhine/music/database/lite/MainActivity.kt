package rhine.music.database.lite

import android.app.AlertDialog
import android.content.res.Configuration
import android.os.Bundle
import rhine.music.database.ModeFlutterActivity
import rhine.music.database.RhineMode

/**
 * 行动模式仅注册非 3D 通道，返回键由 Flutter 与系统按默认顺序处理。
 *
 * 行动模式界面未适配横屏：清单保持双方向（DEDUP-39），检测到横屏时弹原生
 * 对话框提醒。Manifest 的 configChanges 已声明 orientation|screenSize，
 * 旋转不重建 Activity，由 onConfigurationChanged 接管；回竖屏时自动关闭。
 */
class MainActivity : ModeFlutterActivity() {
    override val rhineMode = RhineMode.LITE
    override val installLiteAudio: Boolean = true

    override fun getDartEntrypointFunctionName(): String = "liteMain"

    private var landscapeDialog: AlertDialog? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 父类在无当次模式会话时会转回 Flutter 入口并 finish；此时不能再挂对话框。
        if (isFinishing || isDestroyed) return
        // 启动即处于横屏（如分屏或上一次横屏进入）时同样提醒。
        syncLandscapeNotice(resources.configuration)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        syncLandscapeNotice(newConfig)
    }

    override fun onDestroy() {
        landscapeDialog?.dismiss()
        landscapeDialog = null
        super.onDestroy()
    }

    private fun syncLandscapeNotice(config: Configuration) {
        if (config.orientation != Configuration.ORIENTATION_LANDSCAPE) {
            landscapeDialog?.dismiss()
            landscapeDialog = null
            return
        }
        // 弹窗仍显示时不重复弹出；用户点掉后保持横屏不再骚扰，下次转向才再提醒。
        if (landscapeDialog?.isShowing == true) return
        landscapeDialog = AlertDialog.Builder(this)
            .setMessage("行动模式界面未适配横屏，不竖屏使用的话会被种进地里")
            .setPositiveButton(android.R.string.ok, null)
            .show()
    }
}
