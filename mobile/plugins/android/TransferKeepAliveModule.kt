package me.naborajs.nsclouddrive

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReactContextBaseJavaModule
import com.facebook.react.bridge.ReactMethod

class TransferKeepAliveModule(
  private val reactContext: ReactApplicationContext
) : ReactContextBaseJavaModule(reactContext) {

  override fun getName(): String = "TransferKeepAlive"

  @ReactMethod
  fun start(title: String, body: String, progress: Int) {
    try {
      val intent = Intent(reactContext, TransferKeepAliveService::class.java).apply {
        action = TransferKeepAliveService.ACTION_START
        putExtra(TransferKeepAliveService.EXTRA_TITLE, title)
        putExtra(TransferKeepAliveService.EXTRA_BODY, body)
        putExtra(TransferKeepAliveService.EXTRA_PROGRESS, progress)
      }
      ContextCompat.startForegroundService(reactContext, intent)
    } catch (_: Throwable) {
      // Ignore on restricted OEM states
    }
  }

  @ReactMethod
  fun update(title: String, body: String, progress: Int) {
    try {
      val nm = reactContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
      val notif = TransferKeepAliveService.buildNotification(reactContext, title, body, progress)
      nm.notify(TransferKeepAliveService.NOTIF_ID, notif)
    } catch (_: Throwable) {
      // ignore
    }
  }

  @ReactMethod
  fun stop() {
    try {
      val intent = Intent(reactContext, TransferKeepAliveService::class.java).apply {
        action = TransferKeepAliveService.ACTION_STOP
      }
      reactContext.startService(intent)
    } catch (_: Throwable) {
      // ignore
    }
  }

  @ReactMethod
  fun showCompleteNotification(title: String, body: String) {
    try {
      TransferKeepAliveService.ensureChannel(reactContext)
      val nm = reactContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
      val notif = NotificationCompat.Builder(reactContext, TransferKeepAliveService.CHANNEL_ID)
        .setSmallIcon(R.mipmap.ic_launcher)
        .setContentTitle(title)
        .setContentText(body)
        .setAutoCancel(true)
        .setPriority(NotificationCompat.PRIORITY_DEFAULT)
        .build()
      val id = TransferKeepAliveService.DONE_NOTIF_BASE_ID + ((System.currentTimeMillis() and 0xFF).toInt())
      nm.notify(id, notif)
    } catch (_: Throwable) {
      // ignore
    }
  }

  @ReactMethod
  fun isIgnoringBatteryOptimizations(promise: Promise) {
    try {
      if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
        promise.resolve(true)
        return
      }
      val pm = reactContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
      promise.resolve(pm?.isIgnoringBatteryOptimizations(reactContext.packageName) ?: false)
    } catch (_: Throwable) {
      promise.resolve(false)
    }
  }

  @ReactMethod
  fun requestBatteryOptimizationExemption(promise: Promise) {
    try {
      if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
        promise.resolve(true)
        return
      }
      val pm = reactContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
      if (pm?.isIgnoringBatteryOptimizations(reactContext.packageName) == true) {
        promise.resolve(true)
        return
      }
      val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
        data = Uri.parse("package:${reactContext.packageName}")
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
      }
      reactContext.startActivity(intent)
      promise.resolve(true)
    } catch (_: Throwable) {
      try {
        val fallback = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
          addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        reactContext.startActivity(fallback)
        promise.resolve(true)
      } catch (_: Throwable) {
        promise.resolve(false)
      }
    }
  }
}
