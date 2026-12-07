"""
Yanıt süresi ölçümü: sunucuya salt okuma istekleri gönderir, ortalama/medyan/%95 süreleri yazar.

    python testler/yanit_suresi.py                          (bu bilgisayardaki sunucu)
    python testler/yanit_suresi.py http://192.168.1.40:5050 (aynı ağdaki başka bir bilgisayar)
"""
import statistics, sys, time, json, urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import date, timedelta

taban = (sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:5050").rstrip("/")
n = int(sys.argv[2]) if len(sys.argv) > 2 else 50

BASLIK = {"User-Agent": "salon-olcum/1.0"}   # canlı sitedeki güvenlik katmanı varsayılan Python kimliğini engelliyor


def ac(yol):
    return urllib.request.urlopen(urllib.request.Request(taban + yol, headers=BASLIK), timeout=10)


def al(yol):
    t = time.perf_counter()
    with ac(yol) as y:
        y.read()
    return (time.perf_counter() - t) * 1000

hizmet = min(json.load(ac("/api/services")), key=lambda h: h["sure_dk"])["id"]     # en kısa hizmet
personel = json.load(ac(f"/api/staff?hizmet={hizmet}"))[0]["id"]
gunler = [(date.today() + timedelta(days=i)).isoformat() for i in range(1, 15)]
gun = next((g for g in gunler if json.load(ac(f"/api/slots?personel={personel}&tarih={g}&hizmet={hizmet}"))["saatler"]),
           gunler[0])
yollar = {"Hizmet listesi": "/api/services", "Boş saatler": f"/api/slots?personel={personel}&tarih={gun}&hizmet={hizmet}",
          "Ana sayfa": "/"}
print(f"Hedef: {taban}  ({n} tekrar)")
for ad, yol in yollar.items():
    al(yol)  # ısınma
    s = sorted(al(yol) for _ in range(n))
    print(f"{ad:16} ort {statistics.mean(s):6.1f} ms  medyan {statistics.median(s):6.1f}  p95 {s[int(n*.95)-1]:6.1f}")
with ThreadPoolExecutor(20) as h:
    t = time.perf_counter()
    s = list(h.map(lambda _: al(yollar["Boş saatler"]), range(100)))
    toplam = time.perf_counter() - t
print(f"20 eşzamanlı istemci, 100 boş saat isteği: ort {statistics.mean(s):.1f} ms, {100/toplam:.0f} istek/sn")
