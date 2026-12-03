package com.oviapp.ovimobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.Intent
import android.app.Activity
import android.app.KeyguardManager
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.util.Log
import java.io.File

class MainActivity : FlutterActivity() {
    private val evidencePicker = EvidencePicker(this)
    private var pendingResult: MethodChannel.Result? = null
    private var pendingUnlock: MethodChannel.Result? = null
    private var pendingMime = "application/octet-stream"

    private fun traceUnlock(event: String) {
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            Log.d("OviLocalUnlock", event)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        BootContextChannel.register(flutterEngine.dartExecutor.binaryMessenger, applicationContext)
        evidencePicker.register(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.oviapp.ovimobile/local_unlock")
            .setMethodCallHandler { call, result ->
                if (call.method != "confirmDeviceCredential") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val keyguard = getSystemService(KeyguardManager::class.java)
                if (keyguard == null || !keyguard.isDeviceSecure) {
                    traceUnlock("Device credential absent")
                    result.success("unavailable")
                    return@setMethodCallHandler
                }
                if (pendingUnlock != null) {
                    result.success("failed")
                    return@setMethodCallHandler
                }
                @Suppress("DEPRECATION")
                val intent = keyguard.createConfirmDeviceCredentialIntent("Desbloquear OviApp", null)
                if (intent == null) {
                    traceUnlock("No credential confirmation intent")
                    result.success("unavailable")
                    return@setMethodCallHandler
                }
                pendingUnlock = result
                try {
                    startActivityForResult(intent, 4006)
                    traceUnlock("Confirmation activity requested")
                } catch (error: Exception) {
                    traceUnlock("Confirmation activity failed: ${error.javaClass.simpleName}")
                    pendingUnlock = null
                    result.success("unavailable")
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.oviapp/exports")
            .setMethodCallHandler { call, result ->
                if (call.method != "shareFile") { result.notImplemented(); return@setMethodCallHandler }
                if (pendingResult != null) { result.error("BUSY", "Hay una exportación abierta.", null); return@setMethodCallHandler }
                val bytes = call.argument<ByteArray>("bytes")
                val name = call.argument<String>("name") ?: "OviApp.xlsx"
                if (bytes == null || bytes.isEmpty()) { result.error("INVALID_FILE", "Archivo vacío.", null); return@setMethodCallHandler }
                pendingResult = result
                pendingMime = call.argument<String>("mimeType") ?: "application/octet-stream"
                val exportDirectory = File(cacheDir, "exports").apply { mkdirs() }
                val safeName = name.replace(Regex("[^A-Za-z0-9._-]"), "_")
                val exportFile = File(exportDirectory, safeName)
                try {
                    exportFile.writeBytes(bytes)
                    val uri = Uri.parse("content://com.oviapp.ovimobile.exports/$safeName")
                    val intent = Intent(Intent.ACTION_SEND).apply {
                        type = pendingMime
                        putExtra(Intent.EXTRA_STREAM, uri)
                        clipData = android.content.ClipData.newUri(contentResolver, safeName, uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    startActivityForResult(Intent.createChooser(intent, "Compartir exportación"), 4040)
                } catch (error: Exception) {
                    exportFile.delete()
                    pendingResult = null
                    result.error("SHARE_FAILED", "No se pudo preparar el archivo.", null)
                }
            }
    }

    @Deprecated("Deprecated in Android, retained for Android 10 support")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (evidencePicker.onActivityResult(requestCode, resultCode, data)) return
        if (requestCode == 4006) {
            val callback = pendingUnlock
            pendingUnlock = null
            traceUnlock(if (resultCode == Activity.RESULT_OK) "Confirmed" else "Cancelled")
            callback?.success(if (resultCode == Activity.RESULT_OK) "unlocked" else "cancelled")
            return
        }
        if (requestCode != 4040) return
        val callback = pendingResult ?: return
        callback.success(null)
        File(cacheDir, "exports").deleteRecursively()
        pendingResult = null
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        evidencePicker.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
