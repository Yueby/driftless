package com.driftless.app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioDeviceCallback
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.net.NetworkInterface

class MainActivity : FlutterActivity() {
    private var serviceChannel: MethodChannel? = null
    private var audioDeviceCallback: AudioDeviceCallback? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        NativeBridge.nativeInitContext(applicationContext)
        try {
            NativeBridge.nativeInitStorage(applicationContext.filesDir.absolutePath, Build.MODEL)
        } catch (error: IllegalStateException) {
            Log.e("MainActivity", "Could not initialize Driftless storage", error)
        }
        NativeBridge.nativeSetScreenOff(!getSystemService(PowerManager::class.java).isInteractive)
        AudioRouteHelper.reportCurrentRoute(applicationContext)
        super.onCreate(savedInstanceState)
    }

    override fun onStart() {
        super.onStart()
        NativeBridge.nativeSetScreenOff(!getSystemService(PowerManager::class.java).isInteractive)
        audioDeviceCallback = AudioRouteHelper.registerDeviceCallback(applicationContext)
    }

    override fun onStop() {
        audioDeviceCallback?.let {
            getSystemService(AudioManager::class.java)?.unregisterAudioDeviceCallback(it)
        }
        audioDeviceCallback = null
        super.onStop()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        serviceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.driftless.app/service")
        serviceChannel?.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getNativeInstanceId" -> result.success(NativeBridge.nativeGetInstanceId())
                    "startProbeService" -> {
                        val port = call.argument<Int>("port")
                        if (port == null || port !in 1..65535) {
                            result.error("INVALID_PORT", "请输入 1–65535 之间的 UDP 端口。", null)
                        } else {
                            startForegroundService(serviceIntent(DriftlessAudioService.ACTION_START_PROBE)
                                .putExtra(DriftlessAudioService.EXTRA_PORT, port))
                            askForNotifications()
                            result.success(null)
                        }
                    }
                    "startReceiverService" -> {
                        val port = call.argument<Int>("port")
                        val targetBufferMs = call.argument<Number>("targetBufferMs")?.toDouble() ?: 24.0
                        val tryExclusive = call.argument<Boolean>("tryExclusive") ?: false
                        val adaptiveJitter = call.argument<Boolean>("adaptiveJitter") ?: true
                        if (port == null || port !in 1..65535) {
                            result.error("INVALID_PORT", "请输入 1–65535 之间的端口。", null)
                        } else if (!targetBufferMs.isFinite() || targetBufferMs <= 0.0) {
                            result.error("INVALID_BUFFER", "请输入大于 0 毫秒的目标缓冲。", null)
                        } else {
                            startForegroundService(serviceIntent(DriftlessAudioService.ACTION_START_RECEIVER)
                                .putExtra(DriftlessAudioService.EXTRA_PORT, port)
                                .putExtra(DriftlessAudioService.EXTRA_TARGET_BUFFER_MS, targetBufferMs)
                                .putExtra(DriftlessAudioService.EXTRA_TRY_EXCLUSIVE, tryExclusive)
                                .putExtra(DriftlessAudioService.EXTRA_ADAPTIVE_JITTER, adaptiveJitter))
                            askForNotifications()
                            result.success(null)
                        }
                    }
                    "setTargetBufferMs" -> {
                        val targetBufferMs = call.argument<Number>("targetBufferMs")?.toDouble()
                        if (targetBufferMs == null || !targetBufferMs.isFinite() || targetBufferMs <= 0.0) {
                            result.error("INVALID_BUFFER", "请输入大于 0 毫秒的目标缓冲。", null)
                        } else {
                            NativeBridge.nativeSetTargetBufferMs(targetBufferMs)
                            result.success(null)
                        }
                    }
                    "setAdaptiveJitter" -> {
                        val enabled = call.argument<Boolean>("enabled")
                        if (enabled == null) {
                            result.error("INVALID_ADAPTIVE_JITTER", "请选择开启或关闭自适应抗抖动。", null)
                        } else {
                            NativeBridge.nativeSetAdaptiveJitter(enabled)
                            result.success(null)
                        }
                    }
                    "stopService" -> {
                        startService(serviceIntent(DriftlessAudioService.ACTION_STOP))
                        result.success(null)
                    }
                    "getLocalIps" -> result.success(localIps())
                    "getSystemAccentColor" -> result.success(systemAccentColor())
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                Log.e("MainActivity", "Service command failed: ${call.method}", error)
                result.error("SERVICE_ERROR", "音频服务操作失败，请重试。", null)
            }
        }
    }

    private fun askForNotifications() {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
            !getPreferences(MODE_PRIVATE).getBoolean("asked_for_notifications", false)
        ) {
            getPreferences(MODE_PRIVATE).edit().putBoolean("asked_for_notifications", true).apply()
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        serviceChannel?.setMethodCallHandler(null)
        serviceChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun serviceIntent(action: String) = Intent(this, DriftlessAudioService::class.java).setAction(action)

    private fun localIps(): List<String> = NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
        .filter { it.isUp && !it.isLoopback }
        .flatMap { it.inetAddresses.toList() }
        .filterIsInstance<Inet4Address>()
        .mapNotNull { it.hostAddress }
        .distinct()
        .sorted()

    private fun systemAccentColor(): Int? = if (Build.VERSION.SDK_INT >= 31) {
        try {
            applicationContext.getColor(android.R.color.system_accent1_500)
        } catch (_: Exception) {
            null
        }
    } else {
        null
    }
}
