package __PKG__

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.cos
import kotlin.math.sin

/**
 * نوتیفیکیشن اتصال با متن زنده: دانلود/آپلود، پرچم کشور و «رقص نور»
 * (رنگ آیکون هر ثانیه عوض می‌شود).
 *
 * خودِ سرویس VPN (flutter_v2ray) نوتیفیکیشنش فقط عنوان دارد و برای
 * به‌روزرسانی باید سرویس را از نو راه انداخت. این Foreground Service
 * جدا با همان id نوتیفیکیشن می‌نشیند و هر ثانیه محتوایش را از سمت Dart
 * (کانال `privpn/notif`) بازنویسی می‌کند؛ VPN دست نمی‌خورد.
 *
 * آیکون‌های رنگی (پرچم و رینگ رقص نور) Bitmap‌اند چون نوتیفیکیشن عکس
 * رنگی را فقط در setLargeIcon قبول می‌کند.
 */
object ConnNotificationChannel {
    const val CHANNEL = "privpn/notif"
    const val ID = 1

    /**
     * وقتی کاربر «قطع اتصال» را از خود نوتیفیکیشن می‌زند: یک broadcast
     * به MainActivity، که آن را به Dart (کانال `privpn/notif`، متد
     * `disconnect`) می‌رساند تا اتصال مثل دکمه‌ی داخل اپ تمیز بسته شود.
     */

    fun register(engine: FlutterEngine, context: Context) {
        val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "show", "update" -> {
                        if (call.method == "show") {
                            val i = Intent(context, ConnNotificationService::class.java)
                            i.putExtra("disconnectLabel", call.argument<String>("disconnectLabel") ?: "قطع اتصال")
                            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(i) else context.startService(i)
                        }
                        ConnNotificationService.latest = mapOf(
                            "title" to (call.argument<String>("title") ?: ""),
                            "country" to (call.argument<String>("country") ?: ""),
                            "up" to (call.argument<Int>("up") ?: 0),
                            "down" to (call.argument<Int>("down") ?: 0),
                            "secs" to (call.argument<Int>("secs") ?: 0),
                        )
                        result.success(null)
                    }
                    "hide" -> {
                        context.stopService(Intent(context, ConnNotificationService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("notif_error", e.message, null)
            }
        }
        // «قطع اتصال» در نوتیفیکیشن با broadcast می‌آید؛ آن را به Dart برسان
        // تا اپ همان مسیر disconnect() خودش را طی کند.
        context.registerReceiver(object : android.content.BroadcastReceiver() {
            override fun onReceive(c: Context?, i: Intent?) {
                if (i?.action == ACTION_DISCONNECT) {
                    android.os.Handler(android.os.Looper.getMainLooper()).post {
                        channel.invokeMethod("disconnect", null)
                    }
                }
            }
        }, android.content.IntentFilter(ACTION_DISCONNECT), Context.RECEIVER_NOT_EXPORTED)
    }

    /** سرویس STOP را می‌زند: هر دو موتور وصل را قطع کن، بعد به Dart هم خبر بده. */
    internal fun requestDisconnect(context: Context) {
        // چرا مستقیم سرویس‌های VPN؟ کاربر ممکن است اپ را بسته باشد و
        // MainActivity (که receiver و کانال را دارد) نابود شده باشد؛ آن‌وقت
        // broadcast به جایی نمی‌رسید و «قطع اتصال» هیچ کاری نمی‌کرد.
        try {
            val stop = Intent(context, com.github.blueboytm.flutter_v2ray.v2ray.services.V2rayVPNService::class.java)
                .putExtra("COMMAND", com.github.blueboytm.flutter_v2ray.v2ray.utils.AppConfigs.V2RAY_SERVICE_COMMANDS.STOP_SERVICE)
            context.startService(stop)
        } catch (_: Exception) {
        }
        try {
            // موتور Firefox: سرویسش با ACTION_STOP خودش را تمیز خاموش می‌کند.
            val ff = Intent(context, com.privpn.privpn_client.firefox.CoreService::class.java)
                .setAction("com.privpn.privpn_client.firefox.STOP")
            context.startService(ff)
        } catch (_: Exception) {
        }
        // و اگر اپ هنوز باز است، state خودش هم بسته شود.
        context.sendBroadcast(Intent(ACTION_DISCONNECT).setPackage(context.packageName))
    }

    const val ACTION_DISCONNECT = "ir.dicode.privpn.DISCONNECT"
}

class ConnNotificationService : Service() {
    companion object {
        @Volatile
        var latest: Map<String, Any?> = emptyMap()

        private const val CHANNEL_ID = "privpn_conn"

        fun fmtBytes(n: Int): String {
            if (n < 1024) return "$n B"
            val kb = n / 1024.0
            if (kb < 1024) return String.format("%.1f KB", kb)
            val mb = kb / 1024.0
            if (mb < 1024) return String.format("%.1f MB", mb)
            return String.format("%.2f GB", mb / 1024.0)
        }

        fun fmtDur(s: Int): String {
            val h = s / 3600
            val m = (s % 3600) / 60
            val sec = s % 60
            return if (h > 0) String.format("%d:%02d:%02d", h, m, sec) else String.format("%02d:%02d", m, sec)
        }

        /** آیکون رنگی رقص نور: چند کمان با رنگ چرخان در هر ثانیه. */
        fun ringIcon(t: Int, color: Int, size: Int): Bitmap {
            val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val c = Canvas(bmp)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = size * 0.09f
            }
            val r = size / 2f - paint.strokeWidth
            val cx = size / 2f
            val cy = size / 2f
            for (k in 0 until 5) {
                val hue = ((t * 40 + k * 72) % 360).toFloat()
                paint.color = if (k == 0) color else Color.HSVToColor(floatArrayOf(hue, 0.75f, 1f))
                val start = ((t * 18 + k * 72) % 360).toFloat()
                c.drawArc(cx - r, cy - r, cx + r, cy + r, start, 52f, false, paint)
            }
            val a = Math.toRadians(((t * 18) % 360).toDouble())
            paint.style = Paint.Style.FILL
            paint.color = Color.WHITE
            c.drawCircle((cx + r * cos(a)).toFloat(), (cy + r * sin(a)).toFloat(), size * 0.07f, paint)
            return bmp
        }

        /** پرچم ساده: نوارهای افقی با رنگ‌های کشور (بدون فایل تصویر). */
        fun flagIcon(code: String, h: Int): Bitmap {
            val w = (h * 1.5f).toInt()
            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val c = Canvas(bmp)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            val bands = flagColors(code)
            val bh = h.toFloat() / bands.size
            for ((i, col) in bands.withIndex()) {
                paint.color = col
                c.drawRect(0f, i * bh, w.toFloat(), (i + 1) * bh, paint)
            }
            return bmp
        }

        fun flagColors(code: String): List<Int> {
            fun hx(s: String) = Color.parseColor(s)
            return when (code.uppercase()) {
                "IR" -> listOf(hx("#239F40"), hx("#FFFFFF"), hx("#DA0000"))
                "DE" -> listOf(hx("#000000"), hx("#DD0000"), hx("#FFCE00"))
                "FR" -> listOf(hx("#0055A4"), hx("#FFFFFF"), hx("#EF4135"))
                "US" -> listOf(hx("#B22234"), hx("#FFFFFF"), hx("#3C3B6E"))
                "NL" -> listOf(hx("#AE1C28"), hx("#FFFFFF"), hx("#21468B"))
                "PL" -> listOf(hx("#FFFFFF"), hx("#DC143C"))
                "SG" -> listOf(hx("#ED2939"), hx("#FFFFFF"))
                "JP" -> listOf(hx("#FFFFFF"), hx("#BC002D"), hx("#FFFFFF"))
                "LT" -> listOf(hx("#FDB913"), hx("#006A44"), hx("#C1272D"))
                "TR" -> listOf(hx("#E30A17"), hx("#FFFFFF"), hx("#E30A17"))
                "GB" -> listOf(hx("#012169"), hx("#FFFFFF"), hx("#C8102E"))
                "RU" -> listOf(hx("#FFFFFF"), hx("#0039A6"), hx("#D52B1E"))
                "CA" -> listOf(hx("#FF0000"), hx("#FFFFFF"), hx("#FF0000"))
                "IN" -> listOf(hx("#FF9933"), hx("#FFFFFF"), hx("#138808"))
                "SE" -> listOf(hx("#006AA7"), hx("#FECC00"), hx("#006AA7"))
                "FI" -> listOf(hx("#FFFFFF"), hx("#002F6C"), hx("#FFFFFF"))
                "CH" -> listOf(hx("#D52B1E"), hx("#FFFFFF"), hx("#D52B1E"))
                "BR" -> listOf(hx("#009C3B"), hx("#FFDF00"), hx("#002776"))
                "AU" -> listOf(hx("#012169"), hx("#FFFFFF"), hx("#E4002B"))
                else -> listOf(hx("#334155"), hx("#64748B"), hx("#334155"))
            }
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var tick = 0
    private var foreground = false
    private var label = "قطع اتصال"
    private val ticker = object : Runnable {
        override fun run() {
            tick++
            rebuild()
            handler.postDelayed(this, 1000)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.getBooleanExtra("STOP", false) == true) {
            // «قطع اتصال» از نوتیفیکیشن: اپ باید مثل دکمه‌ی داخلش اتصال را ببندد
            // (آمار، جلسه و UI هم به‌روز شوند)؛ خودمان فقط نوتیفیکیشن را برمی‌داریم.
            ConnNotificationChannel.requestDisconnect(this)
            stopSelf()
            return START_NOT_STICKY
        }
        label = intent?.getStringExtra("disconnectLabel") ?: label
        handler.removeCallbacks(ticker)
        ticker.run()
        return START_STICKY
    }

    private fun rebuild() {
        val m = latest
        val title = (m["title"] as? String).orEmpty().ifBlank { "Privpn VPN" }
        val country = (m["country"] as? String).orEmpty().uppercase()
        val up = (m["up"] as? Int) ?: 0
        val down = (m["down"] as? Int) ?: 0
        val secs = (m["secs"] as? Int) ?: 0

        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Privpn connection", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) }
            )
        }

        val hue = ((tick * 40) % 360).toFloat()
        val color = Color.HSVToColor(floatArrayOf(hue, 0.8f, 1f))
        val ring = ringIcon(tick, color, 96)

        // آیکون بزرگ: پرچم کشور (اگر معلوم باشد) وگرنه رینگ رقص نور.
        val large = if (country.length == 2) flagIcon(country, 96) else ring

        val sub = buildString {
            append("↓ ").append(fmtBytes(down))
            append("   ↑ ").append(fmtBytes(up))
            append("   ⏱ ").append(fmtDur(secs))
            if (country.isNotEmpty()) append("   ").append(country)
        }
        val big = buildString {
            append("دانلود: ").append(fmtBytes(down))
            append("   •   آپلود: ").append(fmtBytes(up))
            append("\nمدت: ").append(fmtDur(secs))
            if (country.isNotEmpty()) append("   •   کشور: ").append(country)
        }

        val flags = if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT else PendingIntent.FLAG_UPDATE_CURRENT
        val stopPi = PendingIntent.getService(this, 1,
            Intent(this, ConnNotificationService::class.java).putExtra("STOP", true), flags)
        val open = packageManager.getLaunchIntentForPackage(packageName)
        val openPi = open?.let { PendingIntent.getActivity(this, 0, it, flags) }

        val b = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(applicationInfo.icon)
            .setLargeIcon(large)
            .setContentTitle(title)
            .setContentText(sub)
            .setStyle(NotificationCompat.BigTextStyle().bigText(big))
            .setColor(color)
            .setColorized(true)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setShowWhen(false)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .addAction(0, label, stopPi)
        if (openPi != null) b.setContentIntent(openPi)

        if (!foreground) {
            foreground = true
            startForeground(ConnNotificationChannel.ID, b.build())
        } else {
            nm.notify(ConnNotificationChannel.ID, b.build())
        }
    }

    override fun onDestroy() {
        handler.removeCallbacks(ticker)
        super.onDestroy()
    }
}
