package com.clara.miaugic

import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var wantsImmersiveMesa = false
    private var resumed = false
    private var previousBarsBehavior: Int? = null
    private var previousLegacyFlags: Int? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        resultsBackup.attach(flutterEngine)
        channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.clara.miaugic/mesao_window",
        ).also { messenger ->
            messenger.setMethodCallHandler { call, result ->
                if (call.method != "setImmersive") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val enabled = call.arguments as? Boolean
                if (enabled == null) {
                    result.error("invalid_argument", "Expected a boolean.", null)
                    return@setMethodCallHandler
                }
                wantsImmersiveMesa = enabled
                updateSystemBars()
                result.success(null)
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        resultsBackup.detach()
        channel?.setMethodCallHandler(null)
        channel = null
        wantsImmersiveMesa = false
        updateSystemBars()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onPostResume() {
        // Flutter reapplies its system UI overlays in super.onPostResume().
        // Restore our presentation afterwards, including the API < 30 flags.
        super.onPostResume()
        resumed = true
        updateSystemBars()
    }

    override fun onPause() {
        resumed = false
        updateSystemBars()
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) updateSystemBars()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        updateSystemBars()
    }

    private val resultsBackup = ResultsBackup(this)

    @Deprecated("Android activity result callback used by FlutterActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!resultsBackup.complete(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    @Suppress("DEPRECATION")
    private fun updateSystemBars() {
        val eligible = wantsImmersiveMesa &&
            resumed &&
            resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        if (eligible && !hasWindowFocus()) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val controller = window.insetsController ?: return
            val bars = WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars()
            val keyboard = window.decorView.rootWindowInsets
                ?.isVisible(WindowInsets.Type.ime()) == true
            if (eligible && !keyboard) {
                if (previousBarsBehavior == null) {
                    previousBarsBehavior = controller.systemBarsBehavior
                }
                controller.systemBarsBehavior =
                    WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                controller.hide(bars)
            } else {
                val previous = previousBarsBehavior ?: return
                controller.show(bars)
                controller.systemBarsBehavior = previous
                previousBarsBehavior = null
            }
        } else {
            val decor = window.decorView
            val fullscreen = View.SYSTEM_UI_FLAG_FULLSCREEN or
                View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
            if (eligible) {
                if (previousLegacyFlags == null) {
                    previousLegacyFlags = decor.systemUiVisibility and fullscreen
                }
                decor.systemUiVisibility = decor.systemUiVisibility or fullscreen
            } else {
                val previous = previousLegacyFlags ?: return
                decor.systemUiVisibility = (decor.systemUiVisibility and fullscreen.inv()) or previous
                previousLegacyFlags = null
            }
        }
    }
}
