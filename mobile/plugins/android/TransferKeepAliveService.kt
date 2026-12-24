package me.naborajs.nsclouddrive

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
import android.os.PowerManager
import androidx.core.app.NotificationCompat

class TransferKeepAliveService : Service() {
  private var wakeLock: PowerManager.WakeLock? = null

  override fun onCreate() {
    super.onCreate()
    ensureChannel(this)
    try {
      val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
      wakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "NSCloudDrive::TransferWakeLock")?.apply {
        setReferenceCounted(false)
        acquire(MAX_WAKELOCK_MS)
      }
    } catch (_: Throwable) {
      // Non-fatal if device restricts wake lock
    }
  }

  override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
    val action = intent?.action ?: ACTION_START
    if (action == ACTION_STOP) {
      stopSelfCleanly()
      return START_NOT_STICKY
    }

    val title = intent?.getStringExtra(EXTRA_TITLE) ?: "NS Cloud Drive transfer"
    val body = intent?.getStringExtra(EXTRA_BODY) ?: "Running in background..."
    val progress = intent?.getIntExtra(EXTRA_PROGRESS, -1) ?: -1
    val notif = buildNotification(this, title, body, progress)

    if (action == ACTION_START || !isRunning) {
      isRunning = true
      try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
          startForeground(NOTIF_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
          startForeground(NOTIF_ID, notif)
        }
      } catch (_: Throwable) {
        // Fallback if OS rejects foreground promotion
      }
    } else {
      val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
      nm?.notify(NOTIF_ID, notif)
    }

    return START_NOT_STICKY
  }

  private fun stopSelfCleanly() {
    isRunning = false
    try {
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
        stopForeground(STOP_FOREGROUND_REMOVE)
      } else {
        @Suppress("DEPRECATION")
        stopForeground(true)
      }
    } catch (_: Throwable) {
      // ignore
    }
    releaseWakeLock()
    stopSelf()
  }

  private fun releaseWakeLock() {
    try {
      wakeLock?.let {
        if (it.isHeld) it.release()
      }
    } catch (_: Throwable) {
      // ignore
    }
    wakeLock = null
  }

  override fun onTimeout(startId: Int, fgsType: Int) {
    stopSelfCleanly()
  }

  override fun onDestroy() {
    isRunning = false
    releaseWakeLock()
    super.onDestroy()
  }

  override fun onBind(intent: Intent?): IBinder? = null

  companion object {
    const val CHANNEL_ID = "nscd_transfers"
    const val NOTIF_ID = 41002
    const val DONE_NOTIF_BASE_ID = 41100
    const val ACTION_START = "me.naborajs.nsclouddrive.TRANSFER_START"
    const val ACTION_UPDATE = "me.naborajs.nsclouddrive.TRANSFER_UPDATE"
    const val ACTION_STOP = "me.naborajs.nsclouddrive.TRANSFER_STOP"
    const val EXTRA_TITLE = "title"
    const val EXTRA_BODY = "body"
    const val EXTRA_PROGRESS = "progress"
    private const val MAX_WAKELOCK_MS = 6L * 60L * 60L * 1000L

    @Volatile
    private var isRunning = false

    fun ensureChannel(context: Context) {
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) == null) {
          val ch = NotificationChannel(
            CHANNEL_ID,
            "Background Uploads & Downloads",
            NotificationManager.IMPORTANCE_LOW
          ).apply {
            description = "Keeps large file uploads and downloads running when the app is minimized."
            setShowBadge(false)
          }
          nm.createNotificationChannel(ch)
        }
      }
    }

    fun buildNotification(context: Context, title: String, body: String, progress: Int): Notification {
      ensureChannel(context)
      val launchIntent = Intent(context, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
      }
      val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
      } else {
        PendingIntent.FLAG_UPDATE_CURRENT
      }
      val pi = PendingIntent.getActivity(context, 0, launchIntent, piFlags)

      val builder = NotificationCompat.Builder(context, CHANNEL_ID)
        .setSmallIcon(R.mipmap.ic_launcher)
        .setContentTitle(title)
        .setContentText(body)
        .setOngoing(true)
        .setOnlyAlertOnce(true)
        .setPriority(NotificationCompat.PRIORITY_LOW)
        .setCategory(NotificationCompat.CATEGORY_PROGRESS)
        .setContentIntent(pi)

      if (progress in 0..100) {
        builder.setProgress(100, progress, false)
      } else {
        builder.setProgress(0, 0, true)
      }
      return builder.build()
    }
  }
}
