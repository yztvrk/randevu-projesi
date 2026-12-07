"""
Eşzamanlılık ve performans testi.

1) Veritabanı düzeyi: iki ayrı oturum aynı personel ve saate aynı anda randevu ister,
   yalnızca biri kabul edilmeli (dışlama kısıtı).
2) HTTP düzeyi: N istemci aynı saate aynı anda POST /api/appointments gönderir;
   tam olarak bir 201, geri kalanı 409 dönmeli.
3) Yanıt süresi: tek istemci ve eşzamanlı istemcilerle ortalama/yüzdelik süreler.

Sunucu açık olmalı:  python web/app.py
Çalıştırma:          python testler/eszamanli_test.py [sunucu_adresi]
Test kayıtları (0555 ile başlayan telefonlar) sonunda silinir.
"""
import json
import os
import statistics
import sys
import threading
import time
import urllib.request
import urllib.error
from concurrent.futures import ThreadPoolExecutor
from datetime import date, timedelta

import psycopg

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from kur import ayar_oku, baglanti_metni  # noqa: E402
DB = baglanti_metni(ayar_oku()) + " options='-c search_path=salon,public'"
SUNUCU = sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:5050"


def istek(yol, veri=None, yontem=None):
    govde = json.dumps(veri).encode() if veri is not None else None
    r = urllib.request.Request(SUNUCU + yol, data=govde, method=yontem or ("POST" if govde else "GET"),
                               headers={"Content-Type": "application/json"})
    t0 = time.perf_counter()
    try:
        with urllib.request.urlopen(r, timeout=10) as y:
            kod, cevap = y.status, json.loads(y.read())
    except urllib.error.HTTPError as e:
        kod, cevap = e.code, json.loads(e.read() or b"{}")
    return kod, cevap, (time.perf_counter() - t0) * 1000


def bos_saat(personel, hizmet, gun_sonra):
    tarih = (date.today() + timedelta(days=gun_sonra)).isoformat()
    _, v, _ = istek(f"/api/slots?personel={personel}&tarih={tarih}&hizmet={hizmet}")
    return tarih, v["saatler"]


def ilk_bos_gun(personel, hizmet, gun_sonra):
    """gun_sonra'dan başlayarak personelin boş saati olan ilk günü bulur (kapalı günleri atlar)."""
    for i in range(gun_sonra, gun_sonra + 7):
        tarih, saatler = bos_saat(personel, hizmet, i)
        if saatler:
            return tarih, saatler
    raise SystemExit(f"Personel {personel} için önümüzdeki günlerde boş saat bulunamadı.")


def temizle():
    with psycopg.connect(DB) as b:
        b.execute("""DELETE FROM randevu WHERE musteri_id IN (SELECT kisi_id FROM kisi WHERE telefon LIKE '0555%')""")
        b.execute("DELETE FROM musteri WHERE kisi_id IN (SELECT kisi_id FROM kisi WHERE telefon LIKE '0555%')")
        b.execute("DELETE FROM kisi WHERE telefon LIKE '0555%'")


def baslik(m):
    print("\n" + m + "\n" + "-" * len(m))


def test_veritabani():
    baslik("1) Veritabanı düzeyi: iki oturum, aynı saat")
    tarih, saatler = ilk_bos_gun(1, 1, 3)
    zaman = f"{tarih} {saatler[0]}"
    with psycopg.connect(DB) as b:
        m = [b.execute("SELECT musteri_bul_veya_ekle('Test', %s, %s, NULL, true)",
                       (f"Oturum{i}", f"0555000000{i}")).fetchone()[0] for i in (1, 2)]
    engel = threading.Barrier(2)
    sonuc = {}

    def oturum(i):
        with psycopg.connect(DB) as b:
            engel.wait()                       # iki işlem aynı anda başlasın
            try:
                rid = b.execute("SELECT randevu_al(%s, 1, %s, ARRAY[1])", (m[i], zaman)).fetchone()[0]
                b.commit()
                sonuc[i] = f"KABUL (randevu #{rid})"
            except psycopg.Error as e:
                sonuc[i] = f"RED ({e.sqlstate}: {e.diag.message_primary})"

    t = [threading.Thread(target=oturum, args=(i,)) for i in (0, 1)]
    [x.start() for x in t]
    [x.join() for x in t]
    for i in (0, 1):
        print(f"  Oturum {i + 1}: {sonuc[i]}")
    kabul = sum("KABUL" in s for s in sonuc.values())
    print("  SONUÇ:", "GEÇTİ — yalnızca biri kabul edildi" if kabul == 1 else f"BAŞARISIZ — {kabul} kabul")
    return kabul == 1


def test_http(n=10):
    baslik(f"2) HTTP düzeyi: {n} istemci aynı anda aynı saate randevu istiyor")
    tarih, saatler = ilk_bos_gun(2, 1, 3)
    zaman = f"{tarih}T{saatler[0]}"
    engel = threading.Barrier(n)

    def musteri(i):
        engel.wait()
        return istek("/api/appointments", {"ad": "Test", "soyad": f"İstemci{i}", "telefon": f"0555100{i:04d}",
                                           "kvkk": True, "personel": 2, "hizmetler": [1], "baslangic": zaman})

    with ThreadPoolExecutor(n) as h:
        sonuclar = list(h.map(musteri, range(n)))
    kodlar = [k for k, _, _ in sonuclar]
    for k, c, ms in sonuclar[:3]:
        print(f"  {k}  {c.get('hata') or 'randevu #' + str(c.get('randevu_id'))}  ({ms:.0f} ms)")
    print(f"  …  201: {kodlar.count(201)} adet, 409: {kodlar.count(409)} adet, diğer: {n - kodlar.count(201) - kodlar.count(409)}")
    ok = kodlar.count(201) == 1 and kodlar.count(409) == n - 1
    print("  SONUÇ:", "GEÇTİ" if ok else "BAŞARISIZ")
    return ok


def ozet(adi, sureler):
    s = sorted(sureler)
    print(f"  {adi:<38} ort {statistics.mean(s):6.1f} ms   medyan {statistics.median(s):6.1f}   "
          f"%95 {s[int(len(s) * .95) - 1]:6.1f}   en çok {s[-1]:6.1f}")


def test_performans():
    baslik("3) Yanıt süreleri")
    tarih = (date.today() + timedelta(days=5)).isoformat()
    for _ in range(5):
        istek("/api/services")                       # ısınma

    ozet("GET /api/services (tek istemci, 100)", [istek("/api/services")[2] for _ in range(100)])
    ozet("GET /api/slots (tek istemci, 100)",
         [istek(f"/api/slots?personel=3&tarih={tarih}&hizmet=9")[2] for _ in range(100)])

    # Randevu alma: farklı saatlere sırayla
    sureler = []
    for gun in range(5, 12):
        t, saatler = bos_saat(3, 13, gun)        # 30 dk nail art
        for s in saatler[::2][:6]:
            k, _, ms = istek("/api/appointments", {"ad": "Perf", "soyad": "Test", "telefon": "05552000000",
                                                   "kvkk": True, "personel": 3, "hizmetler": [13],
                                                   "baslangic": f"{t}T{s}"})
            if k == 201:
                sureler.append(ms)
    ozet(f"POST /api/appointments (tek, {len(sureler)})", sureler)

    for n in (5, 20):
        with ThreadPoolExecutor(n) as h:
            sureler = [ms for _, _, ms in h.map(lambda _: istek(f"/api/slots?personel=3&tarih={tarih}&hizmet=9"),
                                                 range(n * 20))]
        ozet(f"GET /api/slots ({n} eşzamanlı istemci)", sureler)


if __name__ == "__main__":
    print("Sunucu:", SUNUCU)
    temizle()
    try:
        a = test_veritabani()
        b = test_http()
        test_performans()
    finally:
        temizle()
    print("\nTest kayıtları silindi.")
    sys.exit(0 if a and b else 1)
