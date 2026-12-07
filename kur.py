"""
Güzellik Salonu Randevu Sistemi — kurulum (Windows, macOS, Linux)

    python kur.py

1. PostgreSQL bağlantı bilgilerini sorar (Enter = köşeli parantezdeki değer).
2. "salon" veritabanını yoksa oluşturur.
3. db/ klasöründeki SQL dosyalarını sırayla çalıştırır (şema, kurallar,
   görünümler, roller + RLS, örnek veri, yönetici hesabı, personel ekleme).
4. Bilgileri ayar.json dosyasına yazar; web/app.py ve testler buradan okur.

psql gerekmez: SQL dosyaları Python (psycopg) ile çalıştırılır.
"""
import getpass
import json
import os
import re
import sys

try:
    import psycopg
    from psycopg.conninfo import make_conninfo
except ImportError:
    sys.exit("psycopg kurulu değil. Önce:  python -m pip install -r requirements.txt")

KOK = os.path.dirname(os.path.abspath(__file__))
AYAR = os.path.join(KOK, "ayar.json")
KURULUM = ["01_sema.sql", "02_kurallar.sql", "03_gorunumler.sql", "04_guvenlik.sql",
           "05_ornek_veri.sql", "08_yonetici.sql", "09_personel_ekle.sql"]
VARSAYILAN = {"host": "localhost", "port": 5432, "user": "postgres", "password": "", "dbname": "salon"}


def ayar_oku():
    a = dict(VARSAYILAN)
    if os.path.exists(AYAR):
        with open(AYAR, encoding="utf-8") as f:
            a.update(json.load(f))
    return a


def baglanti_metni(a, dbname=None):
    parca = {"host": a["host"], "port": a["port"], "user": a["user"], "dbname": dbname or a["dbname"],
             "client_encoding": "utf8", "connect_timeout": 5}
    if a.get("password"):
        parca["password"] = a["password"]
    return make_conninfo(**parca)


_DOLAR = re.compile(r"\$[A-Za-z_]*\$")


def sql_parcala(metin):
    """SQL dosyasını komutlara böler. psql'e özgü \\ satırlarını ("meta") ayrı verir.
    $$ ... $$ gövdelerinin içindeki noktalı virgüller bölmez."""
    tampon, acik = [], None
    for satir in metin.splitlines():
        if acik is None and satir.lstrip().startswith("\\") and \
                not re.sub(r"--[^\n]*", "", "\n".join(tampon)).strip():
            tampon = []                     # yalnızca yorum birikmişti
            yield ("meta", satir.strip())
            continue
        tampon.append(satir)
        for etiket in _DOLAR.findall(satir):
            if acik is None:
                acik = etiket
            elif etiket == acik:
                acik = None
        if acik is None and satir.rstrip().endswith(";"):
            komut = "\n".join(tampon).strip()
            tampon = []
            if re.sub(r"--[^\n]*", "", komut).strip(" ;\n"):
                yield ("sql", komut)
    kalan = "\n".join(tampon).strip()
    if re.sub(r"--[^\n]*", "", kalan).strip(" ;\n"):
        yield ("sql", kalan)


def tablo_yaz(cur):
    basliklar = [d.name for d in cur.description]
    satirlar = [["" if v is None else str(v) for v in r] for r in cur.fetchall()]
    if basliklar == ["QUERY PLAN"]:
        for r in satirlar:
            print(r[0])
        print()
        return
    gen = [max(len(b), *(len(r[i]) for r in satirlar)) if satirlar else len(b) for i, b in enumerate(basliklar)]
    print(" | ".join(b.ljust(g) for b, g in zip(basliklar, gen)))
    print("-+-".join("-" * g for g in gen))
    for r in satirlar:
        print(" | ".join(v.ljust(g) for v, g in zip(r, gen)))
    print()


def sql_dosyasi_calistir(baglanti, yol, cikti=False):
    """Dosyayı psql gibi çalıştırır: \\echo yazdırır, \\o /dev/null çıktıyı susturur, \\o geri açar."""
    with open(yol, encoding="utf-8") as f:
        metin = f.read()
    sessiz = not cikti
    with baglanti.cursor() as cur:
        for tur, komut in sql_parcala(metin):
            if tur == "meta":
                if komut.startswith("\\echo") and not sessiz:
                    print(komut[5:].strip().strip("'"))
                elif komut.startswith("\\o"):
                    sessiz = (not cikti) or len(komut.split()) > 1
                continue
            cur.execute(komut)
            if not sessiz and cur.description:
                tablo_yaz(cur)


def sor(metin, varsayilan):
    if not sys.stdin.isatty():
        return varsayilan
    yanit = input(f"{metin} [{varsayilan}]: ").strip()
    return yanit or varsayilan


def main():
    print("Güzellik Salonu Randevu Sistemi — kurulum\n")
    a = ayar_oku()
    a["host"] = os.environ.get("PGHOST", a["host"])
    a["port"] = int(os.environ.get("PGPORT", a["port"]))
    a["user"] = os.environ.get("PGUSER", a["user"])
    a["password"] = os.environ.get("PGPASSWORD", a["password"])

    for deneme in range(3):
        a["host"] = sor("PostgreSQL sunucusu", a["host"])
        a["port"] = int(sor("Port", a["port"]))
        a["user"] = sor("Kullanıcı", a["user"])
        if sys.stdin.isatty():
            p = getpass.getpass("Parola (PostgreSQL kurulurken belirlenen; yazarken görünmez): ")
            a["password"] = p or a["password"]
        try:
            ana = psycopg.connect(baglanti_metni(a, "postgres"), autocommit=True)
            break
        except psycopg.OperationalError as e:
            print(f"\nBağlanılamadı: {str(e).strip().splitlines()[-1]}")
            print("PostgreSQL çalışıyor mu, port ve parola doğru mu? Tekrar deneyin.\n")
            if not sys.stdin.isatty():
                sys.exit(1)
    else:
        sys.exit("Bağlantı kurulamadı.")

    with ana:
        surum = ana.info.server_version
        if surum < 150000:
            sys.exit(f"PostgreSQL {surum // 10000} bulundu; en az 15 gerekir (17 önerilir).")
        var = ana.execute("SELECT 1 FROM pg_database WHERE datname = %s", (a["dbname"],)).fetchone()
        if not var:
            print(f"→ '{a['dbname']}' veritabanı oluşturuluyor")
            ana.execute(f'CREATE DATABASE "{a["dbname"]}" ENCODING \'UTF8\' TEMPLATE template0')

    with psycopg.connect(baglanti_metni(a), autocommit=True) as b:
        for ad in KURULUM:
            print(f"→ db/{ad}")
            sql_dosyasi_calistir(b, os.path.join(KOK, "db", ad))

    with open(AYAR, "w", encoding="utf-8") as f:
        json.dump(a, f, ensure_ascii=False, indent=2)

    print("\nKurulum tamam. Bağlantı bilgileri ayar.json dosyasına yazıldı.")
    print("Sunucuyu başlatmak için:  python web/app.py")
    print("  Müşteri sayfası : http://localhost:5050")
    print("  Yönetici paneli : http://localhost:5050/yonetim   (kullanıcı: yonetici, şifre: salon123)")
    print("  Kural testleri  : python testler/kural_testleri.py")


if __name__ == "__main__":
    main()
