package info.breisner.rensi.iptv.cast

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import info.breisner.rensi.iptv.R

/**
 * Keeps the TV reachable for phones while another app is in front: without a
 * foreground service Android freezes the process and the receiver stops
 * answering. It does nothing else; the receiver itself lives in Dart
 * (cast_receiver_runtime.dart).
 *
 * Type connectedDevice: it has no daily limit (dataSync stops after six hours)
 * and only needs CHANGE_WIFI_MULTICAST_STATE, already declared for discovery.
 */
class CastReceiverService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            val notification = notification(intent)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            // Best effort: the receiver still works while Rensi is in front.
            Log.w(TAG, "receiver service: ${e.javaClass.simpleName}")
            stopSelf()
        }
        // The receiver cannot come back without its Flutter engine.
        return START_NOT_STICKY
    }

    private fun notification(intent: Intent?): Notification {
        val channelName = intent?.getStringExtra(EXTRA_CHANNEL) ?: "Rensi"
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID, channelName, NotificationManager.IMPORTANCE_LOW,
            )
            channel.description = intent?.getStringExtra(EXTRA_CHANNEL_DESC)
            getSystemService(NotificationManager::class.java)
                .createNotificationChannel(channel)
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val open = packageManager.getLeanbackLaunchIntentForPackage(packageName)
            ?: packageManager.getLaunchIntentForPackage(packageName)
        if (open != null) {
            builder.setContentIntent(
                PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE),
            )
        }
        return builder
            .setSmallIcon(R.drawable.ic_stat_rensi)
            .setContentTitle(intent?.getStringExtra(EXTRA_TITLE) ?: "Rensi")
            .setContentText(intent?.getStringExtra(EXTRA_TEXT))
            .setOngoing(true)
            .setShowWhen(false)
            .build()
    }

    companion object {
        private const val TAG = "RENSI_NATIVE"
        private const val CHANNEL_ID = "rensi_cast_receiver"
        private const val NOTIFICATION_ID = 0x5243 // 'RC'
        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"
        const val EXTRA_CHANNEL = "channel"
        const val EXTRA_CHANNEL_DESC = "channelDescription"

        fun intent(context: Context) = Intent(context, CastReceiverService::class.java)
    }
}
