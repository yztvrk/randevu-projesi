-- ============================================================
--  5. Örnek veri — gerçek kişi verisi değildir, rastgele üretilmiştir.
--  Tarihler bugüne göre: son 35 gün geçmiş randevular, önümüzdeki 10 gün yaklaşanlar.
-- ============================================================
SET search_path = salon, public;
SELECT setseed(0.2403);

-- ---------- Kategoriler ve hizmetler (30) ----------
INSERT INTO kategori (ad) VALUES
 ('Saç'), ('Tırnak'), ('Cilt Bakımı'), ('Epilasyon'), ('Makyaj ve Kaş-Kirpik'), ('Masaj');

INSERT INTO hizmet (kategori_id, ad, sure_dk, fiyat) VALUES
 (1, 'Kadın saç kesimi', 45, 450), (1, 'Erkek saç kesimi', 30, 300), (1, 'Fön', 30, 250),
 (1, 'Dip boya', 90, 900), (1, 'Komple boya', 120, 1400), (1, 'Balyaj', 180, 2800),
 (1, 'Keratin bakımı', 150, 2200), (1, 'Topuz', 60, 750),
 (2, 'Manikür', 45, 350), (2, 'Pedikür', 60, 450), (2, 'Kalıcı oje', 60, 500),
 (2, 'Protez tırnak', 120, 1200), (2, 'Nail art', 30, 250),
 (3, 'Klasik cilt bakımı', 60, 900), (3, 'Hydrafacial', 75, 1800), (3, 'Leke bakımı', 60, 1100),
 (3, 'Akne bakımı', 60, 1000), (3, 'Dermapen', 60, 1500),
 (4, 'Lazer epilasyon - tüm vücut', 90, 2500), (4, 'Lazer epilasyon - bölgesel', 30, 700),
 (4, 'Ağda - tüm bacak', 45, 500), (5, 'İpek kirpik', 120, 1300),
 (5, 'Günlük makyaj', 45, 800), (5, 'Gelin makyajı', 120, 4500), (5, 'Kaş tasarımı', 30, 300),
 (5, 'Kirpik lifting', 60, 750), (5, 'Microblading', 120, 3500),
 (6, 'Klasik masaj', 60, 1200), (6, 'Aromaterapi masajı', 75, 1500), (6, 'Bölgesel incelme', 45, 900);

-- ---------- Ürünler ve hizmet başına tüketim ----------
INSERT INTO urun (ad, birim, stok, kritik_seviye) VALUES
 ('Saç boyası', 'ml', 100000, 1500), ('Oksidan', 'ml', 100000, 2000), ('Şampuan', 'ml', 100000, 2000),
 ('Keratin solüsyonu', 'ml', 100000, 500), ('Saç spreyi', 'ml', 100000, 600),
 ('Kalıcı oje', 'ml', 100000, 100), ('Protez tırnak jeli', 'gr', 100000, 150), ('Aseton', 'ml', 100000, 500),
 ('Cilt maskesi', 'adet', 100000, 20), ('Serum', 'ml', 100000, 200), ('Lazer jeli', 'ml', 100000, 1000),
 ('Ağda', 'gr', 100000, 1000), ('Kirpik yapıştırıcısı', 'ml', 100000, 15), ('Masaj yağı', 'ml', 100000, 800);

INSERT INTO hizmet_urun (hizmet_id, urun_id, miktar)
SELECT h.hizmet_id, u.urun_id, x.miktar
  FROM (VALUES
    ('Kadın saç kesimi', 'Şampuan', 20), ('Erkek saç kesimi', 'Şampuan', 15), ('Fön', 'Şampuan', 20),
    ('Fön', 'Saç spreyi', 10), ('Dip boya', 'Saç boyası', 60), ('Dip boya', 'Oksidan', 60),
    ('Komple boya', 'Saç boyası', 120), ('Komple boya', 'Oksidan', 120), ('Komple boya', 'Şampuan', 25),
    ('Balyaj', 'Saç boyası', 100), ('Balyaj', 'Oksidan', 150), ('Keratin bakımı', 'Keratin solüsyonu', 80),
    ('Topuz', 'Saç spreyi', 30), ('Manikür', 'Aseton', 10), ('Pedikür', 'Aseton', 10),
    ('Kalıcı oje', 'Kalıcı oje', 3), ('Kalıcı oje', 'Aseton', 15), ('Protez tırnak', 'Protez tırnak jeli', 12),
    ('Klasik cilt bakımı', 'Cilt maskesi', 1), ('Hydrafacial', 'Serum', 10), ('Leke bakımı', 'Serum', 8),
    ('Akne bakımı', 'Cilt maskesi', 1), ('Dermapen', 'Serum', 6),
    ('Lazer epilasyon - tüm vücut', 'Lazer jeli', 80), ('Lazer epilasyon - bölgesel', 'Lazer jeli', 25),
    ('Ağda - tüm bacak', 'Ağda', 60), ('İpek kirpik', 'Kirpik yapıştırıcısı', 1),
    ('Klasik masaj', 'Masaj yağı', 40), ('Aromaterapi masajı', 'Masaj yağı', 50), ('Bölgesel incelme', 'Masaj yağı', 25)
  ) AS x(hizmet, urun, miktar)
  JOIN hizmet h ON h.ad = x.hizmet
  JOIN urun u ON u.ad = x.urun;

-- ---------- Paketler ----------
INSERT INTO paket (ad, hizmet_id, seans_sayisi, fiyat)
SELECT x.ad, h.hizmet_id, x.seans, x.fiyat
  FROM (VALUES ('Lazer 6 seans (tüm vücut)', 'Lazer epilasyon - tüm vücut', 6, 12000),
               ('Bölgesel lazer 8 seans', 'Lazer epilasyon - bölgesel', 8, 4500),
               ('Cilt bakımı kürü 5 seans', 'Klasik cilt bakımı', 5, 3800),
               ('Hydrafacial 4 seans', 'Hydrafacial', 4, 6000),
               ('İncelme 10 seans', 'Bölgesel incelme', 10, 7000)) AS x(ad, hizmet, seans, fiyat)
  JOIN hizmet h ON h.ad = x.hizmet;

-- ---------- Personel (8) ----------
INSERT INTO kisi (ad, soyad, telefon, eposta, dogum_tarihi) VALUES
 ('Selin', 'Aydın', '05300000001', 'selin@salon.test', '1990-03-12'),
 ('Burak', 'Çelik', '05300000002', 'burak@salon.test', '1988-07-25'),
 ('Derya', 'Kaya', '05300000003', 'derya@salon.test', '1995-01-08'),
 ('Ezgi', 'Şahin', '05300000004', 'ezgi@salon.test', '1993-11-30'),
 ('Melis', 'Doğan', '05300000005', 'melis@salon.test', '1991-05-17'),
 ('Gizem', 'Yıldız', '05300000006', 'gizem@salon.test', '1997-09-02'),
 ('Ceren', 'Öztürk', '05300000007', 'ceren@salon.test', '1994-12-14'),
 ('Okan', 'Arslan', '05300000008', 'okan@salon.test', '1986-04-21');

INSERT INTO personel (kisi_id, uzmanlik, prim_orani, ise_giris)
SELECT k.kisi_id, x.uzmanlik, x.oran, x.giris::date
  FROM (VALUES ('05300000001', 'Kuaför', 0.12, '2020-02-01'),
               ('05300000002', 'Kuaför', 0.10, '2021-06-15'),
               ('05300000003', 'Manikür-pedikür', 0.10, '2022-09-01'),
               ('05300000004', 'Cilt bakım uzmanı', 0.12, '2019-04-01'),
               ('05300000005', 'Lazer ve epilasyon', 0.08, '2021-01-10'),
               ('05300000006', 'Makyaj ve kaş-kirpik', 0.12, '2023-03-01'),
               ('05300000007', 'Cilt ve lazer', 0.10, '2022-02-14'),
               ('05300000008', 'Masaj terapisti', 0.15, '2020-10-05')) AS x(tel, uzmanlik, oran, giris)
  JOIN kisi k ON k.telefon = x.tel;

-- Yapabilir ilişkisi (kategori bazında + birkaç çapraz yetenek)
INSERT INTO personel_hizmet (personel_id, hizmet_id)
SELECT p.kisi_id, h.hizmet_id
  FROM personel p JOIN kisi k USING (kisi_id), hizmet h JOIN kategori c USING (kategori_id)
 WHERE (k.ad IN ('Selin', 'Burak') AND c.ad = 'Saç')
    OR (k.ad = 'Derya' AND c.ad = 'Tırnak')
    OR (k.ad = 'Ezgi'  AND c.ad = 'Cilt Bakımı')
    OR (k.ad = 'Melis' AND c.ad = 'Epilasyon')
    OR (k.ad = 'Gizem' AND c.ad = 'Makyaj ve Kaş-Kirpik')
    OR (k.ad = 'Ceren' AND (c.ad = 'Cilt Bakımı' OR h.ad LIKE 'Lazer%'))
    OR (k.ad = 'Okan'  AND c.ad = 'Masaj')
    OR (k.ad = 'Selin' AND h.ad IN ('Gelin makyajı', 'Günlük makyaj'))
    OR (k.ad = 'Gizem' AND h.ad IN ('Topuz', 'Fön', 'Manikür'));

-- Çalışma planı: ilk dördü Pzt–Cmt 09–19, diğerleri Sal–Paz 10–20 (Okan Paz 12–20)
INSERT INTO calisma_plani (personel_id, gun, baslangic, bitis)
SELECT p.kisi_id, g, time '09:00', time '19:00'
  FROM personel p JOIN kisi k USING (kisi_id), generate_series(1, 6) g
 WHERE k.ad IN ('Selin', 'Burak', 'Derya', 'Ezgi')
UNION ALL
SELECT p.kisi_id, g, CASE WHEN k.ad = 'Okan' AND g = 7 THEN '12:00'::time ELSE '10:00' END, time '20:00'
  FROM personel p JOIN kisi k USING (kisi_id), generate_series(2, 7) g
 WHERE k.ad IN ('Melis', 'Gizem', 'Ceren', 'Okan');

-- İzinler: Burak bir hafta sonra iki gün, Ezgi yarın öğleden sonra
INSERT INTO izin (personel_id, baslangic, bitis, aciklama)
SELECT kisi_id, current_date + 7, current_date + 9, 'Yıllık izin' FROM kisi WHERE ad = 'Burak'
UNION ALL
SELECT kisi_id, current_date + 1 + time '14:00', current_date + 1 + time '19:00', 'Doktor'
  FROM kisi WHERE ad = 'Ezgi';

-- ---------- Müşteriler (200) ----------
INSERT INTO kisi (ad, soyad, telefon, eposta, dogum_tarihi)
SELECT ad, soyad, telefon,
       CASE WHEN random() < 0.7 THEN 'musteri' || i || '@ornek.test' END,
       DATE '1965-01-01' + (random() * 14000)::int
  FROM (SELECT i,
               (ARRAY['Ayşe','Fatma','Zeynep','Elif','Merve','Esra','Büşra','Ece','Deniz','Seda',
                      'Gamze','Tuğba','Hande','İrem','Nazlı','Pınar','Sibel','Yasemin','Damla','Buse',
                      'Ahmet','Mehmet','Emre','Can','Kerem','Mert','Onur','Tolga','Serkan','Hakan'])[1 + (i * 7) % 30] AS ad,
               (ARRAY['Yılmaz','Kaya','Demir','Şahin','Çelik','Yıldız','Yıldırım','Öztürk','Aydın','Özdemir',
                      'Arslan','Doğan','Kılıç','Aslan','Çetin','Kara','Koç','Kurt','Özkan','Şimşek',
                      'Polat','Korkmaz','Erdoğan','Aksoy','Güneş','Tekin','Bulut','Ünal','Keskin','Avcı'])[1 + (i * 13) % 30] AS soyad,
               '0532' || lpad((1000000 + i * 7919 % 9000000)::text, 7, '0') AS telefon
          FROM generate_series(1, 200) i) t;

INSERT INTO musteri (kisi_id, kvkk_onay, kayit_tarihi, sadakat_puani)
SELECT kisi_id, true, current_date - 400 + (random() * 360)::int, (random() * 50)::int
  FROM kisi WHERE telefon LIKE '0532%';

-- ---------- Paket satışları (35 gün önce, 40 müşteri) ----------
INSERT INTO musteri_paket (musteri_id, paket_id, alis_tarihi, kalan_seans)
SELECT m.kisi_id, p.paket_id, current_date - 36, p.seans_sayisi
  FROM (SELECT kisi_id, row_number() OVER (ORDER BY kisi_id) n FROM musteri) m
  JOIN paket p ON p.paket_id = 1 + (m.n / 5) % 5
 WHERE m.n % 5 = 0;

INSERT INTO odeme (musteri_paket_id, tutar, yontem, tarih)
SELECT mp.musteri_paket_id, p.fiyat, 'kart', mp.alis_tarihi + time '12:00'
  FROM musteri_paket mp JOIN paket p USING (paket_id);

-- ---------- Randevular ----------
DO $$
DECLARE
    g_gun    date;
    pl       record;
    t        timestamp;
    son      timestamp;
    hz       record;
    ek_id    int;
    ek_sure  int;
    ek_fiyat numeric;
    mus      int;
    mp       int;
    r_id     int;
    musteriler int[] := ARRAY(SELECT kisi_id FROM musteri ORDER BY kisi_id);
BEGIN
    FOR g_gun IN SELECT generate_series(current_date - 35, current_date + 10, interval '1 day')::date LOOP
        FOR pl IN SELECT * FROM calisma_plani WHERE calisma_plani.gun = extract(isodow FROM g_gun) LOOP
            -- İzinli günü atla
            CONTINUE WHEN EXISTS (SELECT 1 FROM izin i WHERE i.personel_id = pl.personel_id
                                     AND tsrange(i.baslangic, i.bitis) && tsrange(g_gun + pl.baslangic, g_gun + pl.bitis));
            t   := g_gun + pl.baslangic;
            son := g_gun + pl.bitis;
            -- Gelecekteki günler daha seyrek dolu
            LOOP
                t := t + make_interval(mins => 15 * floor(random() * CASE WHEN g_gun > current_date THEN 8 ELSE 2 END)::int);
                SELECT h.* INTO hz FROM hizmet h JOIN personel_hizmet ph USING (hizmet_id)
                 WHERE ph.personel_id = pl.personel_id ORDER BY random() LIMIT 1;
                EXIT WHEN t + make_interval(mins => hz.sure_dk) > son;

                mus := musteriler[1 + floor(random() * cardinality(musteriler))::int];
                mp  := NULL;
                -- Paket hizmetiyse, seansı kalan bir paket sahibine ver
                IF random() < 0.6 THEN
                    SELECT mpk.musteri_paket_id, mpk.musteri_id INTO mp, mus
                      FROM musteri_paket mpk JOIN paket p USING (paket_id)
                     WHERE p.hizmet_id = hz.hizmet_id
                       AND mpk.kalan_seans > (SELECT count(*) FROM randevu r WHERE r.musteri_paket_id = mpk.musteri_paket_id)
                     ORDER BY random() LIMIT 1;
                    IF NOT FOUND THEN
                        mp := NULL;
                        mus := musteriler[1 + floor(random() * cardinality(musteriler))::int];
                    END IF;
                END IF;

                -- %10 ihtimalle ikinci bir hizmet ekle
                ek_id := NULL; ek_sure := 0; ek_fiyat := NULL;
                IF random() < 0.10 THEN
                    SELECT h.hizmet_id, h.sure_dk, h.fiyat INTO ek_id, ek_sure, ek_fiyat FROM hizmet h JOIN personel_hizmet ph USING (hizmet_id)
                     WHERE ph.personel_id = pl.personel_id AND h.hizmet_id <> hz.hizmet_id
                       AND t + make_interval(mins => hz.sure_dk + h.sure_dk) <= son
                     ORDER BY random() LIMIT 1;
                END IF;

                INSERT INTO randevu (musteri_id, personel_id, baslangic, bitis, musteri_paket_id, olusturma)
                VALUES (mus, pl.personel_id, t,
                        t + make_interval(mins => hz.sure_dk + coalesce(ek_sure, 0)), mp,
                        t - make_interval(days => 1 + floor(random() * 10)::int))
                RETURNING randevu_id INTO r_id;
                INSERT INTO randevu_hizmet VALUES (r_id, hz.hizmet_id, CASE WHEN mp IS NULL THEN hz.fiyat ELSE 0 END);
                IF ek_id IS NOT NULL THEN
                    INSERT INTO randevu_hizmet VALUES (r_id, ek_id, ek_fiyat);
                END IF;
                t := t + make_interval(mins => hz.sure_dk + coalesce(ek_sure, 0));
            END LOOP;
        END LOOP;
    END LOOP;
END $$;

-- ---------- Durumlar (tetikleyiciler üzerinden: seans, stok, prim, puan işlenir) ----------
CREATE TEMP TABLE zar AS SELECT randevu_id, baslangic, random() AS z FROM randevu;

UPDATE randevu r SET durum = 'iptal' FROM zar
 WHERE zar.randevu_id = r.randevu_id AND zar.z < 0.07;

UPDATE randevu r SET durum = 'onaylandi' FROM zar
 WHERE zar.randevu_id = r.randevu_id AND r.durum = 'bekliyor'
   AND (zar.baslangic < now() OR zar.z > 0.45);

UPDATE randevu r SET durum = 'gelmedi' FROM zar
 WHERE zar.randevu_id = r.randevu_id AND r.durum = 'onaylandi'
   AND r.bitis < now() AND zar.z BETWEEN 0.07 AND 0.10;

UPDATE randevu SET durum = 'tamamlandi'
 WHERE durum = 'onaylandi' AND bitis < now();

-- Ödemeler (randevu bitişinde)
INSERT INTO odeme (randevu_id, tutar, yontem, tarih)
SELECT r.randevu_id, sum(rh.fiyat),
       (ARRAY['kart', 'kart', 'nakit', 'havale'])[1 + floor(random() * 4)::int], r.bitis
  FROM randevu r JOIN randevu_hizmet rh USING (randevu_id)
 WHERE r.durum = 'tamamlandi'
 GROUP BY r.randevu_id
HAVING sum(rh.fiyat) > 0;

-- Değerlendirmeler (%40)
INSERT INTO degerlendirme (randevu_id, puan, yorum, tarih)
SELECT randevu_id,
       (ARRAY[5, 5, 5, 4, 4, 4, 3, 2, 5, 4])[1 + floor(random() * 10)::int],
       (ARRAY['Çok memnun kaldım', 'Harika', NULL, 'Biraz bekledim', NULL, 'Teşekkürler'])[1 + floor(random() * 6)::int],
       bitis + interval '3 hours'
  FROM randevu WHERE durum = 'tamamlandi' AND random() < 0.4;

-- Stok hareketlerinin tarihini randevu tarihine çek (tetikleyici now() yazdı)
UPDATE stok_hareket sh SET tarih = r.bitis FROM randevu r WHERE r.randevu_id = sh.randevu_id;

-- Gerçekçi stok sayımı: başlangıç stoğu tüketim + kritik seviyenin katı olsun,
-- üç ürün kritik seviyenin altında kalsın
UPDATE urun u SET stok = round(u.kritik_seviye * CASE u.ad
        WHEN 'Kirpik yapıştırıcısı' THEN 0.6
        WHEN 'Lazer jeli' THEN 0.8
        WHEN 'Kalıcı oje' THEN 0.9
        ELSE 2 + (u.urun_id % 4) END);

ANALYZE;
