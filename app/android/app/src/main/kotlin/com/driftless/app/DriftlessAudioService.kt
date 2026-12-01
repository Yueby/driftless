package com.driftless.app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.net.wifi.WifiManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.ResultReceiver
import android.util.Log
import org.json.JSONException
import org.json.JSONObject

class DriftlessAudioService : Service() {
    private enum class Mode(val title: String) {
        Idle(""),
        Probe("Driftless UDP 探测"),
        Receiver("Driftless 音频接收"),
        Capture("正在共享平板声音")
    }

    private var mode = Mode.Idle
    private var capture: PlaybackCapture? = null
    private var projection: Pair<MediaProjection, MediaProjection.Callback>? = null
    private var captureStartReply: ResultReceiver? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var audioDeviceCallback: AudioDeviceCallback? = null
    private var audioFocusRequest: AudioFocusRequest? = null
    private var noisyReceiverRegistered = false
    private var receiverPort = 19480
    private var notificationCopy: Pair<String, String>? = null
    private var displayedPairSeq: Long? = null
    private var lastPostedPairSeq = 0L
    private val handler = Handler(Looper.getMainLooper())
    private val notificationTick = object : Runnable {
        override fun run() {
            if (mode != Mode.Receiver) return
            try {
                val snapshot = JSONObject(NativeBridge.nativeGetSnapshotJson())
                updatePairingNotification(snapshot.optJSONObject("pending_pair"))
                val text = when {
                    snapshot.optBoolean("playback_muted") -> "已临时静音（音频焦点暂停）"
                    snapshot.optString("state") == "ReceivingStreaming" -> {
                        val peerName = snapshot.optString("peer_name", "")
                            .takeUnless { it.isBlank() || it == "null" }
                            ?: snapshot.optString("peer_addr", "")
                                .takeUnless { it.isBlank() || it == "null" }
                            ?: "已连接设备"
                        "正在接收 · $peerName"
                    }
                    else -> "等待连接 · 监听端口 $receiverPort"
                }
                val copy = Mode.Receiver.title to text
                if (copy != notificationCopy) {
                    getSystemService(NotificationManager::class.java)
                        .notify(NOTIFICATION_ID, notification(Mode.Receiver, text))
                    notificationCopy = copy
                }
            } catch (error: JSONException) {
                Log.w(TAG, "Could not decode Driftless snapshot", error)
            } catch (error: IllegalStateException) {
                Log.w(TAG, "Could not read Driftless snapshot", error)
            } finally {
                if (mode == Mode.Receiver) handler.postDelayed(this, NOTIFICATION_INTERVAL_MS)
            }
        }
    }
    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (mode == Mode.Receiver &&
                intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY &&
                NativeBridge.nativeShouldPauseOnNoisy()
            ) {
                stopWithNotice("检测到耳机或蓝牙断开，已自动停止接收以防外放")
            }
        }
    }
    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_SCREEN_OFF -> NativeBridge.nativeSetScreenOff(true)
                Intent.ACTION_SCREEN_ON -> NativeBridge.nativeSetScreenOff(false)
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        try {
            NativeBridge.nativeInitContext(applicationContext)
            NativeBridge.nativeInitStorage(applicationContext.filesDir.absolutePath, Build.MODEL)
        } catch (error: RuntimeException) {
            Log.e(TAG, "Could not initialize Driftless storage", error)
        }
        val screenFilter = IntentFilter(Intent.ACTION_SCREEN_OFF).apply {
            addAction(Intent.ACTION_SCREEN_ON)
        }
        registerReceiver(screenReceiver, screenFilter)
        NativeBridge.nativeSetScreenOff(!getSystemService(PowerManager::class.java).isInteractive)
        audioDeviceCallback = AudioRouteHelper.registerDeviceCallback(applicationContext)
        getSystemService(NotificationManager::class.java).createNotificationChannels(listOf(
            NotificationChannel(CHANNEL_ID, "Driftless 音频服务", NotificationManager.IMPORTANCE_LOW),
            NotificationChannel(PAIRING_CHANNEL_ID, "配对请求", NotificationManager.IMPORTANCE_HIGH).apply {
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
        ))
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START_PROBE -> startMode(Mode.Probe, intent)
            ACTION_START_RECEIVER -> startMode(Mode.Receiver, intent)
            ACTION_START_CAPTURE -> startCapture(intent)
            ACTION_STOP_CAPTURE -> {
                if (mode == Mode.Capture) shutdown()
                else if (mode == Mode.Idle) stopSelf(startId)
                intent.parcelable<ResultReceiver>(EXTRA_CAPTURE_REPLY)?.send(0, null)
            }
            ACTION_STOP -> shutdown()
            else -> stopSelf(startId)
        }
        return START_NOT_STICKY
    }

    private fun startMode(nextMode: Mode, intent: Intent) {
        val port = intent.getIntExtra(EXTRA_PORT, 19480)
        val text = if (nextMode == Mode.Receiver) "等待连接 · 监听端口 $port" else "正在监听端口 $port"
        startForeground(
            NOTIFICATION_ID,
            notification(nextMode, text),
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
        )
        if (mode == Mode.Idle) acquireLocks()
        try {
            stopMode()
            when (nextMode) {
                Mode.Probe -> NativeBridge.nativeStartUdpProbe(port)
                Mode.Receiver -> NativeBridge.nativeStartAudioReceiver(
                    port,
                    intent.getDoubleExtra(EXTRA_TARGET_BUFFER_MS, 24.0),
                    intent.getBooleanExtra(EXTRA_TRY_EXCLUSIVE, false),
                    intent.getBooleanExtra(EXTRA_ADAPTIVE_JITTER, true)
                )
                Mode.Idle, Mode.Capture -> return
            }
            mode = nextMode
            if (mode == Mode.Receiver) {
                receiverPort = port
                notificationCopy = mode.title to text
                startReceiverMonitoring()
            }
        } catch (error: RuntimeException) {
            Log.e(TAG, "Could not start ${nextMode.title}", error)
            shutdown()
        }
    }

    private fun startCapture(intent: Intent) {
        val reply = intent.parcelable<ResultReceiver>(EXTRA_CAPTURE_REPLY)
        val consent = intent.parcelable<Intent>(EXTRA_PROJECTION_DATA)
        if (mode == Mode.Capture) {
            reply?.captureError("CAPTURE_BUSY", "平板声音捕获已在运行")
            return
        }
        if (consent == null) {
            reply?.captureError("PROJECTION_DENIED", "需要允许屏幕录制才能共享平板声音")
            if (mode == Mode.Idle) stopSelf()
            return
        }
        try {
            startForeground(
                NOTIFICATION_ID,
                notification(Mode.Capture, "正在捕获设备播放的音频"),
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            )
            val wasIdle = mode == Mode.Idle
            stopMode()
            mode = Mode.Capture
            if (wasIdle) acquireLocks()
            captureStartReply = reply
            val mediaProjection = checkNotNull(
                getSystemService(MediaProjectionManager::class.java)
                    .getMediaProjection(intent.getIntExtra(EXTRA_PROJECTION_RESULT, 0), consent)
            )
            val callback = object : MediaProjection.Callback() {
                override fun onStop() {
                    if (projection?.first === mediaProjection) {
                        endCapture("屏幕录制授权已结束，已停止共享平板声音")
                    }
                }
            }
            projection = mediaProjection to callback
            mediaProjection.registerCallback(callback, handler)
            val rate = getSystemService(AudioManager::class.java)
                .getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE)
                ?.toIntOrNull()?.takeIf { it > 0 }
            val input = PlaybackCapture(mediaProjection, rate, handler,
                onReady = { running, sampleRate ->
                    if (capture === running) {
                        captureStartReply?.send(sampleRate, null)
                        captureStartReply = null
                    }
                },
                onError = { failed ->
                    if (capture === failed) endCapture("无法继续捕获平板声音，已停止共享")
                })
            capture = input
            input.start()
        } catch (error: RuntimeException) {
            Log.e(TAG, "Could not start playback capture", error)
            captureStartReply = null
            reply?.captureError("CAPTURE_START_FAILED", "无法开始捕获平板声音，请重试")
            if (mode == Mode.Capture || mode == Mode.Idle) shutdown()
        }
    }

    private fun endCapture(notice: String) {
        captureStartReply?.captureError("CAPTURE_START_FAILED", notice)
        captureStartReply = null
        shutdown(captureNotice = notice)
    }

    private fun releaseCapture() {
        captureStartReply?.captureError("CAPTURE_CANCELLED", "已取消共享平板声音")
        captureStartReply = null
        capture?.stop()
        capture = null
        projection?.let { (mediaProjection, callback) ->
            mediaProjection.unregisterCallback(callback)
            mediaProjection.stop()
        }
        projection = null
    }

    override fun onDestroy() {
        unregisterReceiver(screenReceiver)
        audioDeviceCallback?.let {
            getSystemService(AudioManager::class.java)?.unregisterAudioDeviceCallback(it)
        }
        audioDeviceCallback = null
        stopMode()
        releaseLocks()
        super.onDestroy()
    }

    private fun startReceiverMonitoring() {
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(noisyReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(noisyReceiver, filter)
        }
        noisyReceiverRegistered = true

        val audioManager = getSystemService(AudioManager::class.java)
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            .setWillPauseWhenDucked(true)
            .setOnAudioFocusChangeListener({ change ->
                if (mode == Mode.Receiver) {
                    when (change) {
                        AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
                        AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK ->
                            NativeBridge.nativeSetPlaybackMuted(true)
                        AudioManager.AUDIOFOCUS_GAIN -> NativeBridge.nativeSetPlaybackMuted(false)
                        AudioManager.AUDIOFOCUS_LOSS ->
                            stopWithNotice("音频焦点被其他应用接管，已停止接收")
                    }
                }
            }, handler)
            .build()
        audioFocusRequest = request
        audioManager.requestAudioFocus(request)
        handler.postDelayed(notificationTick, NOTIFICATION_INTERVAL_MS)
    }

    private fun stopWithNotice(notice: String) {
        try {
            NativeBridge.nativeStopWithNotice(notice)
        } catch (error: IllegalStateException) {
            Log.e(TAG, "Could not stop the Driftless engine", error)
        } finally {
            shutdown(skipNativeStop = true)
        }
    }

    private fun shutdown(skipNativeStop: Boolean = false, captureNotice: String? = null) {
        stopMode(skipNativeStop, captureNotice)
        releaseLocks()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun stopMode(skipNativeStop: Boolean = false, captureNotice: String? = null) {
        val wasRunning = mode != Mode.Idle
        if (mode == Mode.Capture) releaseCapture()
        mode = Mode.Idle
        handler.removeCallbacks(notificationTick)
        notificationCopy = null
        updatePairingNotification(null)
        if (noisyReceiverRegistered) {
            unregisterReceiver(noisyReceiver)
            noisyReceiverRegistered = false
        }
        audioFocusRequest?.let {
            getSystemService(AudioManager::class.java).abandonAudioFocusRequest(it)
        }
        audioFocusRequest = null
        if (!wasRunning || skipNativeStop) return
        try {
            if (captureNotice == null) NativeBridge.nativeStopEngine()
            else NativeBridge.nativeStopWithNotice(captureNotice)
        } catch (error: IllegalStateException) {
            Log.e(TAG, "Could not stop the Driftless engine", error)
        }
    }

    private fun notification(mode: Mode, text: String): Notification {
        val stop = PendingIntent.getService(
            this, 0, Intent(this, DriftlessAudioService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE
        )
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val stopLabel = when (mode) {
            Mode.Receiver -> "停止接收"
            Mode.Capture -> "停止共享"
            else -> "停止探测"
        }
        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_driftless)
            .setContentTitle(mode.title)
            .setContentText(text)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(Notification.Action.Builder(null, stopLabel, stop).build())
            .build()
    }

    private fun updatePairingNotification(pending: JSONObject?) {
        val manager = getSystemService(NotificationManager::class.java)
        val seq = pending?.optLong("seq")?.takeIf { it > 0 }
        displayedPairSeq?.takeIf { it != seq }?.let {
            manager.cancel(it.toString(), PAIRING_NOTIFICATION_ID)
            displayedPairSeq = null
        }
        if (pending == null || seq == null || seq <= lastPostedPairSeq) return
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        if (!manager.areNotificationsEnabled()) return

        fun action(accept: Boolean, label: String): Notification.Action {
            val intent = Intent(this, PairingActionReceiver::class.java)
                .setData(Uri.parse("driftless://pairing/$seq/$accept"))
                .putExtra(PairingActionReceiver.EXTRA_SEQ, seq)
                .putExtra(PairingActionReceiver.EXTRA_ACCEPT, accept)
            val reply = PendingIntent.getBroadcast(this, 0, intent, PendingIntent.FLAG_IMMUTABLE)
            return Notification.Action.Builder(null, label, reply).build()
        }

        val name = pending.optString("name").ifBlank { pending.optString("host") }
        val sas = pending.optString("sas_code")
        val text = "校验码 $sas · 允许后该设备将成为信任设备"
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val notification = Notification.Builder(this, PAIRING_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_driftless)
            .setContentTitle("「$name」请求配对")
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(open)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setTimeoutAfter(30_000)
            .addAction(action(false, "拒绝"))
            .addAction(action(true, "允许"))
            .build()
        manager.notify(seq.toString(), PAIRING_NOTIFICATION_ID, notification)
        lastPostedPairSeq = seq
        displayedPairSeq = seq
    }

    private fun acquireLocks() {
        val power = getSystemService(PowerManager::class.java)
        val wifi = applicationContext.getSystemService(WifiManager::class.java)
        wakeLock = acquireLock("wake lock") {
            power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$TAG:audio").apply { acquire() }
        }
        multicastLock = acquireLock("multicast lock") {
            wifi.createMulticastLock("$TAG:multicast").apply { acquire() }
        }
        wifiLock = acquireLock("low-latency Wi-Fi lock") {
            wifi.createWifiLock(WifiManager.WIFI_MODE_FULL_LOW_LATENCY, "$TAG:low-latency").apply { acquire() }
        }
    }

    private fun <T> acquireLock(name: String, acquire: () -> T): T? = try {
        acquire()
    } catch (error: RuntimeException) {
        Log.w(TAG, "Could not acquire $name", error)
        null
    }

    private fun releaseLocks() {
        wifiLock?.takeIf { it.isHeld }?.release()
        wifiLock = null
        multicastLock?.takeIf { it.isHeld }?.release()
        multicastLock = null
        wakeLock?.takeIf { it.isHeld }?.release()
        wakeLock = null
    }

    companion object {
        const val ACTION_START_PROBE = "com.driftless.app.action.START_PROBE"
        const val ACTION_START_RECEIVER = "com.driftless.app.action.START_RECEIVER"
        const val ACTION_STOP = "com.driftless.app.action.STOP"
        const val ACTION_START_CAPTURE = "com.driftless.app.action.START_CAPTURE"
        const val ACTION_STOP_CAPTURE = "com.driftless.app.action.STOP_CAPTURE"
        const val EXTRA_PROJECTION_RESULT = "projectionResult"
        const val EXTRA_PROJECTION_DATA = "projectionData"
        const val EXTRA_CAPTURE_REPLY = "captureReply"
        const val CAPTURE_ERROR_CODE = "captureErrorCode"
        const val CAPTURE_ERROR_MESSAGE = "captureErrorMessage"
        const val EXTRA_PORT = "port"
        const val EXTRA_TARGET_BUFFER_MS = "target_buffer_ms"
        const val EXTRA_TRY_EXCLUSIVE = "try_exclusive"
        const val EXTRA_ADAPTIVE_JITTER = "adaptive_jitter"
        private const val TAG = "DriftlessAudioService"
        private const val CHANNEL_ID = "driftless_probe"
        private const val PAIRING_CHANNEL_ID = "driftless_pairing"
        private const val NOTIFICATION_ID = 1
        internal const val PAIRING_NOTIFICATION_ID = 2
        private const val NOTIFICATION_INTERVAL_MS = 1500L
    }
}

private inline fun <reified T : android.os.Parcelable> Intent.parcelable(key: String): T? =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        getParcelableExtra(key, T::class.java)
    } else {
        @Suppress("DEPRECATION")
        getParcelableExtra(key)
    }

private fun ResultReceiver.captureError(code: String, message: String) = send(0, Bundle().apply {
    putString(DriftlessAudioService.CAPTURE_ERROR_CODE, code)
    putString(DriftlessAudioService.CAPTURE_ERROR_MESSAGE, message)
})
