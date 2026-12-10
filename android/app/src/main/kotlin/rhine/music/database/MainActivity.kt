package rhine.music.database

import android.annotation.SuppressLint
import android.content.pm.ActivityInfo
import android.os.Bundle
import org.qtproject.qt.android.QtActivityBase

/**
 * FullMode host: Qt owns the window, HUD, 3D scene, playback and plugin runtime.
 *
 * This Activity never creates a Flutter engine or platform view. Flutter has
 * already completed its entry/selection job before this component starts.
 */
class MainActivity : QtActivityBase() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // 进程重建或最近任务恢复时没有当次会话；先回 Flutter 入口。
        // 必须在 super.onCreate 之前：QtActivityBase 会在 super 里加载 Qt 库并启动原生应用。
        if (!ModeLaunchSession.isAllowed(RhineMode.FULL)) {
            ModeLaunchSession.startEntry(this)
            return
        }
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_FULL_USER
        // A previous embedded run could have exported this process-wide flag.
        // FullMode must take the normal Qt application path.
        clearEmbeddedFlag()
        ModeLaunchSession.attach(this, RhineMode.FULL)
        super.onCreate(savedInstanceState)
        RhineWindowBridge.configureWindow(this)
    }

    override fun onResume() {
        super.onResume()
        RhineWindowBridge.configureWindow(this)
        try {
            RhineWindowBridge.resume()
        } catch (_: Throwable) {
            // The native window is not registered yet during the first resume.
        }
    }

    override fun onDestroy() {
        RhineWindowBridge.release(this)
        ModeLaunchSession.detach(this)
        super.onDestroy()
    }

    @SuppressLint("NewApi")
    private fun clearEmbeddedFlag() {
        try {
            android.system.Os.unsetenv("RHINE_QT_EMBEDDED")
        } catch (_: Throwable) {
            // The environment is only a guard; missing it must not block Qt.
        }
    }
}
