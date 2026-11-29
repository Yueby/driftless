package com.driftless.app

import android.content.Context
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build

internal object AudioRouteHelper {
    fun detectCurrentRoute(audioManager: AudioManager): Pair<String, Boolean> {
        val devices = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        if (Build.VERSION.SDK_INT >= 31) {
            devices.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                    it.type == AudioDeviceInfo.TYPE_BLE_SPEAKER ||
                    (Build.VERSION.SDK_INT >= 33 && it.type == AudioDeviceInfo.TYPE_BLE_BROADCAST)
            }?.let { return nameOrDefault(it, "蓝牙 LE Audio") to true }
        }
        devices.firstOrNull {
            it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO
        }?.let { return nameOrDefault(it, "蓝牙音频") to true }
        devices.firstOrNull {
            it.type == AudioDeviceInfo.TYPE_USB_HEADSET || it.type == AudioDeviceInfo.TYPE_USB_DEVICE
        }?.let { return nameOrDefault(it, "USB 音频") to false }
        if (devices.any {
                it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET || it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES
            }) {
            return "有线耳机" to false
        }
        return "扬声器" to false
    }

    fun reportCurrentRoute(context: Context) {
        val audioManager = context.getSystemService(AudioManager::class.java) ?: return
        val (name, isBluetooth) = detectCurrentRoute(audioManager)
        NativeBridge.nativeSetAudioRoute(name, isBluetooth)
    }

    fun registerDeviceCallback(context: Context): AudioDeviceCallback? {
        val audioManager = context.getSystemService(AudioManager::class.java) ?: return null
        val callback = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) {
                reportCurrentRoute(context)
            }

            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) {
                reportCurrentRoute(context)
            }
        }
        reportCurrentRoute(context)
        audioManager.registerAudioDeviceCallback(callback, null)
        return callback
    }

    private fun nameOrDefault(device: AudioDeviceInfo, fallback: String): String =
        device.productName.toString().trim().ifEmpty { fallback }
}
