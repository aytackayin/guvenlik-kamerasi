package com.aytackayin.guvenlik_kamerasi

import android.media.MediaCodec
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Uygulamanın RTSP'den topladığı ham H.264/H.265 kareleri yeniden kodlamadan MP4'e yazar.
 * Telefondaki libmpv'de dosya yazıcı (muxer) olmadığı için Android'in MediaMuxer'ı kullanılır.
 */
object Donustur {
    private val BASLANGIC = byteArrayOf(0, 0, 0, 1)

    /**
     * @param akis Annex-B kareler art arda
     * @param parametreler AVC: SPS, PPS — HEVC: VPS, SPS, PPS (başlangıç kodsuz)
     * @param kareler her kare için 4 sayı: ofset, boyut, zaman (µs), anahtar (0/1)
     */
    fun mp4e(akis: String, kodek: String, parametreler: List<ByteArray>, kareler: LongArray,
             genislik: Int, yukseklik: Int, cikti: String) {
        val mime = if (kodek == "hevc") MediaFormat.MIMETYPE_VIDEO_HEVC else MediaFormat.MIMETYPE_VIDEO_AVC
        val bicim = MediaFormat.createVideoFormat(mime, genislik, yukseklik)
        if (kodek == "hevc") {
            bicim.setByteBuffer("csd-0", ByteBuffer.wrap(parametreler.fold(ByteArray(0)) { a, p -> a + BASLANGIC + p }))
        } else {
            bicim.setByteBuffer("csd-0", ByteBuffer.wrap(BASLANGIC + parametreler[0]))
            bicim.setByteBuffer("csd-1", ByteBuffer.wrap(BASLANGIC + parametreler[1]))
        }
        val mux = MediaMuxer(cikti, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        val dosya = RandomAccessFile(akis, "r")
        try {
            val iz = mux.addTrack(bicim)
            mux.start()
            val bilgi = MediaCodec.BufferInfo()
            var tampon = ByteArray(1 shl 20)
            var i = 0
            while (i + 3 < kareler.size) {
                val boyut = kareler[i + 1].toInt()
                if (tampon.size < boyut) tampon = ByteArray(boyut)
                dosya.seek(kareler[i])
                dosya.readFully(tampon, 0, boyut)
                bilgi.set(0, boyut, kareler[i + 2], if (kareler[i + 3] == 1L) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                mux.writeSampleData(iz, ByteBuffer.wrap(tampon, 0, boyut), bilgi)
                i += 4
            }
            mux.stop()
        } finally {
            try { mux.release() } catch (_: Exception) {}
            dosya.close()
        }
    }

    /**
     * Kare olmayan pikselleri (Dahua "N" kipleri, ör. 1296×1944 → 2592×1944) bildirmek için MP4'e
     * 'pasp' kutusu ekler ve izin ekran genişliğini (tkhd) düzeltir. MediaMuxer bunu kendisi yazamıyor.
     * mdat ofsetleri değişmesin diye: moov dosyanın sonundaysa dosya 16 bayt uzar; başındaysa
     * MediaMuxer'ın moov'dan sonra bıraktığı 'free' kutusundan 16 bayt alınır. İkisi de yoksa dokunulmaz.
     */
    fun oranYaz(yol: String, ekranGenisligi: Int) {
        val f = java.io.File(yol)
        val b = f.readBytes()
        val bb = ByteBuffer.wrap(b).order(ByteOrder.BIG_ENDIAN)
        fun tur(o: Int) = String(b, o + 4, 4, Charsets.ISO_8859_1)
        // 1: 64 bitlik "largesize" (MediaMuxer mdat için kullanır), 0: dosya sonuna kadar
        fun boy(o: Int): Int = when (val n = (bb.getInt(o).toLong() and 0xFFFFFFFFL).toInt()) {
            1 -> bb.getLong(o + 8).toInt()
            0 -> b.size - o
            else -> n
        }
        fun ara(bas: Int, bit: Int, adlar: Set<String>): Int {
            var p = bas
            while (p + 8 <= bit) {
                val n = boy(p)
                if (n < 8) return -1
                if (tur(p) in adlar) return p
                p += n
            }
            return -1
        }
        fun bit(k: Int) = k + boy(k)
        val moov = ara(0, b.size, setOf("moov")); if (moov < 0) return
        val mdat = ara(0, b.size, setOf("mdat")); if (mdat < 0) return
        val bos = if (moov < mdat) {
            val s = bit(moov)
            if (s + 8 <= b.size && tur(s) == "free" && boy(s) >= 24) s else return
        } else -1
        val trak = ara(moov + 8, bit(moov), setOf("trak")); if (trak < 0) return
        val tkhd = ara(trak + 8, bit(trak), setOf("tkhd")); if (tkhd < 0) return
        val mdia = ara(trak + 8, bit(trak), setOf("mdia")); if (mdia < 0) return
        val minf = ara(mdia + 8, bit(mdia), setOf("minf")); if (minf < 0) return
        val stbl = ara(minf + 8, bit(minf), setOf("stbl")); if (stbl < 0) return
        val stsd = ara(stbl + 8, bit(stbl), setOf("stsd")); if (stsd < 0) return
        val giris = ara(stsd + 16, bit(stsd), setOf("avc1", "hvc1", "hev1")); if (giris < 0) return
        if (ara(giris + 86, bit(giris), setOf("pasp")) >= 0) return
        // kodlanmış genişlik görsel örnek girdisinde (ofset 32)
        val genislik = bb.getShort(giris + 32).toInt() and 0xFFFF
        if (genislik <= 0 || ekranGenisligi == genislik) return
        // tkhd: genişlik 16.16 sabit noktalı; matristen sonra, sürüm 0'da ofset 84, sürüm 1'de 96
        bb.putInt(tkhd + (if (b[tkhd + 8].toInt() == 1) 96 else 84), ekranGenisligi shl 16)
        fun ebob(x: Int, y: Int): Int = if (y == 0) x else ebob(y, x % y)
        val g = ebob(ekranGenisligi, genislik)
        val pasp = ByteBuffer.allocate(16).order(ByteOrder.BIG_ENDIAN)
            .putInt(16).put("pasp".toByteArray(Charsets.ISO_8859_1))
            .putInt(ekranGenisligi / g).putInt(genislik / g).array()
        val ekle = bit(giris) // örnek girdisinin sonu
        for (k in listOf(moov, trak, mdia, minf, stbl, stsd, giris)) bb.putInt(k, boy(k) + 16)
        val yeni: ByteArray
        if (bos >= 0) {
            // free kutusu 16 bayt kısalır, yeni başlığı 16 bayt sonra başlar; dosya boyu aynı kalır
            val freeBoy = boy(bos)
            yeni = ByteArray(b.size)
            System.arraycopy(b, 0, yeni, 0, ekle)
            System.arraycopy(pasp, 0, yeni, ekle, 16)
            System.arraycopy(b, ekle, yeni, ekle + 16, bos - ekle)
            val yb = ByteBuffer.wrap(yeni).order(ByteOrder.BIG_ENDIAN)
            yb.putInt(bos + 16, freeBoy - 16)
            yb.put(bos + 20, "free".toByteArray(Charsets.ISO_8859_1))
            System.arraycopy(b, bos + freeBoy, yeni, bos + freeBoy, b.size - bos - freeBoy)
        } else {
            yeni = ByteArray(b.size + 16)
            System.arraycopy(b, 0, yeni, 0, ekle)
            System.arraycopy(pasp, 0, yeni, ekle, 16)
            System.arraycopy(b, ekle, yeni, ekle + 16, b.size - ekle)
        }
        f.writeBytes(yeni)
    }
}
