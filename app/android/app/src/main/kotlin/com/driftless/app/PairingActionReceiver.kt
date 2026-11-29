package com.driftless.app

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

class PairingActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val seq = intent.getLongExtra(EXTRA_SEQ, 0)
        if (seq <= 0 || !intent.hasExtra(EXTRA_ACCEPT)) return
        try {
            NativeBridge.nativeRespondPairing(seq, intent.getBooleanExtra(EXTRA_ACCEPT, false))
        } catch (error: IllegalStateException) {
            Log.w("PairingActionReceiver", "Could not respond to pairing request", error)
        } finally {
            context.getSystemService(NotificationManager::class.java)
                .cancel(seq.toString(), DriftlessAudioService.PAIRING_NOTIFICATION_ID)
        }
    }

    companion object {
        const val EXTRA_SEQ = "pairing_seq"
        const val EXTRA_ACCEPT = "pairing_accept"
    }
}
