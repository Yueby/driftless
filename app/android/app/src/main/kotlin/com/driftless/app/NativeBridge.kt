package com.driftless.app

import android.content.Context

object NativeBridge {
    init {
        System.loadLibrary("driftless_ffi")
    }

    external fun nativeInitContext(context: Context)
    external fun nativeInitStorage(storageDir: String, deviceName: String)
    external fun nativeGetInstanceId(): Long
    external fun nativeStartUdpProbe(port: Int): String
    external fun nativeStartAudioReceiver(
        port: Int,
        targetBufferMs: Double,
        tryExclusive: Boolean,
        adaptiveJitter: Boolean
    ): String
    external fun nativeSetScreenOff(screenOff: Boolean)
    external fun nativeSetAudioRoute(routeName: String, isBluetooth: Boolean)
    external fun nativeSetAdaptiveJitter(enabled: Boolean)
    external fun nativeSetPlaybackMuted(muted: Boolean)
    external fun nativeShouldPauseOnNoisy(): Boolean
    external fun nativeStopWithNotice(notice: String)
    external fun nativeSetTargetBufferMs(targetBufferMs: Double)
    external fun nativeStopEngine()
    external fun nativeRespondPairing(seq: Long, accept: Boolean): Boolean
    external fun nativeGetSnapshotJson(): String
}
