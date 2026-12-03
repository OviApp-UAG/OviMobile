package com.oviapp.ovimobile

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import kotlin.concurrent.thread

internal class EvidencePicker(private val activity: Activity) {
    private companion object {
        const val REQUEST_EVIDENCE = 4014
        // Matches FlutterEvidenceImageProcessor.maxInputBytes.
        const val MAX_INPUT_BYTES = 25_000_000
        const val MAX_PDF_BYTES = 10_000_000
    }

    private var channel: MethodChannel? = null
    private var pending: MethodChannel.Result? = null
    private var byteLimit = MAX_INPUT_BYTES

    fun register(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "com.oviapp.ovimobile/evidence").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickImage" -> pick(result, false)
                    "pickPdf" -> pick(result, true)
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        pending?.success(null)
        pending = null
    }

    @Suppress("DEPRECATION")
    private fun pick(result: MethodChannel.Result, pdf: Boolean) {
        if (pending != null) {
            result.error("BUSY", null, null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = if (pdf) "application/pdf" else "image/*"
            if (!pdf) {
                putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/jpeg", "image/png", "image/webp"))
            }
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        pending = result
        byteLimit = if (pdf) MAX_PDF_BYTES else MAX_INPUT_BYTES
        try {
            activity.startActivityForResult(intent, REQUEST_EVIDENCE)
        } catch (_: RuntimeException) {
            pending = null
            result.error("UNAVAILABLE", null, null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_EVIDENCE) return false
        val result = pending ?: return true
        if (resultCode != Activity.RESULT_OK) {
            pending = null
            result.success(null)
            return true
        }
        val uri = data?.data
        if (uri == null || uri.scheme != ContentResolver.SCHEME_CONTENT) {
            pending = null
            result.error("UNREADABLE", null, null)
            return true
        }

        val resolver = activity.contentResolver
        val limit = byteLimit
        thread(name = "OviEvidencePicker") {
            try {
                val bytes = resolver.openInputStream(uri)?.use { stream ->
                    val output = ByteArrayOutputStream()
                    val buffer = ByteArray(16 * 1024)
                    while (true) {
                        val read = stream.read(buffer)
                        if (read < 0) break
                        if (read > limit - output.size()) throw EvidenceTooLarge()
                        output.write(buffer, 0, read)
                    }
                    output.toByteArray()
                }
                reply(result) {
                    if (bytes == null || bytes.isEmpty()) it.error("UNREADABLE", null, null)
                    else it.success(bytes)
                }
            } catch (_: EvidenceTooLarge) {
                reply(result) { it.error("TOO_LARGE", null, null) }
            } catch (_: IOException) {
                reply(result) { it.error("UNREADABLE", null, null) }
            } catch (_: RuntimeException) {
                reply(result) { it.error("UNREADABLE", null, null) }
            }
        }
        return true
    }

    private fun reply(result: MethodChannel.Result, handle: (MethodChannel.Result) -> Unit) {
        activity.runOnUiThread {
            if (pending === result) {
                pending = null
                handle(result)
            }
        }
    }

    private class EvidenceTooLarge : IOException()
}
