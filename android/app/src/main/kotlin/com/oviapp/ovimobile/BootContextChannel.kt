package com.oviapp.ovimobile

import android.content.Context
import android.os.SystemClock
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Contexto de arranque para contrastar el tiempo de las capturas (MOB-021).
 *
 * Entrega dos valores del sistema que la aplicación no puede leer desde
 * Dart: el contador de arranques (`Settings.Global.BOOT_COUNT`, que aumenta
 * en cada reinicio) y el tiempo desde el arranque, incluido el reposo
 * (`SystemClock.elapsedRealtime`). No usa el reloj de pared ni pide permisos.
 */
object BootContextChannel {
    private const val NAME = "com.oviapp.ovimobile/boot_context"

    fun register(messenger: BinaryMessenger, context: Context) {
        val resolver = context.applicationContext.contentResolver
        MethodChannel(messenger, NAME).setMethodCallHandler { call, result ->
            if (call.method != "snapshot") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val bootCount = Settings.Global.getInt(resolver, Settings.Global.BOOT_COUNT)
                result.success(
                    mapOf(
                        "boot_count" to bootCount,
                        "elapsed_realtime_ms" to SystemClock.elapsedRealtime(),
                    ),
                )
            } catch (error: Settings.SettingNotFoundException) {
                // Sin contador de arranques no hay contexto comprobable.
                result.success(null)
            } catch (error: SecurityException) {
                result.success(null)
            }
        }
    }
}
