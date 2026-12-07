# Güzellik Salonu Randevu Sistemi

Öztürk Bağcı — 240312006. Tek proje, iki derse:
- **Veritabanı Yönetim Sistemleri:** PostgreSQL şeması, kısıtlar, tetikleyiciler, saklı yordamlar, görünümler, roller ve satır düzeyi güvenlik (`db/`)
- **Veri Haberleşmesi ve Bilgisayar Ağları:** istemci–sunucu, HTTP + JSON REST API, yerel ağdan erişim (`web/`)

## Gerekenler
- **PostgreSQL 15 veya üstü** (17 önerilir). Windows: postgresql.org → Download → Windows (EDB) kurucusu. Kurulumda belirlenen `postgres` parolası bir kez sorulacak.
- **Python 3.11 veya üstü.** Windows kurulumunda "Add python.exe to PATH" işaretli olmalı.
- `psql` gerekmez; SQL dosyalarını kurulum betiği Python ile çalıştırır.

## Çalıştırma

### Windows (en kolay yol)
Klasördeki **`baslat.bat`** dosyasına çift tıklayın. Betik sırasıyla şunları yapar:
1. Python paketlerini (Flask, psycopg) kurar.
2. İlk açılışta PostgreSQL port ve parolasını sorar, `salon` veritabanını oluşturur, şemayı ve örnek veriyi yükler.
3. Sunucuyu başlatır ve tarayıcıda `http://localhost:5050` adresini açar.

### Visual Studio Code terminali ya da komut satırı (tüm sistemler)
```sh
python -m pip install -r requirements.txt
python kur.py              # bir kez: veritabanını kurar (port + parola sorar), ayar.json yazar
python web/app.py          # sunucu: http://localhost:5050
```
macOS/Linux'ta `python` yerine `python3` yazın ya da `sh baslat.sh` kullanın.

- **Müşteri sayfası:** `http://localhost:5050`. Aynı Wi-Fi'deki telefondan da açılır; sunucu açılırken `http://<ip>:5050` adresini yazar. Windows güvenlik duvarı sorarsa "İzin ver" deyin.
- **Yönetici paneli:** `http://localhost:5050/yonetim`. Kullanıcı adı `yonetici` (ya da `yonetici@salon.test`), şifre `salon123`.
- **Sıfırdan kurmak:** `python kur.py` komutunu yeniden çalıştırın. Şema ve örnek veri baştan yüklenir.

## Testler (sunucu açıkken ikinci bir terminalde)
```sh
python testler/kural_testleri.py     # 45 iş kuralı testi (olumlu/olumsuz), sonunda geri alınır
python testler/performans.py         # indeksli / indekssiz EXPLAIN ANALYZE karşılaştırması
python testler/eszamanli_test.py     # 10 istemci aynı saate: 1 × 201, 9 × 409 + yanıt süreleri
python testler/yanit_suresi.py       # kısa yanıt süresi ölçümü
```
`db/06_testler.sql` ve `db/07_performans.sql` dosyaları `psql -f` ile de çalıştırılabilir.

## Klasörler
| Yol | İçerik |
|---|---|
| `baslat.bat` / `baslat.sh` | Tek adımda kur ve çalıştır (Windows / macOS-Linux) |
| `kur.py` | Veritabanını oluşturur ve `db/` dosyalarını sırayla yükler |
| `db/01_sema.sql` | Tablolar, CHECK/UNIQUE/FK, çakışma için dışlama kısıtı (btree_gist), indeksler |
| `db/02_kurallar.sql` | Kurallar (i)–(v) tetikleyicileri; `randevu_al`, `randevu_iptal`, `randevu_durum`, `paket_sat`, `odeme_al`, `bos_saatler` |
| `db/03_gorunumler.sql` | Günlük liste, aylık gelir (LAG), personel primi (RANK), kritik stok, popüler hizmetler |
| `db/04_guvenlik.sql` | `salon_yonetici`, `salon_personel`, `salon_musteri` rolleri ve satır düzeyi güvenlik (RLS) |
| `db/05_ornek_veri.sql` | 200 müşteri, 8 personel, 30 hizmet, yaklaşık 2000 randevu (bugüne göre üretilir) |
| `db/06_testler.sql` | 45 olumlu/olumsuz kural testi (geri alınır, veri değişmez) |
| `db/07_performans.sql` | İndeksli / indekssiz sorgu planları |
| `db/08_yonetici.sql` | Yönetici hesapları (parola scrypt özeti olarak saklanır) |
| `db/09_personel_ekle.sql` | Personel ekleme yordamı (örtüşen kişi hiyerarşisi) |
| `web/app.py` | Flask sunucusu (REST API, JSON) |
| `web/static/` | Müşteri sayfası (`/`) ve yönetici paneli (`/yonetim`) |
| `testler/` | Kural, performans, eşzamanlılık ve yanıt süresi testleri |
| `rapor/` | Raporların LaTeX kaynakları ve EER diyagramı |
| `Dockerfile`, `docker-compose.yml` | Sunucuda yayın için (isteğe bağlı) |

## Sık karşılaşılan sorunlar
- **"Bağlanılamadı: password authentication failed"**: PostgreSQL kurulurken girilen parolayı yazın.
- **"Connection refused"**: PostgreSQL servisi çalışmıyor ya da port farklı. Windows'ta Hizmetler'de `postgresql-x64-17` çalışıyor olmalı.
- **5050 portu dolu**: `PORT=5051` ortam değişkeniyle başlatın. Windows'ta: `set PORT=5051 && python web\app.py`.

## API
| Yöntem | Yol | Açıklama | Kodlar |
|---|---|---|---|
| GET | `/api/services` | Hizmetler | 200 |
| GET | `/api/staff?hizmet=1,2` | Hizmetleri yapabilen personel | 200 |
| GET | `/api/slots?personel=&tarih=&hizmet=` | Boş saatler | 200, 400 |
| POST | `/api/appointments` | Randevu al | 201, 400, 404, 409 |
| GET | `/api/appointments?telefon=` | Müşterinin randevuları (RLS ile) | 200, 404 |
| DELETE | `/api/appointments/{id}?telefon=` | İptal | 200, 404, 409 |
| — | `/api/admin/...` | Giriş (kullanıcı adı veya e-posta + şifre, `yonetici_hesap`, scrypt), onay bekleyenler (`/pending`), toplu onay (`/appointments/bulk-status`), günlük liste, durum, ödeme, hizmet, personel planı, izin, raporlar | 401 girişsiz |

## Ölçülen sonuçlar (6 Aralık 2026, aynı bilgisayar)
- Kural testleri: 45/45 geçti
- İki oturum aynı saate: biri kabul, diğeri red (dışlama kısıtı)
- 10 istemci aynı anda aynı saate (HTTP): 1 × 201, 9 × 409
- Ortalama yanıt: hizmet listesi 2,6 ms, boş saatler 5,3 ms, randevu alma 7,2 ms; 20 eşzamanlı istemcide boş saatler 26,5 ms
