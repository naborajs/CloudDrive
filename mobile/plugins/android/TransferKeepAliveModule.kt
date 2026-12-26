package me.naborajs.nsclouddrive

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Debug
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReactContextBaseJavaModule
import com.facebook.react.bridge.ReactMethod
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicBoolean

class TransferKeepAliveModule(
  private val reactContext: ReactApplicationContext
) : ReactContextBaseJavaModule(reactContext) {

  override fun getName(): String = "TransferKeepAlive"

  private val discoveryInFlight = AtomicBoolean(false)

  private fun isAllowedLanIpv4(ip: String): Boolean {
    val parts = ip.split(".")
    if (parts.size != 4) return false
    val nums = parts.map { it.toIntOrNull() ?: return false }
    if (nums.any { it < 0 || it > 255 }) return false
    val a = nums[0]
    val b = nums[1]
    return (a == 10) ||
      (a == 192 && b == 168) ||
      (a == 172 && b in 16..31) ||
      (a == 100 && b in 64..127) ||
      (a == 169 && b == 254)
  }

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

  @ReactMethod
  fun discoverCompanionOnLan(timeoutMs: Int, promise: Promise) {
    if (!discoveryInFlight.compareAndSet(false, true)) {
      promise.resolve("[]")
      return
    }
    Thread {
      val results = JSONArray()
      val seen = HashSet<String>()
      var socket: DatagramSocket? = null
      try {
        val safeTimeout = timeoutMs.coerceIn(400, 4000)
        val targets = HashSet<InetAddress>()
        try {
          targets.add(InetAddress.getByName("255.255.255.255"))
        } catch (_: Throwable) {
        }
        try {
          val ifaces = NetworkInterface.getNetworkInterfaces()
          while (ifaces != null && ifaces.hasMoreElements()) {
            val iface = ifaces.nextElement()
            if (!iface.isUp || iface.isLoopback) continue
            for (ia in iface.interfaceAddresses) {
              val bcast = ia.broadcast
              if (bcast is Inet4Address) {
                targets.add(bcast)
              }
            }
          }
        } catch (_: Throwable) {
        }

        socket = DatagramSocket().apply {
          broadcast = true
          soTimeout = 350
        }
        val payload = "NSCD_DISCOVER_V1".toByteArray(Charsets.UTF_8)
        for (target in targets) {
          try {
            socket.send(DatagramPacket(payload, payload.size, target, 58409))
          } catch (_: Throwable) {
          }
        }

        val deadline = System.currentTimeMillis() + safeTimeout
        val buf = ByteArray(2048)
        while (System.currentTimeMillis() < deadline && results.length() < 16) {
          try {
            val pkt = DatagramPacket(buf, buf.size)
            socket.receive(pkt)
            val srcIp = pkt.address?.hostAddress ?: continue
            if (!isAllowedLanIpv4(srcIp)) continue
            val txt = String(pkt.data, pkt.offset, pkt.length, Charsets.UTF_8).trim()
            val obj = JSONObject(txt)
            if (obj.optString("service") != "nscd-companion") continue
            val port = obj.optInt("port", 0)
            if (port !in 1..65535) continue
            // Construct endpoint strictly from the validated UDP source IP + port (ignores untrusted URLs/tunnelUrl).
            val safeEp = "http://$srcIp:$port"
            val pcName = obj.optString("pcName", "Desktop PC").take(48)
            val key = "$pcName|$safeEp"
            if (seen.add(key)) {
              results.put(
                JSONObject().apply {
                  put("service", "nscd-companion")
                  put("pcName", pcName)
                  put("port", port)
                  put("endpoints", JSONArray().put(safeEp))
                }
              )
            }
          } catch (_: java.net.SocketTimeoutException) {
            // continue until deadline
          } catch (_: Throwable) {
            // ignore malformed packet
          }
        }
      } catch (_: Throwable) {
        // Return whatever was discovered
      } finally {
        try {
          socket?.close()
        } catch (_: Throwable) {
        }
        discoveryInFlight.set(false)
        promise.resolve(results.toString())
      }
    }.start()
  }

  @ReactMethod
  fun getSecuritySignals(promise: Promise) {
    try {
      val info = reactContext.applicationInfo
      val isDebuggable = (info.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
      val debuggerAttached = Debug.isDebuggerConnected() || Debug.waitingForDebugger()
      val rootPaths = arrayOf(
        "/system/bin/su",
        "/system/xbin/su",
        "/sbin/su",
        "/data/local/su",
        "/data/local/bin/su",
        "/system/app/Superuser.apk"
      )
      val rootBinaryDetected = rootPaths.any { path ->
        try {
          File(path).exists()
        } catch (_: Throwable) {
          false
        }
      }
      val certSha256 = try {
        val pm = reactContext.packageManager
        val sigBytes = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
          val pi = pm.getPackageInfo(reactContext.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
          pi.signingInfo?.apkContentsSigners?.firstOrNull()?.toByteArray()
        } else {
          @Suppress("DEPRECATION")
          val pi = pm.getPackageInfo(reactContext.packageName, PackageManager.GET_SIGNATURES)
          @Suppress("DEPRECATION")
          pi.signatures?.firstOrNull()?.toByteArray()
        }
        if (sigBytes != null) {
          MessageDigest.getInstance("SHA-256").digest(sigBytes)
            .joinToString("") { "%02x".format(it) }
        } else ""
      } catch (_: Throwable) {
        ""
      }
      val out = JSONObject().apply {
        put("isDebuggable", isDebuggable)
        put("debuggerAttached", debuggerAttached)
        put("rootBinaryDetected", rootBinaryDetected)
        put("certSha256", certSha256)
        put("buildTags", Build.TAGS ?: "")
      }
      promise.resolve(out.toString())
    } catch (_: Throwable) {
      promise.resolve("{}")
    }
  }
}
