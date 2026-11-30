package com.driftless.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.io.IOException

/**
 * Starts the receiver after the tablet reboots when "launch at startup" is enabled, so the
 * tablet works as a speaker without anyone opening the app first.
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        val settings = try {
            JSONObject(File(context.filesDir, "settings.json").readText())
        } catch (error: IOException) {
            return
        } catch (error: JSONException) {
            Log.w(TAG, "Could not read Driftless settings", error)
            return
        }
        if (!settings.optBoolean("launch_at_startup", false)) return
        val port = settings.optInt("receiver_port", 19480).takeIf { it in 1..65535 } ?: 19480
        val targetBufferMs = settings.optDouble("target_buffer_ms", 24.0)
            .takeIf { it.isFinite() && it > 0.0 } ?: 24.0
        try {
            context.startForegroundService(
                Intent(context, DriftlessAudioService::class.java)
                    .setAction(DriftlessAudioService.ACTION_START_RECEIVER)
                    .putExtra(DriftlessAudioService.EXTRA_PORT, port)
                    .putExtra(DriftlessAudioService.EXTRA_TARGET_BUFFER_MS, targetBufferMs)
                    .putExtra(
                        DriftlessAudioService.EXTRA_TRY_EXCLUSIVE,
                        settings.optBoolean("try_exclusive", false)
                    )
                    .putExtra(
                        DriftlessAudioService.EXTRA_ADAPTIVE_JITTER,
                        settings.optBoolean("adaptive_jitter", true)
                    )
            )
        } catch (error: RuntimeException) {
            Log.w(TAG, "Could not start the receiver after boot", error)
        }
    }

    private companion object {
        const val TAG = "BootReceiver"
    }
}
