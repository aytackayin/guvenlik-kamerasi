"use strict";
/* Cihaz bilgisini QR kodla paylaşma ve okuma.
   Biçim DMSS'in "cihazı paylaş" koduyla aynıdır: base64(gzip(JSON listesi)). P2P cihazlarda `ip`
   alanı SN'dir; `userName` / `passWord` da kodun içindedir. Böylece kod hem DMSS'te hem bu
   programda ve mobil uygulamada okunur. Kütüphaneler: vendor/qrcode.js (MIT), vendor/jsQR.js (Apache-2.0). */

async function _gzip(bytes) {
  const s = new Blob([bytes]).stream().pipeThrough(new CompressionStream("gzip"));
  return new Uint8Array(await new Response(s).arrayBuffer());
}
async function _gunzip(bytes) {
  const s = new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"));
  return new Uint8Array(await new Response(s).arrayBuffer());
}
const _b64 = (u8) => btoa(String.fromCharCode(...u8));
const _unb64 = (t) => Uint8Array.from(atob(t), (c) => c.charCodeAt(0));

/** DMSS biçiminde QR metni üretir. */
async function qrMetni({ sn, ip, name, user, pass, channels }) {
  const cihaz = [{
    moduleType: 0, deviceType: 0, ip: sn || ip, port: "37777", deviceName: name || "Güvenlik Kamerası",
    userName: user, passWord: pass, previewType: 0, playbackType: -1, channelCount: channels || 0,
    isSupportZero: false, isTMFlag: false,
  }];
  return _b64(await _gzip(new TextEncoder().encode(JSON.stringify(cihaz))));
}

/** QR metninden cihaz bilgisi: {sn, ip, user, pass, name} ya da null. */
async function qrCoz(metin) {
  const t = (metin || "").trim();
  try {
    let j = JSON.parse(new TextDecoder().decode(await _gunzip(_unb64(t))));
    if (Array.isArray(j)) j = j[0];
    const adres = String(j.ip || j.sn || j.SN || "").trim();
    const ipMi = /^\d{1,3}(\.\d{1,3}){3}$/.test(adres);
    return { sn: ipMi ? "" : adres.toUpperCase(), ip: ipMi ? adres : "", user: j.userName || "", pass: j.passWord || "", name: j.deviceName || "" };
  } catch { /* DMSS biçimi değil: düz SN aranır */ }
  const m = t.match(/(?:^|[^A-Za-z])(?:SN|S\/N|serial(?:No)?)\s*[:=]\s*"?([A-Za-z0-9]{8,24})/i);
  if (m) return { sn: m[1].toUpperCase() };
  if (/^[A-Za-z0-9]{8,24}$/.test(t)) return { sn: t.toUpperCase() };
  return null;
}

/** Resim dosyasındaki QR kodu okur (metin) ya da null. */
async function qrDosyadanOku(dosya) {
  const bmp = await createImageBitmap(dosya);
  // büyük fotoğraflarda okuma yavaşlamasın diye en çok 1600 px
  const k = Math.min(1, 1600 / Math.max(bmp.width, bmp.height));
  const c = document.createElement("canvas");
  c.width = Math.round(bmp.width * k);
  c.height = Math.round(bmp.height * k);
  const x = c.getContext("2d", { willReadFrequently: true });
  x.drawImage(bmp, 0, 0, c.width, c.height);
  const d = x.getImageData(0, 0, c.width, c.height);
  const r = jsQR(d.data, c.width, c.height, { inversionAttempts: "attemptBoth" });
  return r ? r.data : null;
}

/** QR metnini beyaz zeminli, kenar boşluklu bir tuvale çizer. */
function qrCiz(metin, kutu = 8) {
  const q = qrcode(0, "M");
  q.addData(metin);
  q.make();
  const n = q.getModuleCount(), bos = 4, w = (n + bos * 2) * kutu;
  const c = document.createElement("canvas");
  c.width = c.height = w;
  const x = c.getContext("2d");
  x.fillStyle = "#fff";
  x.fillRect(0, 0, w, w);
  x.fillStyle = "#000";
  for (let r = 0; r < n; r++) for (let s = 0; s < n; s++) if (q.isDark(r, s)) x.fillRect((s + bos) * kutu, (r + bos) * kutu, kutu, kutu);
  return c;
}

// ------------------------------------------------------------------ Kullanıcılar: QR oluştur
function userQr(u) {
  const st = S.state?.settings || {};
  const box = modal(`
    <div class="modal-head"><h2>QR kod oluştur</h2><button class="btn icon ghost" data-x>${icon("x")}</button></div>
    <div class="modal-body">
      <p class="sub" style="margin-top:0">Kullanıcı bu kodu telefondaki uygulamada ya da DMSS'te okutunca cihaz, kullanıcı adı ve şifre kendiliğinden girilir.</p>
      <div class="form">
        <label>Kullanıcı</label><input type="text" id="qr-user" readonly>
        <label>Şifresi</label><div><input type="password" id="qr-pass" autocomplete="new-password" placeholder="Bu kullanıcının şifresi">
          <div class="hint">Kayıt cihazı şifreleri geri vermez; kullanıcının şifresini siz yazın.</div></div>
        <label>Cihaz adı</label><input type="text" id="qr-name" maxlength="40">
      </div>
      <div id="qr-out" style="display:flex;flex-direction:column;align-items:center;gap:10px;margin-top:16px"></div>
      <p class="hint" style="margin-top:12px">⚠ Kodun içinde şifre <b>açık olarak</b> durur. Yalnızca o kullanıcıya iletin; herkese açık yerlerde paylaşmayın.</p>
    </div>
    <div class="modal-foot"><button class="btn ghost" data-x>Kapat</button><button class="btn primary" id="qr-save" disabled>${icon("download")}PNG olarak kaydet</button></div>`);
  $$("[data-x]", box).forEach((b) => (b.onclick = modalClose));
  $("#qr-user").value = u.name;
  $("#qr-name").value = S.state?.device?.model ? `Kayıt cihazı ${S.state.device.model}` : "Güvenlik Kamerası";
  let tuval = null, sira = 0;
  const yenile = async () => {
    const pass = $("#qr-pass").value, out = $("#qr-out");
    tuval = null;
    $("#qr-save").disabled = true;
    if (!st.serial && !st.ip) { out.innerHTML = `<div class="hint">Önce Genel sekmesinde cihaz SN'sini girin.</div>`; return; }
    if (!pass) { out.innerHTML = `<div class="hint">QR kodu görmek için şifreyi yazın.</div>`; return; }
    const n = ++sira;
    const metin = await qrMetni({ sn: st.serial, ip: st.ip, name: $("#qr-name").value.trim(), user: u.name, pass,
      channels: (S.state?.all_channels || []).length });
    if (n !== sira) return;
    tuval = qrCiz(metin, 6);
    tuval.style.cssText = "width:240px;height:240px;border-radius:8px;image-rendering:pixelated";
    out.innerHTML = "";
    out.appendChild(tuval);
    $("#qr-save").disabled = false;
  };
  $("#qr-pass").oninput = yenile;
  $("#qr-name").oninput = yenile;
  $("#qr-save").onclick = () => {
    if (!tuval) return;
    const a = document.createElement("a");
    a.href = tuval.toDataURL("image/png");
    a.download = `${u.name}-qr.png`;
    a.click();
    toast("QR kod indirilenler klasörüne kaydedildi");
  };
  yenile();
  $("#qr-pass").focus();
}

// ------------------------------------------------------------------ Ayarlar: QR'dan oku
(() => {
  const btn = $("#f-qr"), dosya = $("#f-qr-file");
  if (!btn || !dosya) return;
  btn.onclick = () => dosya.click();
  dosya.onchange = async () => {
    const f = dosya.files[0];
    dosya.value = "";
    if (!f) return;
    try {
      const metin = await qrDosyadanOku(f);
      const b = metin && await qrCoz(metin);
      if (!b || (!b.sn && !b.ip)) { toast("Resimde cihaz bilgisi içeren bir QR kod bulunamadı", { err: true }); return; }
      const dolan = [];
      if (b.sn) { $("#f-serial").value = b.sn; dolan.push("SN"); }
      if (b.ip) { $("#f-ip").value = b.ip; dolan.push("IP"); }
      if (b.user) { $("#f-user").value = b.user; dolan.push("kullanıcı adı"); }
      if (b.pass) { $("#f-pass").value = b.pass; dolan.push("şifre"); }
      toast(`${b.name || "Cihaz"}: ${dolan.join(", ")} dolduruldu. "Kaydet ve bağlan"a basın.`, { time: 7000 });
    } catch (e) {
      toast("QR okunamadı: " + e.message, { err: true });
    }
  };
})();
