package __PKG__

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.util.Base64
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/** لیست برنامه‌های نصب‌شده برای «تونل‌سازی جداگانه» (نام، پکیج، آیکن کوچک PNG). */
object AppsChannel {
    private val pool = Executors.newSingleThreadExecutor()

    fun register(engine: FlutterEngine, ctx: android.content.Context) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "nexora/apps").setMethodCallHandler { call, result ->
            when (call.method) {
                "list" -> {
                    val withIcons = call.argument<Boolean>("icons") ?: true
                    pool.execute {
                        try {
                            val out = list(ctx, withIcons)
                            android.os.Handler(android.os.Looper.getMainLooper()).post { result.success(out) }
                        } catch (e: Throwable) {
                            android.os.Handler(android.os.Looper.getMainLooper()).post { result.error("apps", e.toString(), null) }
                        }
                    }
                }
                "packages" -> {
                    pool.execute {
                        val pm = ctx.packageManager
                        val l = try { pm.getInstalledApplications(0).map { it.packageName } } catch (e: Throwable) { emptyList<String>() }
                        android.os.Handler(android.os.Looper.getMainLooper()).post { result.success(l) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun list(ctx: android.content.Context, withIcons: Boolean): List<Map<String, Any?>> {
        val pm = ctx.packageManager
        val apps = pm.getInstalledApplications(0)
        val launcher = HashSet<String>()
        try {
            val i = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            for (r in pm.queryIntentActivities(i, 0)) launcher.add(r.activityInfo.packageName)
        } catch (_: Throwable) {}
        val res = ArrayList<Map<String, Any?>>()
        for (a in apps) {
            if (a.packageName == ctx.packageName) continue
            val isSystem = (a.flags and ApplicationInfo.FLAG_SYSTEM) != 0
            // برنامه‌های سیستمی بدون آیکن لانچر (سرویس‌های پس‌زمینه) نمایش داده نمی‌شوند؛ مثل نمونه‌ی مرجع
            if (isSystem && !launcher.contains(a.packageName)) continue
            val label = try { pm.getApplicationLabel(a).toString() } catch (_: Throwable) { a.packageName }
            val m = HashMap<String, Any?>()
            m["pkg"] = a.packageName
            m["name"] = label
            m["system"] = isSystem
            if (withIcons) m["icon"] = try { icon(pm.getApplicationIcon(a)) } catch (_: Throwable) { null }
            res.add(m)
        }
        res.sortBy { (it["name"] as String).lowercase() }
        return res
    }

    private fun icon(d: Drawable): String {
        val size = 96
        val bmp = if (d is BitmapDrawable && d.bitmap != null) Bitmap.createScaledBitmap(d.bitmap, size, size, true) else {
            val b = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val c = Canvas(b)
            d.setBounds(0, 0, size, size)
            d.draw(c)
            b
        }
        val bo = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.PNG, 90, bo)
        return Base64.encodeToString(bo.toByteArray(), Base64.NO_WRAP)
    }
}
