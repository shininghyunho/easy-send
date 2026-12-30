package dev.easysend.easy_send_app

import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat

private const val CHANNEL_ID = "transfer"
private const val NOTIFICATION_ID = 1

/** 전송하는 동안만 실행된다. 전송은 Rust가 하고, 여기서는 Android가 앱의 연결을 끊지 않게만 한다. */
class TransferService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        NotificationManagerCompat.from(this).createNotificationChannel(
            NotificationChannelCompat.Builder(CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_LOW)
                .setName("파일 전송")
                .build()
        )
        val openApp = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("파일 전송 중")
            .setContentIntent(openApp)
            .build()
        try {
            ServiceCompat.startForeground(
                this, NOTIFICATION_ID, notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
            )
        } catch (e: IllegalStateException) {
            // 그 사이 앱이 화면에서 벗어나면 Android가 거부할 수 있다
            Log.w("easy-send", "포그라운드 서비스를 시작하지 못함", e)
            stopSelf()
        }
        return START_NOT_STICKY
    }
}
