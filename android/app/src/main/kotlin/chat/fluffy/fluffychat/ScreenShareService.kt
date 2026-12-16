package chat.fluffy.fluffychat

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import android.view.Display
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps the app running while the screen is shared. Android only allows capturing the screen while
 * such a service is running, and it must be started after the user has given their consent.
 */
class ScreenShareService : Service() {

    private val displayManager by lazy { getSystemService(DisplayManager::class.java) }
    private var captureDisplayId: Int? = null

    // The WebRTC plugin does not report when the user stops sharing in the system UI. The virtual
    // display it captures from is gone or turned off then.
    private val displayListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) {
            if (displayManager.getDisplay(displayId)?.name == CAPTURE_DISPLAY_NAME) {
                captureDisplayId = displayId
            }
        }

        override fun onDisplayChanged(displayId: Int) {
            if (displayId != captureDisplayId) return
            if (displayManager.getDisplay(displayId)?.state == Display.STATE_OFF) end()
        }

        override fun onDisplayRemoved(displayId: Int) {
            if (displayId == captureDisplayId) end()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        displayManager.registerDisplayListener(displayListener, Handler(Looper.getMainLooper()))
    }

    override fun onDestroy() {
        displayManager.unregisterDisplayListener(displayListener)
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_END) {
            end()
            return START_NOT_STICKY
        }

        try {
            ServiceCompat.startForeground(
                this, NOTIFICATION_ID, createNotification(intent), serviceTypes()
            )
            finishStart(true)
        } catch (e: Exception) {
            Log.e(TAG, "Unable to start the screen share service", e)
            finishStart(false)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun end() {
        captureDisplayId = null
        channel?.invokeMethod("ended", null)
        stopSelf()
    }

    private fun serviceTypes(): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return 0

        var types = ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
        // Other apps are in the foreground while sharing, which would mute the microphone.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        }
        return types
    }

    private fun createNotification(intent: Intent?): Notification {
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Screen share"
        val stopLabel = intent?.getStringExtra(EXTRA_STOP_LABEL) ?: "Stop"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL_ID, title, NotificationManager.IMPORTANCE_LOW)
            )
        }

        val openIntent = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val endIntent = PendingIntent.getService(
            this, 0,
            Intent(this, ScreenShareService::class.java).setAction(ACTION_END),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.notifications_icon)
            .setContentTitle(title)
            .setContentIntent(openIntent)
            .setOngoing(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(0, stopLabel, endIntent)
            .build()
    }

    companion object {
        private const val TAG = "ScreenShareService"
        private const val CHANNEL_NAME = "bonitochat/screen_share"
        private const val CHANNEL_ID = "screen_share"
        private const val NOTIFICATION_ID = 7301
        private const val ACTION_END = "dev.bonito.bonitochat.END_SCREEN_SHARE"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_STOP_LABEL = "stopLabel"

        // Set by OrientationAwareScreenCapturer of flutter_webrtc.
        private const val CAPTURE_DISPLAY_NAME = "WebRTC_ScreenCapture"

        private var channel: MethodChannel? = null
        private var pendingStart: MethodChannel.Result? = null

        private fun finishStart(success: Boolean) {
            pendingStart?.success(success)
            pendingStart = null
        }

        fun register(context: Context, messenger: BinaryMessenger) {
            channel = MethodChannel(messenger, CHANNEL_NAME).apply {
                setMethodCallHandler { call, result ->
                    val intent = Intent(context, ScreenShareService::class.java)
                    when (call.method) {
                        "start" -> {
                            finishStart(false)
                            pendingStart = result
                            intent.putExtra(EXTRA_TITLE, call.argument<String>("title"))
                            intent.putExtra(EXTRA_STOP_LABEL, call.argument<String>("stopLabel"))
                            try {
                                ContextCompat.startForegroundService(context, intent)
                            } catch (e: Exception) {
                                Log.e(TAG, "Unable to start the screen share service", e)
                                finishStart(false)
                            }
                        }
                        "stop" -> {
                            context.stopService(intent)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            }
        }
    }
}
