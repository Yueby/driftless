package com.driftless.app

import android.content.Context
import java.nio.ByteBuffer

object NativeBridge {
    init {
        System.loadLibrary("driftless_ffi")
    }

    external fun nativeInitContext(context: Context)
    external fun nativeInitStorage(storageDir: String, deviceName: String)
    external fun nativeStartUdpProbe(port: Int): String
    external fun nativeStartAudioReceiver(
        port: Int,
        targetBufferMs: Double,
        tryExclusive: Boolean,
        adaptiveJitter: Boolean
    ): String
    external fun nativeSetScreenOff(screenOff: Boolean)
    external fun nativeSetAudioRoute(routeName: String, isBluetooth: Boolean)
    external fun nativeSetPlaybackMuted(muted: Boolean)
    external fun nativeShouldPauseOnNoisy(): Boolean
    external fun nativeStopWithNotice(notice: String)
    external fun nativeStopEngine()
    external fun nativeCaptureStart(sampleRate: Int): Boolean
    external fun nativePushCapture(buffer: ByteBuffer, frames: Int)
    external fun nativeCaptureStop()
    external fun nativeRespondPairing(seq: Long, accept: Boolean): Boolean
    external fun nativeGetSnapshotJson(): String
}
