package com.aytackayin.guvenlik_kamerasi

import android.Manifest
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private var etkin: MainActivity? = null

        /** Uygulama ön plandayken gelen zili Flutter'a iletir. */
        fun zilGeldi(id: String) {
            val a = etkin ?: return
            Handler(Looper.getMainLooper()).post { a.kanal?.invokeMethod("zilGeldi", id) }
        }
    }

    private var kanal: MethodChannel? = null
    private var acilisZili: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        acilisZili = intent?.getStringExtra(ZilServisi.EK_ZIL)
        if (acilisZili != null) kilitUstundeGoster()
        super.onCreate(savedInstanceState)
    }

    override fun onResume() {
        super.onResume()
        etkin = this
    }

    override fun onPause() {
        if (etkin === this) etkin = null
        super.onPause()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val id = intent.getStringExtra(ZilServisi.EK_ZIL) ?: return
        kilitUstundeGoster()
        kanal?.invokeMethod("zilGeldi", id)
    }

    private fun kilitUstundeGoster() {
        // bildirim zil ekranının üstünde kalmasın: sesi uygulama sürdürür
        ZilServisi.bildirimiKaldir(this)
        ZilServisi.sesCal(this)
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        kanal = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "guvenlik/zil").apply {
            setMethodCallHandler { c, r ->
                when (c.method) {
                    "acilisZili" -> { r.success(acilisZili); acilisZili = null }
                    "servisiGuncelle" -> { ZilServisi.guncelle(this@MainActivity); r.success(null) }
                    "sustur" -> { ZilServisi.sustur(this@MainActivity); r.success(null) }
                    "izinler" -> r.success(izinler())
                    "mimariler" -> r.success(Build.SUPPORTED_ABIS.toList())
                    "apkKur" -> r.success(apkKur(c.arguments as String))
                    "izinIste" -> { izinIste(c.arguments as? String ?: ""); r.success(null) }
                    "mp4Yaz" -> {
                        val akis = c.argument<String>("akis") ?: ""
                        val cikti = c.argument<String>("cikti") ?: ""
                        val kodek = c.argument<String>("kodek") ?: "avc"
                        val ps = c.argument<List<ByteArray>>("parametreler") ?: emptyList()
                        val kareler = c.argument<LongArray>("kareler") ?: LongArray(0)
                        val w = c.argument<Int>("genislik") ?: 1920
                        val h = c.argument<Int>("yukseklik") ?: 1080
                        val ew = c.argument<Int>("ekranGenisligi") ?: w
                        Thread {
                            val hata = try { Donustur.mp4e(akis, kodek, ps, kareler, w, h, cikti); Donustur.oranYaz(cikti, ew); null } catch (e: Exception) {
                                java.io.File(cikti).delete()
                                e.message ?: e.javaClass.simpleName
                            }
                            Handler(Looper.getMainLooper()).post { r.success(hata) }
                        }.start()
                    }
                    else -> r.notImplemented()
                }
            }
        }
    }

    /**
     * İndirilen güncelleme APK'sini sistem kurucusuyla açar. "Bilinmeyen kaynaklardan yükleme"
     * izni yoksa önce o ayar ekranını açar ve "izin" döner; kullanıcı izin verip tekrar dener.
     */
    private fun apkKur(yol: String): String {
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
            return "izin"
        }
        val uri = androidx.core.content.FileProvider.getUriForFile(this, "$packageName.dosyalar", java.io.File(yol))
        startActivity(Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        })
        return "tamam"
    }

    private fun izinler(): Map<String, Boolean> {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val pm = getSystemService(POWER_SERVICE) as PowerManager
        return mapOf(
            "bildirim" to (Build.VERSION.SDK_INT < 33 ||
                    checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED),
            "tamEkran" to (Build.VERSION.SDK_INT < 34 || nm.canUseFullScreenIntent()),
            "pil" to (Build.VERSION.SDK_INT < 23 || pm.isIgnoringBatteryOptimizations(packageName)),
        )
    }

    private fun izinIste(tur: String) {
        try {
            when (tur) {
                "bildirim" -> if (Build.VERSION.SDK_INT >= 33) {
                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
                }
                "tamEkran" -> if (Build.VERSION.SDK_INT >= 34) {
                    startActivity(Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                        Uri.parse("package:$packageName")))
                }
                "pil" -> startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:$packageName")))
            }
        } catch (_: Exception) {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
        }
    }
}
