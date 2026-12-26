package com.glassweb.app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import com.glassweb.app.engine.ServerEnginePlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var enginePlugin: ServerEnginePlugin? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Ask the window for the display's highest refresh rate (60/90/120 Hz ...) so
        // Flutter's vsync follows whatever the screen is capable of instead of being
        // pinned to the panel's default mode.
        applyHighestRefreshRate()
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            // Needed to show the ongoing "local server running" notification on Android 13+.
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATION_PERMISSION)
        }
    }

    @Suppress("DEPRECATION")
    private fun applyHighestRefreshRate() {
        try {
            val display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                windowManager.defaultDisplay
            } ?: return
            val current = display.mode ?: return
            val best = display.supportedModes
                .filter {
                    it.physicalWidth == current.physicalWidth &&
                        it.physicalHeight == current.physicalHeight &&
                        it.refreshRate > current.refreshRate
                }
                .maxByOrNull { it.refreshRate } ?: return
            window.attributes = window.attributes.apply {
                preferredDisplayModeId = best.modeId
            }
        } catch (_: Exception) {
            // Purely an optimisation: any failure just keeps the system default mode.
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val plugin = ServerEnginePlugin(this)
        enginePlugin = plugin
        flutterEngine.plugins.add(plugin)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (enginePlugin?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    companion object {
        private const val REQUEST_NOTIFICATION_PERMISSION = 3001
    }
}
