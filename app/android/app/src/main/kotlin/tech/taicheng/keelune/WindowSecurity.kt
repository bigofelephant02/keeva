package tech.taicheng.keelune

import android.app.Activity
import android.content.pm.ApplicationInfo
import android.view.WindowManager

internal object WindowSecurity {
    fun shouldApplySecureFlag(applicationFlags: Int): Boolean =
        (applicationFlags and ApplicationInfo.FLAG_DEBUGGABLE) == 0

    fun applySecureFlag(activity: Activity) {
        if (shouldApplySecureFlag(activity.applicationInfo.flags)) {
            activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }
}
