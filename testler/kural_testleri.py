"""
İş kuralı testleri (db/06_testler.sql) — psql olmadan çalıştırır.
Tüm testler tek işlemde çalışır ve sonunda geri alınır; veri değişmez.

    python testler/kural_testleri.py
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import psycopg  # noqa: E402
from kur import KOK, ayar_oku, baglanti_metni, sql_dosyasi_calistir  # noqa: E402

with psycopg.connect(baglanti_metni(ayar_oku()), autocommit=True) as b:
    sql_dosyasi_calistir(b, os.path.join(KOK, "db", "06_testler.sql"), cikti=True)
