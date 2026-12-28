package com.clara.miaugic

import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val rulesTranslation = RulesTranslation()
    private val apkUpdate = ApkUpdate(this)
    private val cardClipboard = CardClipboard(this)
    private val cardScanner = CardScanner(this)
    private var accountChannel: MethodChannel? = null
    private var pendingAccountCallback: String? = null

    private var channel: MethodChannel? = null
    private var wantsImmersiveMesa = false
    private var wantsKeepScreenOn = false
    private var resumed = false
    private var previousBarsBehavior: Int? = null
    private var previousLegacyFlags: Int? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "miaugic/mypcards-widget",
            MypCardsWidgetFactory(),
        )
        resultsBackup.attach(flutterEngine)
        apkUpdate.attach(flutterEngine)
        cardClipboard.attach(flutterEngine)
        cardScanner.attach(flutterEngine)
        rulesTranslation.attach(flutterEngine)
        acceptAccountCallback(intent)
        accountChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.clara.miaugic/conta_miau",
        ).also { messenger ->
            messenger.setMethodCallHandler { call, result ->
                if (call.method != "take") {
                    result.notImplemented()
                } else {
                    val callback = pendingAccountCallback
                    pendingAccountCallback = null
                    result.success(callback)
                }
            }
        }
        channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.clara.miaugic/mesao_window",
        ).also { messenger ->
            messenger.setMethodCallHandler { call, result ->
                if (call.method != "setImmersive" && call.method != "setKeepScreenOn") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val enabled = call.arguments as? Boolean
                if (enabled == null) {
                    result.error("invalid_argument", "Expected a boolean.", null)
                    return@setMethodCallHandler
                }
                if (call.method == "setImmersive") {
                    wantsImmersiveMesa = enabled
                    updateSystemBars()
                } else {
                    wantsKeepScreenOn = enabled
                    updateKeepScreenOn()
                }
                result.success(null)
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        apkUpdate.detach()
        cardClipboard.detach()
        cardScanner.detach()
        rulesTranslation.detach()
        resultsBackup.detach()
        accountChannel?.setMethodCallHandler(null)
        accountChannel = null
        pendingAccountCallback = null
        channel?.setMethodCallHandler(null)
        channel = null
        wantsImmersiveMesa = false
        wantsKeepScreenOn = false
        updateKeepScreenOn()
        updateSystemBars()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        acceptAccountCallback(intent)
    }

    private fun acceptAccountCallback(intent: Intent?) {
        val uri = intent?.data ?: return
        if (intent.action != Intent.ACTION_VIEW || uri.scheme != "https" ||
            uri.host != "miau-conta.vercel.app" || uri.path != "/callback/miaugic"
        ) return
        if (uri.toString().length <= 16384) pendingAccountCallback = uri.toString()
        intent.data = null
    }

    override fun onPostResume() {
        // Flutter reapplies its system UI overlays in super.onPostResume().
        // Restore our presentation afterwards, including the API < 30 flags.
        super.onPostResume()
        resumed = true
        updateKeepScreenOn()
        updateSystemBars()
    }

    override fun onPause() {
        resumed = false
        updateKeepScreenOn()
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

    private fun updateKeepScreenOn() {
        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        if (resumed && wantsKeepScreenOn) {
            window.addFlags(flag)
        } else {
            window.clearFlags(flag)
        }
    }

    private val resultsBackup = ResultsBackup(this)

    @Deprecated("Android activity result callback used by FlutterActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!cardScanner.complete(requestCode, resultCode, data) &&
            !resultsBackup.complete(requestCode, resultCode, data)
        ) {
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
