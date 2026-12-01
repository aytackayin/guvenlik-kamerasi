package com.aytackayin.guvenlik_kamerasi

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/**
 * Kapı zili dinleyicisi. ntfy konusuna sürekli açık bir HTTP akışıyla abone olur
 * (ntfy'nin kendi uygulamasının yaptığı gibi). Zil mesajı gelince telefonda gelen
 * arama gibi tam ekran, sesli bir bildirim gösterir.
 *
 * Ayarlar Flutter'ın SharedPreferences dosyasından okunur ("flutter." önekli anahtarlar).
 */
class ZilServisi : Service() {
    companion object {
        private const val TAG = "ZilServisi"
        const val KANAL_DINLE = "zil_dinle"
        const val KANAL_ZIL = "zil_cal_1"
        const val BILDIRIM_DINLE = 1
        const val BILDIRIM_ZIL = 2
        const val EK_ZIL = "zil"
        const val EYLEM_SUSTUR = "com.aytackayin.guvenlik_kamerasi.SUSTUR"

        fun tercihler(c: Context) = c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

        fun acikMi(c: Context) = tercihler(c).getBoolean("flutter.zil_acik", false)

        /** Ayarlara göre servisi başlatır ya da durdurur. */
        fun guncelle(c: Context) {
            val i = Intent(c, ZilServisi::class.java)
            if (acikMi(c)) {
                if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i) else c.startService(i)
            } else {
                c.stopService(i)
            }
        }

        private var ses: MediaPlayer? = null

        /** Zil bildirimini kaldırır ve uygulama içinde çalan sesi durdurur. */
        fun sustur(c: Context) {
            bildirimiKaldir(c)
            ses?.let { try { it.stop(); it.release() } catch (_: Exception) {} }
            ses = null
        }

        fun bildirimiKaldir(c: Context) {
            (c.getSystemService(NOTIFICATION_SERVICE) as NotificationManager).cancel(BILDIRIM_ZIL)
        }

        /** Zil ekranı açıkken sesi uygulama çalar (bildirim ekranı kapatmasın diye). En çok 30 sn. */
        fun sesCal(c: Context) {
            if (ses != null) return
            val m = MediaPlayer()
            try {
                m.setAudioAttributes(AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                m.setDataSource(c, Uri.parse("android.resource://${c.packageName}/${R.raw.zil}"))
                m.isLooping = true
                m.prepare()
                m.start()
                ses = m
                android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ if (ses === m) sustur(c) }, 30_000)
            } catch (_: Exception) {
                m.release()
            }
        }

        fun kanallariKur(c: Context) {
            if (Build.VERSION.SDK_INT < 26) return
            val nm = c.getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(
                NotificationChannel(KANAL_DINLE, "Zil dinleniyor", NotificationManager.IMPORTANCE_MIN).apply {
                    description = "Kapı zilini beklerken görünen sessiz bildirim"
                    setShowBadge(false)
                })
            val ses = Uri.parse("android.resource://${c.packageName}/${R.raw.zil}")
            nm.createNotificationChannel(
                NotificationChannel(KANAL_ZIL, "Kapı zili", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Kapı zili çaldığında"
                    setSound(ses, AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 600, 400, 600, 400, 600)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                    setBypassDnd(true)
                })
        }

        /** Zil bildirimini gösterir (servis içinden ya da test için). */
        fun zilCal(c: Context, zilId: String) {
            val (ad, _) = zilBilgisi(c, zilId)
            val ac = Intent(c, MainActivity::class.java).apply {
                putExtra(EK_ZIL, zilId)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            val bayrak = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            val acPi = PendingIntent.getActivity(c, 10, ac, bayrak)
            val kapatPi = PendingIntent.getBroadcast(c, 11,
                Intent(c, SusturAlici::class.java).setAction(EYLEM_SUSTUR), bayrak)
            val b = (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(c, KANAL_ZIL) else Notification.Builder(c))
                .setSmallIcon(R.drawable.ic_zil)
                .setContentTitle(ad)
                .setContentText("Kapı zili çalıyor")
                .setCategory(Notification.CATEGORY_CALL)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .setContentIntent(acPi)
                .setFullScreenIntent(acPi, true)
                .addAction(Notification.Action.Builder(null, "Kamerayı aç", acPi).build())
                .addAction(Notification.Action.Builder(null, "Kapat", kapatPi).build())
            if (Build.VERSION.SDK_INT >= 26) b.setTimeoutAfter(45_000)
            val n = b.build()
            n.flags = n.flags or Notification.FLAG_INSISTENT // kapatılana kadar sesi tekrarla
            (c.getSystemService(NOTIFICATION_SERVICE) as NotificationManager).notify(BILDIRIM_ZIL, n)
            // ekranı uyandır
            val pm = c.getSystemService(POWER_SERVICE) as PowerManager
            @Suppress("DEPRECATION")
            pm.newWakeLock(PowerManager.FULL_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP or
                    PowerManager.ON_AFTER_RELEASE, "guvenlik:zil").acquire(10_000)
        }

        /** Zil kimliğinin ekrandaki adı ve kamera numarası. */
        fun zilBilgisi(c: Context, zilId: String): Pair<String, Int> {
            try {
                val a = JSONArray(tercihler(c).getString("flutter.ziller", "[]") ?: "[]")
                for (i in 0 until a.length()) {
                    val z = a.getJSONObject(i)
                    if (z.optString("id") == zilId) return Pair(z.optString("ad", zilId), z.optInt("kanal", 1))
                }
            } catch (_: Exception) {
            }
            return Pair(if (zilId == "zil") "Kapı zili" else zilId, 1)
        }
    }

    @Volatile private var calisiyor = false
    private var is_: Thread? = null
    @Volatile private var baglanti: HttpURLConnection? = null
    private var dinlenen = ""

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        kanallariKur(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val ac = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE)
        val n = (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, KANAL_DINLE) else Notification.Builder(this))
            .setSmallIcon(R.drawable.ic_zil)
            .setContentTitle("Kapı zili dinleniyor")
            .setContentText("Zil çalınca haber verilecek")
            .setContentIntent(ac)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(BILDIRIM_DINLE, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(BILDIRIM_DINLE, n)
        }
        if (!acikMi(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        val adres = akisAdresi()
        if (adres != dinlenen || is_?.isAlive != true) {
            dinlenen = adres
            durdur()
            calisiyor = true
            is_ = Thread({ dinle(adres) }, "zil-dinle").also { it.start() }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        durdur()
        super.onDestroy()
    }

    private fun durdur() {
        calisiyor = false
        is_?.interrupt()
        try { baglanti?.disconnect() } catch (_: Exception) {}
    }

    private fun akisAdresi(): String {
        val t = tercihler(this)
        val sunucu = (t.getString("flutter.zil_sunucu", null) ?: "https://ntfy.sh").trimEnd('/')
        val konu = URLEncoder.encode(t.getString("flutter.zil_konu", "") ?: "", "UTF-8")
        return "$sunucu/$konu/json"
    }

    private fun dinle(adres: String) {
        var bekle = 2_000L
        while (calisiyor) {
            try {
                val c = (URL(adres).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 15_000
                    readTimeout = 90_000 // ntfy her ~45 sn'de "keepalive" gönderir
                }
                baglanti = c
                BufferedReader(InputStreamReader(c.inputStream, Charsets.UTF_8)).use { r ->
                    bekle = 2_000L
                    while (calisiyor) {
                        val satir = r.readLine() ?: break
                        isle(satir)
                    }
                }
            } catch (e: Exception) {
                if (calisiyor) Log.i(TAG, "akış koptu: ${e.message}")
            }
            if (!calisiyor) break
            try { Thread.sleep(bekle) } catch (_: InterruptedException) { break }
            bekle = minOf(bekle * 2, 60_000L)
        }
    }

    private fun isle(satir: String) {
        try {
            val j = JSONObject(satir)
            if (j.optString("event") != "message") return
            // eski mesajlar (bağlantı koparken gelenler) çaldırılmaz
            val yas = System.currentTimeMillis() / 1000 - j.optLong("time", 0)
            if (yas > 60) return
            val id = j.optString("message").trim().ifEmpty { "zil" }
            zilCal(this, id)
            MainActivity.zilGeldi(id)
        } catch (_: Exception) {
        }
    }
}

/** Bildirimdeki "Kapat" düğmesi. */
class SusturAlici : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) = ZilServisi.sustur(c)
}

/** Telefon açılınca ya da uygulama güncellenince dinlemeyi yeniden başlatır. */
class AcilisAlici : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        if (ZilServisi.acikMi(c)) ZilServisi.guncelle(c)
    }
}
