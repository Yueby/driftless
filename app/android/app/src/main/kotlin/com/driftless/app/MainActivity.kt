package com.driftless.app

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioDeviceCallback
import android.media.AudioManager
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.ResultReceiver
import android.provider.Settings
import android.util.Log
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.Inet4Address
import java.net.NetworkInterface

class MainActivity : FlutterActivity() {
    private var serviceChannel: MethodChannel? = null
    private var audioDeviceCallback: AudioDeviceCallback? = null
    private var captureRequest: MethodChannel.Result? = null
    private var capturePromptPending = false
    private val mainHandler = Handler(Looper.getMainLooper())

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
                    "stopService" -> {
                        startService(serviceIntent(DriftlessAudioService.ACTION_STOP))
                        result.success(null)
                    }
                    "startPlaybackCapture" -> requestPlaybackCapture(result)
                    "stopPlaybackCapture" -> stopPlaybackCapture(result)
                    "openUrl" -> {
                        val url = call.argument<String>("url")
                        if (url == null || !url.startsWith("https://")) {
                            result.error("INVALID_URL", "只能打开 https 链接。", null)
                        } else {
                            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                            result.success(null)
                        }
                    }
                    "getUpdateDir" -> {
                        val directory = File(cacheDir, "updates")
                        directory.mkdirs()
                        if (directory.isDirectory) {
                            result.success(directory.path)
                        } else {
                            result.error("UPDATE_DIR_FAILED", "无法创建更新下载目录。", null)
                        }
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        val file = path?.let { File(it) }
                        when {
                            file == null -> result.error("INSTALL_FAILED", "缺少安装包路径。", null)
                            !file.isFile -> result.error("INSTALL_FAILED", "安装包已不存在，请重新下载。", null)
                            else -> result.success(installApk(file))
                        }
                    }
                    "getLocalIps" -> result.success(localIps())
                    "getSystemAccentColor" -> result.success(systemAccentColor())
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                Log.e("MainActivity", "Service command failed: ${call.method}", error)
                when (call.method) {
                    "getUpdateDir" -> result.error("UPDATE_DIR_FAILED", "无法创建更新下载目录。", null)
                    "installApk" -> {
                        val message = when (error) {
                            is IllegalArgumentException -> "无法共享安装包，请重新下载。"
                            is ActivityNotFoundException -> "系统缺少安装应用或管理安装权限的界面。"
                            is SecurityException -> "系统拒绝访问安装包或启动安装界面。"
                            else -> "无法打开系统安装界面，请重试。"
                        }
                        result.error("INSTALL_FAILED", message, null)
                    }
                    else -> result.error("SERVICE_ERROR", "音频服务操作失败，请重试。", null)
                }
            }
        }
    }

    private fun requestPlaybackCapture(result: MethodChannel.Result) {
        if (captureRequest != null || capturePromptPending) {
            result.error("CAPTURE_BUSY", "正在请求平板声音捕获授权", null)
            return
        }
        captureRequest = result
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            requestProjection()
        } else {
            capturePromptPending = true
            try {
                requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_RECORD_AUDIO)
            } catch (error: RuntimeException) {
                failCaptureStart(error)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun requestProjection() {
        capturePromptPending = true
        try {
            val manager = getSystemService(MediaProjectionManager::class.java)
            startActivityForResult(manager.createScreenCaptureIntent(), REQUEST_PROJECTION)
        } catch (error: RuntimeException) {
            failCaptureStart(error)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_RECORD_AUDIO) return
        capturePromptPending = false
        val request = captureRequest ?: return
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            requestProjection()
        } else {
            captureRequest = null
            request.error("RECORD_AUDIO_DENIED", "需要录音权限", null)
        }
    }

    @Deprecated("Callback for the MediaProjection consent activity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_PROJECTION) return
        capturePromptPending = false
        val request = captureRequest ?: return
        if (resultCode != Activity.RESULT_OK || data == null) {
            captureRequest = null
            request.error("PROJECTION_DENIED", "需要允许屏幕录制才能共享平板声音", null)
            return
        }
        val reply = object : ResultReceiver(mainHandler) {
            override fun onReceiveResult(sampleRate: Int, data: Bundle?) {
                if (captureRequest !== request) return
                captureRequest = null
                if (sampleRate > 0) {
                    request.success(sampleRate)
                } else {
                    request.error(
                        data?.getString(DriftlessAudioService.CAPTURE_ERROR_CODE) ?: "CAPTURE_START_FAILED",
                        data?.getString(DriftlessAudioService.CAPTURE_ERROR_MESSAGE)
                            ?: "无法开始捕获平板声音，请重试",
                        null
                    )
                }
            }
        }
        try {
            startForegroundService(serviceIntent(DriftlessAudioService.ACTION_START_CAPTURE)
                .putExtra(DriftlessAudioService.EXTRA_PROJECTION_RESULT, resultCode)
                .putExtra(DriftlessAudioService.EXTRA_PROJECTION_DATA, data)
                .putExtra(DriftlessAudioService.EXTRA_CAPTURE_REPLY, reply))
        } catch (error: RuntimeException) {
            failCaptureStart(error)
        }
    }

    private fun failCaptureStart(error: RuntimeException) {
        Log.e("MainActivity", "Could not request playback capture", error)
        capturePromptPending = false
        val request = captureRequest
        captureRequest = null
        request?.error("CAPTURE_START_FAILED", "无法开始捕获平板声音，请重试", null)
    }

    private fun stopPlaybackCapture(result: MethodChannel.Result) {
        val request = captureRequest
        captureRequest = null
        request?.error("CAPTURE_CANCELLED", "已取消共享平板声音", null)
        val reply = object : ResultReceiver(mainHandler) {
            override fun onReceiveResult(resultCode: Int, resultData: Bundle?) {
                result.success(null)
            }
        }
        startService(serviceIntent(DriftlessAudioService.ACTION_STOP_CAPTURE)
            .putExtra(DriftlessAudioService.EXTRA_CAPTURE_REPLY, reply))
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
        captureRequest?.error("CAPTURE_CANCELLED", "已取消共享平板声音", null)
        captureRequest = null
        serviceChannel?.setMethodCallHandler(null)
        serviceChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /**
     * Opens the system installer for a downloaded APK. Returns false after sending the user to
     * the "install unknown apps" screen when that permission is still missing.
     */
    private fun installApk(file: File): Boolean {
        if (!packageManager.canRequestPackageInstalls()) {
            startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
            )
            return false
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
        startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        )
        return true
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

    private companion object {
        const val REQUEST_RECORD_AUDIO = 2
        const val REQUEST_PROJECTION = 3
    }
}
