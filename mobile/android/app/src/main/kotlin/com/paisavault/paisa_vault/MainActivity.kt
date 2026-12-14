package com.paisavault.paisa_vault

import android.Manifest
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Bundle
import android.os.Build
import android.speech.SpeechRecognizer
import android.util.Base64
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var pendingPermission: MethodChannel.Result? = null
    private var channel: MethodChannel? = null

    /** Debug builds stay open so store screenshots can be taken; every release build is protected. */
    private fun isDebuggable() = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    override fun onCreate(savedInstanceState: Bundle?) {
        // The whole app: no screenshots, no screen recording, a blank card in the app switcher.
        if (!isDebuggable()) {
            window.setFlags(
                WindowManager.LayoutParams.FLAG_SECURE,
                WindowManager.LayoutParams.FLAG_SECURE,
            )
        }
        super.onCreate(savedInstanceState)
    }

    private fun granted() =
        ContextCompat.checkSelfPermission(this, Manifest.permission.RECEIVE_SMS) == PackageManager.PERMISSION_GRANTED

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paisa_vault/sms")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasPermission" -> result.success(granted())
                "requestPermission" -> {
                    if (granted()) {
                        result.success(true)
                    } else {
                        pendingPermission = result
                        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.RECEIVE_SMS), 1)
                    }
                }
                "pending" -> result.success(
                    SmsStage(this).pending().map {
                        mapOf(
                            "id" to it.id, "sender" to it.sender, "body" to it.body,
                            "receivedAt" to it.receivedAtMillis, "sub" to it.subscriptionId,
                        )
                    }
                )
                "acknowledge" -> {
                    val ids = call.argument<List<String>>("ids") ?: emptyList()
                    SmsStage(this).acknowledge(ids.toSet())
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        SmsEvents.listener = { ch.invokeMethod("arrived", null) }
        // Free storage, so the model download can say "not enough space" before it starts.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paisa_vault/storage")
            .setMethodCallHandler { call, result ->
                if (call.method == "freeBytes") {
                    try {
                        result.success(android.os.StatFs(filesDir.path).availableBytes)
                    } catch (e: Exception) {
                        result.success(null)
                    }
                } else {
                    result.notImplemented()
                }
            }
        // Keeps the screen on while the model downloads, so the download is not interrupted.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paisa_vault/display")
            .setMethodCallHandler { call, result ->
                if (call.method == "keepAwake") {
                    val on = call.arguments as? Boolean ?: false
                    runOnUiThread {
                        if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        // Voice entry must never use a cloud recogniser. The speech plugin silently falls back to the
        // default recogniser when no on-device one exists, so the app asks here first.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paisa_vault/speech")
            .setMethodCallHandler { call, result ->
                if (call.method == "onDeviceAvailable") {
                    result.success(
                        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                            SpeechRecognizer.isOnDeviceRecognitionAvailable(this)
                    )
                } else {
                    result.notImplemented()
                }
            }
        // The biometric copy of the vault key, locked by the Keystore (see BioKey).
        val bio = BioKey(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paisa_vault/bio_key")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "exists" -> result.success(bio.exists())
                        "save" -> {
                            bio.save(Base64.decode(call.arguments as String, Base64.NO_WRAP))
                            result.success(null)
                        }
                        "read" -> bio.read(call.arguments as? String ?: "Open the private vault", result)
                        "delete" -> {
                            bio.delete()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("bio_key", e.javaClass.simpleName, null)
                }
            }
        // FLAG_SECURE blocks screenshots and recordings and blanks the app switcher card. It is set for
        // the whole app in onCreate; a page asking to turn it on is then a no-op.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paisa_vault/screen")
            .setMethodCallHandler { call, result ->
                if (call.method == "setProtected") {
                    val on = call.arguments as? Boolean ?: false
                    runOnUiThread {
                        if (on) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        // The whole app stays protected in release builds; only a debug build
                        // lets a page open the screen again.
                        else if (isDebuggable()) window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        SmsEvents.listener = null
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code == 1) {
            pendingPermission?.success(granted())
            pendingPermission = null
        }
    }
}
