package com.mossapps.flick

import android.content.Context

/** JNI façade for Flick's Android ndk-context initialization export. */
class FlickEngine {
    external fun nativeInitRustAndroidContext(context: Context): Boolean
    external fun nativeSetSoundExModelPath(path: String): Boolean
    external fun nativeSetSoundExEnabled(enabled: Boolean): Boolean
    external fun nativeSetSoundExDacExclusive(active: Boolean)

    fun initialize(context: Context): Boolean {
        return nativeInitRustAndroidContext(context.applicationContext)
    }
}
