package com.driftless.app

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.projection.MediaProjection
import android.os.Handler
import android.os.Process
import android.util.Log
import java.nio.ByteBuffer
import java.nio.ByteOrder

internal class PlaybackCapture(
    projection: MediaProjection,
    requestedRate: Int?,
    private val handler: Handler,
    private val onReady: (PlaybackCapture, Int) -> Unit,
    private val onError: (PlaybackCapture) -> Unit
) {
    private val record = openRecord(projection, requestedRate)
    private val worker = Thread(::capture, "Driftless playback capture")
    @Volatile private var running = false

    fun start() {
        running = true
        worker.start()
    }

    fun stop() {
        running = false
        try {
            if (record.recordingState == AudioRecord.RECORDSTATE_RECORDING) record.stop()
        } catch (error: IllegalStateException) {
            Log.w(TAG, "Could not stop AudioRecord", error)
        } finally {
            worker.join()
            record.release()
        }
    }

    private fun capture() {
        try {
            try {
                Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            } catch (error: SecurityException) {
                Log.w(TAG, "Could not raise capture thread priority", error)
            }
            val rate = record.sampleRate
            val framesPerRead = (rate / 100).coerceAtLeast(1)
            val floatBuffer = directBuffer(framesPerRead * FLOAT_FRAME_BYTES)
            val pcm16 = record.audioFormat == AudioFormat.ENCODING_PCM_16BIT
            val input = if (pcm16) directBuffer(framesPerRead * PCM16_FRAME_BYTES) else floatBuffer
            val frameBytes = if (pcm16) PCM16_FRAME_BYTES else FLOAT_FRAME_BYTES
            check(NativeBridge.nativeCaptureStart(rate))
            handler.post { onReady(this, rate) }
            while (running) {
                val bytes = record.read(input, input.capacity(), AudioRecord.READ_BLOCKING)
                if (!running) break
                check(bytes >= 0) { "AudioRecord.read failed: $bytes" }
                val frames = bytes / frameBytes
                if (frames == 0) continue
                if (pcm16) {
                    for (sample in 0 until frames * CHANNELS) {
                        floatBuffer.putFloat(sample * Float.SIZE_BYTES,
                            input.getShort(sample * Short.SIZE_BYTES) / 32768f)
                    }
                }
                NativeBridge.nativePushCapture(floatBuffer, frames)
            }
        } catch (error: RuntimeException) {
            Log.e(TAG, "Could not read tablet playback", error)
            if (running) handler.post { onError(this) }
        } finally {
            NativeBridge.nativeCaptureStop()
        }
    }

    private companion object {
        const val TAG = "PlaybackCapture"
        const val CHANNELS = 2
        const val FLOAT_FRAME_BYTES = CHANNELS * Float.SIZE_BYTES
        const val PCM16_FRAME_BYTES = CHANNELS * Short.SIZE_BYTES

        fun directBuffer(bytes: Int): ByteBuffer =
            ByteBuffer.allocateDirect(bytes).order(ByteOrder.nativeOrder())

        fun openRecord(projection: MediaProjection, requestedRate: Int?): AudioRecord {
            val config = AudioPlaybackCaptureConfiguration.Builder(projection)
                .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                .addMatchingUsage(AudioAttributes.USAGE_GAME)
                .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                .build()
            var lastError: RuntimeException? = null
            for (encoding in intArrayOf(AudioFormat.ENCODING_PCM_FLOAT, AudioFormat.ENCODING_PCM_16BIT)) {
                for (rate in listOfNotNull(requestedRate, AudioFormat.SAMPLE_RATE_UNSPECIFIED).distinct()) {
                    try {
                        val format = AudioFormat.Builder()
                            .setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
                            .setEncoding(encoding)
                            .setSampleRate(rate)
                            .build()
                        val record = AudioRecord.Builder()
                            .setAudioPlaybackCaptureConfig(config)
                            .setAudioFormat(format)
                            .build()
                        try {
                            check(record.state == AudioRecord.STATE_INITIALIZED)
                            record.startRecording()
                            check(record.recordingState == AudioRecord.RECORDSTATE_RECORDING)
                        } catch (error: RuntimeException) {
                            record.release()
                            throw error
                        }
                        return record
                    } catch (error: IllegalArgumentException) {
                        lastError = error
                    } catch (error: UnsupportedOperationException) {
                        lastError = error
                    } catch (error: IllegalStateException) {
                        lastError = error
                    }
                }
            }
            throw IllegalStateException("Could not initialize playback AudioRecord", lastError)
        }
    }
}
