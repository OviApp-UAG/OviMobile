package com.oviapp.ovimobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.Intent
import android.net.Uri
import java.io.File

class MainActivity : FlutterActivity() {
    private var pendingResult: MethodChannel.Result? = null
    private var pendingMime = "application/octet-stream"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        BootContextChannel.register(flutterEngine.dartExecutor.binaryMessenger, applicationContext)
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
        if (requestCode != 4040) return
        val callback = pendingResult ?: return
        callback.success(null)
        File(cacheDir, "exports").deleteRecursively()
        pendingResult = null
    }
}
