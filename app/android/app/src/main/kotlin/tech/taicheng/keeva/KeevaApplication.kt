package tech.taicheng.keeva

import android.app.Application
import android.content.res.Configuration

class KeevaApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        AndroidPlatformHost.install(this)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        AndroidPlatformHost.setLocale(newConfig)
    }

    override fun onTerminate() {
        AndroidPlatformHost.shutdown()
        super.onTerminate()
    }
}
