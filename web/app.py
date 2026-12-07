"""
Güzellik Salonu Randevu Sistemi: web sunucusu (Flask, REST API, JSON)

Tarayıcı ile sunucu HTTP üzerinden JSON alışverişi yapar; veriler PostgreSQL'dedir.
Randevu kuralları (çakışma, mesai, izin, durum geçişleri) veritabanındaki tetikleyici
ve saklı yordamlardadır. Sunucu bu yordamları çağırır ve veritabanı hatalarını HTTP
durum kodlarına çevirir (201, 400, 404, 409).

Çalıştırma: önce bir kez "python kur.py", sonra "python web/app.py" (http://localhost:5050)
"""
import json
import os
import socket
import threading
import time
from collections import defaultdict, deque
from datetime import date, datetime, time as saat_t, timedelta
from decimal import Decimal
from functools import wraps

import psycopg
from psycopg import sql
from psycopg.conninfo import make_conninfo
from psycopg.rows import dict_row
from flask import Flask, jsonify, request, session, send_from_directory, g
from werkzeug.security import check_password_hash, generate_password_hash

def _db_bilgisi():
    """Bağlantı: SALON_DB ortam değişkeni (Docker) ya da kur.py'nin yazdığı ayar.json."""
    if os.environ.get("SALON_DB"):
        return os.environ["SALON_DB"]
    a = {"host": "localhost", "port": 5432, "user": "postgres", "password": "", "dbname": "salon"}
    yol = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "ayar.json")
    if os.path.exists(yol):
        with open(yol, encoding="utf-8") as f:
            a.update(json.load(f))
    if not a.get("password"):
        a.pop("password", None)
    return make_conninfo(**a, client_encoding="utf8", options="-c search_path=salon,public")


DB = _db_bilgisi()
# İlk yönetici hesabı (tablo boşsa bu bilgilerle oluşturulur; parola yalnızca özet olarak saklanır)
ILK_KULLANICI = os.environ.get("SALON_KULLANICI", "yonetici")
ILK_EPOSTA = os.environ.get("SALON_EPOSTA", "yonetici@salon.test")
ILK_PAROLA = os.environ.get("SALON_PAROLA", "salon123")
HESAP_SQL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "db", "08_yonetici.sql")

app = Flask(__name__, static_folder="static", static_url_path="/static")
app.secret_key = os.environ.get("SALON_GIZLI", "yerel-gelistirme-anahtari")
app.json.ensure_ascii = False
app.json.sort_keys = False
app.config.update(
    SESSION_COOKIE_HTTPONLY=True,
    SESSION_COOKIE_SAMESITE="Lax",
    SESSION_COOKIE_SECURE=os.environ.get("SALON_HTTPS") == "1",
    PERMANENT_SESSION_LIFETIME=timedelta(days=14),
)


# ---------------------------------------------------------------- yardımcılar
class ApiHatasi(Exception):
    def __init__(self, mesaj, kod=400):
        super().__init__(mesaj)
        self.mesaj, self.kod = mesaj, kod


# Veritabanı hata kodu → HTTP durum kodu
DURUM_KODLARI = {
    "SL400": 400, "SL404": 404, "SL409": 409,
    "23P01": 409,              # dışlama kısıtı (çakışan randevu)
    "40P01": 409,              # eşzamanlı iki işlemden biri çıkmaz nedeniyle durduruldu
    "23505": 409,              # tekil kısıt
    "23514": 400,              # CHECK kısıtı
    "23503": 400,              # yabancı anahtar
    "22P02": 400, "22007": 400, "22008": 400,   # hatalı sayı / tarih
}
ANLASILIR = {
    "23P01": "Bu saat dolu, lütfen başka bir saat seçin.",
    "40P01": "Bu saat az önce başka bir müşteri tarafından alındı, lütfen başka bir saat seçin.",
    "23514": "Girilen bilgilerden biri geçersiz (ör. telefon 05xxxxxxxxx biçiminde olmalı).",
    "23505": "Bu kayıt zaten var.",
    "23503": "Seçilen kayıtlardan biri bulunamadı.",
}


def json_uyumlu(deger):
    if isinstance(deger, Decimal):
        return float(deger)
    if isinstance(deger, (datetime, date)):
        return deger.isoformat(timespec="minutes") if isinstance(deger, datetime) else deger.isoformat()
    if isinstance(deger, saat_t):
        return deger.strftime("%H:%M")
    if isinstance(deger, dict):
        return {k: json_uyumlu(v) for k, v in deger.items()}
    if isinstance(deger, (list, tuple)):
        return [json_uyumlu(v) for v in deger]
    return deger


def sorgu(metin, parametre=(), tek=False, rol=None, kisi=None):
    """Tek bir işlem içinde sorgu çalıştırır. rol verilirse SET LOCAL ROLE ile
    o rolün yetkileri ve satır düzeyi güvenlik politikaları uygulanır."""
    with psycopg.connect(DB, row_factory=dict_row) as baglanti:
        with baglanti.cursor() as imlec:
            if kisi is not None:
                imlec.execute("SELECT set_config('salon.kisi_id', %s, true)", (str(kisi),))
            if rol:
                imlec.execute(sql.SQL("SET LOCAL ROLE {}").format(sql.Identifier(rol)))
            imlec.execute(metin, parametre)
            satirlar = imlec.fetchall() if imlec.description else []
    satirlar = [json_uyumlu(s) for s in satirlar]
    return (satirlar[0] if satirlar else None) if tek else satirlar


def govde(*alanlar):
    veri = request.get_json(silent=True)
    if not isinstance(veri, dict):
        raise ApiHatasi("İstek gövdesi JSON olmalı.")
    eksik = [a for a in alanlar if veri.get(a) in (None, "", [])]
    if eksik:
        raise ApiHatasi("Eksik alan: " + ", ".join(eksik))
    return veri


def tamsayi(deger, ad):
    try:
        return int(deger)
    except (TypeError, ValueError):
        raise ApiHatasi(f"'{ad}' bir sayı olmalı.")


def telefon_duzelt(tel):
    rakam = "".join(c for c in str(tel or "") if c.isdigit())
    if rakam.startswith("90") and len(rakam) == 12:
        rakam = rakam[2:]
    if len(rakam) == 10 and rakam.startswith("5"):
        rakam = "0" + rakam
    if len(rakam) != 11 or not rakam.startswith("05"):
        raise ApiHatasi("Telefon 05xx xxx xx xx biçiminde olmalı.")
    return rakam


def musteri_id(tel):
    satir = sorgu("SELECT kisi_id FROM musteri JOIN kisi USING (kisi_id) WHERE telefon = %s",
                  (telefon_duzelt(tel),), tek=True)
    if not satir:
        raise ApiHatasi("Bu telefonla kayıtlı randevu bulunamadı.", 404)
    return satir["kisi_id"]


def yonetici(f):
    @wraps(f)
    def sarmal(*a, **k):
        if not session.get("yonetici"):
            raise ApiHatasi("Yönetici girişi gerekli.", 401)
        return f(*a, **k)
    return sarmal


@app.errorhandler(ApiHatasi)
def api_hatasi(e):
    return jsonify(hata=e.mesaj), e.kod


@app.errorhandler(psycopg.Error)
def veritabani_hatasi(e):
    kod = getattr(e, "sqlstate", None) or ""
    durum = DURUM_KODLARI.get(kod, 500)
    if durum == 500:
        app.logger.exception("Veritabanı hatası")
        return jsonify(hata="Sunucu hatası, lütfen tekrar deneyin."), 500
    mesaj = ANLASILIR.get(kod) or (e.diag.message_primary if e.diag else str(e))
    return jsonify(hata=mesaj), durum


# İstek süresini yanıt başlığına yaz (performans ölçümü için)
@app.before_request
def basla():
    g.t0 = time.perf_counter()


@app.after_request
def bitir(yanit):
    yanit.headers["X-Sure-ms"] = f"{(time.perf_counter() - g.t0) * 1000:.1f}"
    return yanit


# ---------------------------------------------------------------- sayfalar
@app.get("/")
def ana_sayfa():
    return send_from_directory(app.static_folder, "index.html")


@app.get("/yonetim")
def yonetim_sayfasi():
    return send_from_directory(app.static_folder, "yonetim.html")


# ---------------------------------------------------------------- müşteri API
@app.get("/api/services")
def hizmetler():
    return jsonify(sorgu("""
        SELECT h.hizmet_id AS id, h.ad, k.ad AS kategori, h.sure_dk, h.fiyat
          FROM hizmet h JOIN kategori k USING (kategori_id)
         WHERE h.aktif AND EXISTS (SELECT 1 FROM personel_hizmet ph JOIN personel p ON p.kisi_id = ph.personel_id
                                    WHERE ph.hizmet_id = h.hizmet_id AND p.aktif)
         ORDER BY k.kategori_id, h.ad"""))


@app.get("/api/salon")
def salon_bilgisi():
    """Tanıtım sayfası için paketler, ekip, haftalık açılış saatleri ve hizmet sayısı."""
    return jsonify(
        paketler=sorgu("""
            SELECT p.paket_id AS id, p.ad, h.ad AS hizmet, p.seans_sayisi, p.fiyat,
                   h.fiyat * p.seans_sayisi AS normal_fiyat
              FROM paket p JOIN hizmet h USING (hizmet_id) ORDER BY p.fiyat"""),
        ekip=sorgu("""
            SELECT p.kisi_id AS id, k.ad, k.soyad, p.uzmanlik,
                   extract(year FROM age(p.ise_giris))::int AS yil
              FROM personel p JOIN kisi k USING (kisi_id) WHERE p.aktif ORDER BY p.ise_giris"""),
        saatler=sorgu("""
            SELECT g AS gun, min(cp.baslangic) AS acilis, max(cp.bitis) AS kapanis
              FROM generate_series(1, 7) g LEFT JOIN calisma_plani cp ON cp.gun = g
             GROUP BY g ORDER BY g"""),
        hizmet_sayisi=sorgu("SELECT count(*) AS n FROM hizmet WHERE aktif", tek=True)["n"],
    )


@app.get("/api/staff")
def personeller():
    """?hizmet=1,2 verilirse yalnızca bu hizmetlerin hepsini yapabilen personel."""
    hizmet = [tamsayi(x, "hizmet") for x in request.args.get("hizmet", "").split(",") if x]
    return jsonify(sorgu("""
        SELECT p.kisi_id AS id, k.ad || ' ' || k.soyad AS ad, p.uzmanlik,
               round(avg(d.puan), 1) AS puan
          FROM personel p JOIN kisi k USING (kisi_id)
          LEFT JOIN randevu r ON r.personel_id = p.kisi_id
          LEFT JOIN degerlendirme d ON d.randevu_id = r.randevu_id
         WHERE p.aktif
           AND (SELECT count(*) FROM personel_hizmet ph
                 WHERE ph.personel_id = p.kisi_id AND ph.hizmet_id = ANY (%(h)s)) = cardinality(%(h)s::int[])
         GROUP BY p.kisi_id, k.kisi_id
         ORDER BY k.ad""", {"h": hizmet}))


@app.get("/api/slots")
def bos_saatler():
    personel = tamsayi(request.args.get("personel"), "personel")
    hizmet = [tamsayi(x, "hizmet") for x in request.args.get("hizmet", "").split(",") if x]
    try:
        tarih = date.fromisoformat(request.args.get("tarih", ""))
    except ValueError:
        raise ApiHatasi("'tarih' YYYY-AA-GG biçiminde olmalı.")
    if not hizmet:
        raise ApiHatasi("En az bir hizmet seçilmeli.")
    sure = sorgu("SELECT coalesce(sum(sure_dk), 0) AS dk FROM hizmet WHERE hizmet_id = ANY (%s)",
                 (hizmet,), tek=True)["dk"]
    if personel == 0:
        # "Fark etmez": hizmetlerin hepsini yapan aktif uzmanların boş saatleri birleştirilir;
        # her saat için o saatte boş olan uzmanlar döner (en az yüklü olan önce).
        satirlar = sorgu("""
            WITH uygun AS (
                SELECT p.kisi_id FROM personel p
                 WHERE p.aktif AND (SELECT count(*) FROM personel_hizmet ph
                                     WHERE ph.personel_id = p.kisi_id AND ph.hizmet_id = ANY (%(h)s))
                                   = cardinality(%(h)s::int[])),
            yuk AS (
                SELECT u.kisi_id, count(r.randevu_id) AS n FROM uygun u
                  LEFT JOIN randevu r ON r.personel_id = u.kisi_id AND r.baslangic::date = %(t)s
                                     AND r.durum IN ('bekliyor', 'onaylandi', 'tamamlandi')
                 GROUP BY u.kisi_id)
            SELECT to_char(b.saat, 'HH24:MI') AS saat, array_agg(y.kisi_id ORDER BY y.n, y.kisi_id) AS uzmanlar
              FROM yuk y CROSS JOIN LATERAL bos_saatler(y.kisi_id, %(t)s, %(s)s) b
             GROUP BY b.saat ORDER BY b.saat""", {"h": hizmet, "t": tarih, "s": sure})
        return jsonify(tarih=tarih.isoformat(), sure_dk=sure, saatler=[r["saat"] for r in satirlar],
                       uzmanlar={r["saat"]: r["uzmanlar"] for r in satirlar})
    saatler = sorgu("SELECT saat FROM bos_saatler(%s, %s, %s)", (personel, tarih, sure))
    return jsonify(tarih=tarih.isoformat(), sure_dk=sure, saatler=[s["saat"] for s in saatler])


@app.post("/api/appointments")
def randevu_al():
    v = govde("ad", "soyad", "telefon", "personel", "hizmetler", "baslangic")
    if not v.get("kvkk"):
        raise ApiHatasi("Kişisel verilerin işlenmesine onay vermelisiniz.")
    try:
        baslangic = datetime.fromisoformat(v["baslangic"])
    except (TypeError, ValueError):
        raise ApiHatasi("'baslangic' tarih-saat biçiminde olmalı (YYYY-AA-GGTSS:DD).")
    hizmet = [tamsayi(x, "hizmetler") for x in v["hizmetler"]]
    tel = telefon_duzelt(v["telefon"])
    # Müşteri kaydı ve randevu aynı işlemde: biri başarısız olursa hiçbiri kalmaz
    satir = sorgu("""
        WITH m AS (SELECT musteri_bul_veya_ekle(%(ad)s, %(soyad)s, %(tel)s, %(eposta)s, true) AS id)
        SELECT randevu_al(m.id, %(per)s, %(bas)s, %(hiz)s, %(paket)s) AS randevu_id FROM m""",
        {"ad": v["ad"], "soyad": v["soyad"], "tel": tel, "eposta": v.get("eposta"),
         "per": tamsayi(v["personel"], "personel"), "bas": baslangic, "hiz": hizmet,
         "paket": v.get("paket")}, tek=True)
    detay = sorgu("SELECT * FROM v_randevu_detay WHERE randevu_id = %s", (satir["randevu_id"],), tek=True)
    return jsonify(detay), 201


@app.get("/api/appointments")
def randevularim():
    """Müşterinin kendi randevuları: salon_musteri rolü ve satır düzeyi güvenlik ile."""
    kisi = musteri_id(request.args.get("telefon"))
    return jsonify(sorgu("""
        SELECT randevu_id, baslangic, bitis, durum, personel, hizmetler, tutar, paketli
          FROM v_randevu_detay ORDER BY baslangic DESC LIMIT 30""", rol="salon_musteri", kisi=kisi))


@app.delete("/api/appointments/<int:randevu>")
def randevu_iptal(randevu):
    kisi = musteri_id(request.args.get("telefon"))
    sorgu("SELECT randevu_iptal(%s, %s)", (randevu, kisi))
    return jsonify(mesaj="Randevunuz iptal edildi.")


# ---------------------------------------------------------------- yönetici API
_hesap_hazir = False
_hesap_kilit = threading.Lock()


def hesaplari_hazirla():
    """Hesap tablosu yoksa oluşturur; hiç hesap yoksa ilk yöneticiyi ekler."""
    global _hesap_hazir
    if _hesap_hazir:
        return
    with _hesap_kilit:
        if _hesap_hazir:
            return
        with psycopg.connect(DB) as b:
            if os.path.exists(HESAP_SQL):
                b.execute(open(HESAP_SQL, encoding="utf-8").read())
            if b.execute("SELECT count(*) FROM yonetici_hesap").fetchone()[0] == 0:
                b.execute(
                    "INSERT INTO yonetici_hesap (kullanici_adi, eposta, ad, parola_ozeti) VALUES (%s, %s, %s, %s)",
                    (ILK_KULLANICI.lower(), ILK_EPOSTA, "Salon Yöneticisi", generate_password_hash(ILK_PAROLA)))
        _hesap_hazir = True


# Kaba kuvvet koruması: aynı IP'den 15 dakikada en fazla 8 hatalı deneme
_hatalar = defaultdict(deque)
SAHTE_OZET = generate_password_hash("zamanlama-esitleme")


def istemci_ip():
    # Cloudflare gerçek istemci IP'sini bu başlıkta iletir; yoksa doğrudan bağlantı adresi
    return request.headers.get("CF-Connecting-IP") or request.remote_addr or ""


@app.post("/api/admin/login")
def giris():
    v = govde("kimlik", "parola")
    ip, simdi = istemci_ip(), time.time()
    kuyruk = _hatalar[ip]
    while kuyruk and simdi - kuyruk[0] > 900:
        kuyruk.popleft()
    if len(kuyruk) >= 8:
        raise ApiHatasi("Çok fazla hatalı deneme. Lütfen birkaç dakika sonra tekrar deneyin.", 429)
    hesaplari_hazirla()
    kimlik = str(v["kimlik"]).strip().lower()
    hesap = sorgu("""SELECT hesap_id, kullanici_adi, ad, parola_ozeti FROM yonetici_hesap
                      WHERE aktif AND (lower(kullanici_adi) = %s OR lower(eposta) = %s)""", (kimlik, kimlik), tek=True)
    # Hesap yoksa da özet doğrulaması yapılır ki yanıt süresi hesabın varlığını ele vermesin
    dogru = check_password_hash(hesap["parola_ozeti"] if hesap else SAHTE_OZET, str(v["parola"]))
    if not (hesap and dogru):
        kuyruk.append(simdi)
        time.sleep(0.4)
        raise ApiHatasi("Kullanıcı adı / e-posta veya şifre hatalı.", 401)
    kuyruk.clear()
    sorgu("UPDATE yonetici_hesap SET son_giris = now() WHERE hesap_id = %s", (hesap["hesap_id"],))
    session.clear()
    session.permanent = bool(v.get("hatirla"))
    session.update(yonetici=True, hesap_id=hesap["hesap_id"], ad=hesap["ad"], kullanici=hesap["kullanici_adi"])
    return jsonify(mesaj="Giriş yapıldı.", ad=hesap["ad"])


@app.post("/api/admin/logout")
def cikis():
    session.clear()
    return jsonify(mesaj="Çıkış yapıldı.")


@app.get("/api/admin/me")
def ben():
    return jsonify(yonetici=bool(session.get("yonetici")), ad=session.get("ad"), kullanici=session.get("kullanici"))


@app.get("/api/admin/appointments")
@yonetici
def gunluk_liste():
    tarih = request.args.get("tarih") or date.today().isoformat()
    return jsonify(sorgu("""
        SELECT v.*, coalesce((SELECT sum(tutar) FROM odeme o WHERE o.randevu_id = v.randevu_id), 0) AS odenen
          FROM v_randevu_detay v WHERE tarih = %s ORDER BY baslangic, personel""",
        (tarih,), rol="salon_yonetici"))


@app.get("/api/admin/customer")
@yonetici
def musteri_bul():
    """Resepsiyon: telefonla müşteri arama (telefonla gelen randevu için ad otomatik dolar)."""
    tel = telefon_duzelt(request.args.get("telefon", ""))
    m = sorgu("""
        SELECT k.kisi_id AS id, k.ad, k.soyad, k.eposta,
               count(r.randevu_id) FILTER (WHERE r.durum = 'tamamlandi') AS ziyaret,
               count(r.randevu_id) FILTER (WHERE r.durum = 'gelmedi') AS gelmedi,
               max(r.baslangic) FILTER (WHERE r.durum = 'tamamlandi') AS son_ziyaret
          FROM kisi k JOIN musteri m USING (kisi_id)
          LEFT JOIN randevu r ON r.musteri_id = k.kisi_id
         WHERE k.telefon = %s GROUP BY k.kisi_id""", (tel,), tek=True, rol="salon_yonetici")
    if not m:
        raise ApiHatasi("Bu telefonla kayıtlı müşteri yok.", 404)
    return jsonify(m)


@app.get("/api/admin/pending")
@yonetici
def onay_bekleyenler():
    """Gelecekteki tüm 'bekliyor' randevular, en yakından başlayarak."""
    return jsonify(sorgu("""
        SELECT * FROM v_randevu_detay
         WHERE durum = 'bekliyor' AND baslangic >= now()::timestamp
         ORDER BY baslangic, personel LIMIT 300""", rol="salon_yonetici"))


@app.post("/api/admin/appointments/bulk-status")
@yonetici
def toplu_durum():
    v = govde("idler", "durum")
    idler = v["idler"]
    if not isinstance(idler, list) or not idler or len(idler) > 300:
        raise ApiHatasi("'idler' 1-300 elemanlı bir liste olmalı.")
    basarili, hatali = 0, []
    for i in idler:
        try:
            sorgu("SELECT randevu_durum(%s, %s::randevu_durumu)", (tamsayi(i, "id"), v["durum"]))
            basarili += 1
        except ApiHatasi as e:
            hatali.append({"id": i, "hata": e.mesaj})
        except psycopg.Error as e:
            hatali.append({"id": i, "hata": (e.diag.message_primary if e.diag else None) or str(e)})
    return jsonify(basarili=basarili, hatali=hatali)


@app.post("/api/admin/appointments/<int:randevu>/status")
@yonetici
def durum_degistir(randevu):
    v = govde("durum")
    sorgu("SELECT randevu_durum(%s, %s::randevu_durumu)", (randevu, v["durum"]))
    return jsonify(sorgu("SELECT * FROM v_randevu_detay WHERE randevu_id = %s", (randevu,), tek=True))


@app.post("/api/admin/appointments/<int:randevu>/payment")
@yonetici
def odeme(randevu):
    v = govde("yontem")
    tutar = sorgu("SELECT odeme_al(%s, %s) AS tutar", (randevu, v["yontem"]), tek=True)["tutar"]
    return jsonify(mesaj=f"{tutar:.2f} TL ödeme alındı.", tutar=tutar), 201


@app.get("/api/admin/services")
@yonetici
def tum_hizmetler():
    return jsonify(sorgu("""
        SELECT h.hizmet_id AS id, h.ad, h.kategori_id, k.ad AS kategori, h.sure_dk, h.fiyat, h.aktif,
               array(SELECT personel_id FROM personel_hizmet ph WHERE ph.hizmet_id = h.hizmet_id) AS personel
          FROM hizmet h JOIN kategori k USING (kategori_id) ORDER BY k.kategori_id, h.ad"""))


@app.get("/api/admin/categories")
@yonetici
def kategoriler():
    return jsonify(sorgu("SELECT kategori_id AS id, ad FROM kategori ORDER BY kategori_id"))


@app.post("/api/admin/services")
@yonetici
def hizmet_ekle():
    v = govde("ad", "kategori_id", "sure_dk", "fiyat")
    satir = sorgu("""INSERT INTO hizmet (ad, kategori_id, sure_dk, fiyat) VALUES (%s, %s, %s, %s)
                     RETURNING hizmet_id AS id""",
                  (v["ad"].strip(), v["kategori_id"], v["sure_dk"], v["fiyat"]), tek=True)
    return jsonify(satir), 201


@app.put("/api/admin/services/<int:hizmet>")
@yonetici
def hizmet_guncelle(hizmet):
    v = govde("ad", "sure_dk", "fiyat")
    personel = [tamsayi(p, "personel") for p in v.get("personel", [])]
    with psycopg.connect(DB) as baglanti:           # tek işlem: hizmet ve uzmanları birlikte kaydedilir
        g = baglanti.execute("UPDATE hizmet SET ad = %s, sure_dk = %s, fiyat = %s, aktif = %s WHERE hizmet_id = %s",
                             (v["ad"].strip(), v["sure_dk"], v["fiyat"], bool(v.get("aktif", True)), hizmet))
        if g.rowcount == 0:
            raise ApiHatasi("Hizmet bulunamadı.", 404)
        if "personel" in v:
            baglanti.execute("DELETE FROM personel_hizmet WHERE hizmet_id = %s", (hizmet,))
            for p in personel:
                baglanti.execute("INSERT INTO personel_hizmet (personel_id, hizmet_id) VALUES (%s, %s)", (p, hizmet))
    return jsonify(mesaj="Hizmet güncellendi.")


@app.get("/api/admin/staff")
@yonetici
def tum_personel():
    return jsonify(sorgu("""
        SELECT p.kisi_id AS id, k.ad || ' ' || k.soyad AS ad, p.uzmanlik, p.prim_orani, p.aktif,
               coalesce((SELECT json_agg(json_build_object('gun', gun, 'baslangic', to_char(baslangic, 'HH24:MI'),
                                                          'bitis', to_char(bitis, 'HH24:MI')) ORDER BY gun)
                           FROM calisma_plani cp WHERE cp.personel_id = p.kisi_id), '[]') AS plan,
               coalesce((SELECT json_agg(json_build_object('id', izin_id, 'baslangic', baslangic,
                                                          'bitis', bitis, 'aciklama', aciklama) ORDER BY baslangic)
                           FROM izin i WHERE i.personel_id = p.kisi_id AND i.bitis > now()), '[]') AS izinler
          FROM personel p JOIN kisi k USING (kisi_id) ORDER BY k.ad"""))


@app.post("/api/admin/staff")
@yonetici
def personel_ekle():
    v = govde("ad", "soyad", "telefon", "uzmanlik")
    try:
        prim = float(v.get("prim_orani", 0.10))
    except (TypeError, ValueError):
        raise ApiHatasi("Prim oranı sayı olmalı.")
    if prim > 1:          # %15 gibi girildiyse 0.15'e çevir
        prim = prim / 100
    hizmetler = [tamsayi(h, "hizmet") for h in (v.get("hizmetler") or [])]
    kisi = sorgu("SELECT personel_ekle(%s, %s, %s, %s, %s, %s::numeric, %s::int[]) AS id",
                 (v["ad"], v["soyad"], telefon_duzelt(v["telefon"]), v.get("eposta") or "",
                  v["uzmanlik"], prim, hizmetler), tek=True)["id"]
    return jsonify(id=kisi, mesaj="Personel eklendi."), 201


@app.put("/api/admin/staff/<int:personel>/status")
@yonetici
def personel_durum(personel):
    v = request.get_json(silent=True) or {}
    if "aktif" not in v:
        raise ApiHatasi("Eksik alan: aktif")
    s = sorgu("UPDATE personel SET aktif = %s WHERE kisi_id = %s RETURNING aktif", (bool(v["aktif"]), personel), tek=True)
    if not s:
        raise ApiHatasi("Personel bulunamadı.", 404)
    return jsonify(aktif=s["aktif"])


@app.put("/api/admin/staff/<int:personel>/plan")
@yonetici
def plan_guncelle(personel):
    v = request.get_json(silent=True)
    if not isinstance(v, list) or not all(isinstance(g, dict) and {"gun", "baslangic", "bitis"} <= g.keys() for g in v):
        raise ApiHatasi("Çalışma planı liste olmalı: [{gun, baslangic, bitis}].")
    with psycopg.connect(DB) as baglanti:           # tek işlem: hepsi ya da hiçbiri
        if not baglanti.execute("SELECT 1 FROM personel WHERE kisi_id = %s", (personel,)).fetchone():
            raise ApiHatasi("Personel bulunamadı.", 404)
        baglanti.execute("DELETE FROM calisma_plani WHERE personel_id = %s", (personel,))
        for g in v:
            baglanti.execute("INSERT INTO calisma_plani (personel_id, gun, baslangic, bitis) VALUES (%s, %s, %s, %s)",
                             (personel, g["gun"], g["baslangic"], g["bitis"]))
    return jsonify(mesaj="Çalışma planı kaydedildi.")


@app.post("/api/admin/staff/<int:personel>/leave")
@yonetici
def izin_ekle(personel):
    v = govde("baslangic", "bitis")
    sorgu("INSERT INTO izin (personel_id, baslangic, bitis, aciklama) VALUES (%s, %s, %s, %s)",
          (personel, v["baslangic"], v["bitis"], v.get("aciklama")))
    return jsonify(mesaj="İzin eklendi."), 201


@app.get("/api/admin/reports")
@yonetici
def raporlar():
    return jsonify(
        aylik_gelir=sorgu("SELECT * FROM v_aylik_gelir", rol="salon_yonetici"),
        personel_prim=sorgu("""SELECT * FROM v_personel_prim
                                WHERE ay = date_trunc('month', current_date) ORDER BY sira""", rol="salon_yonetici"),
        kritik_stok=sorgu("SELECT * FROM v_kritik_stok", rol="salon_yonetici"),
        populer=sorgu("SELECT * FROM v_populer_hizmet ORDER BY genel_sira LIMIT 10", rol="salon_yonetici"),
        ozet=sorgu("""
            SELECT count(*) FILTER (WHERE tarih = current_date AND durum <> 'iptal') AS bugun,
                   count(*) FILTER (WHERE tarih > current_date AND durum IN ('bekliyor', 'onaylandi')) AS yaklasan,
                   count(*) FILTER (WHERE durum = 'bekliyor' AND baslangic > now()) AS onay_bekleyen,
                   (SELECT count(*) FROM musteri) AS musteri
              FROM v_randevu_detay""", tek=True, rol="salon_yonetici"),
    )


if __name__ == "__main__":
    # 0.0.0.0: yerel ağdaki telefon ve diğer bilgisayarlar da bağlanabilsin
    port = int(os.environ.get("PORT", 5050))
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("10.255.255.255", 1))          # paket gönderilmez; yalnızca yerel IP bulunur
        ip = s.getsockname()[0]
        s.close()
    except OSError:
        ip = "<bilgisayar-ip>"
    print(f"Müşteri sayfası : http://localhost:{port}   (aynı ağdan: http://{ip}:{port})")
    print(f"Yönetici paneli : http://localhost:{port}/yonetim")
    app.run(host="0.0.0.0", port=port, debug=False, threaded=True)
