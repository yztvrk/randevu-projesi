-- ============================================================
--  6. İş kuralı testleri — her kural için olumlu ve olumsuz senaryo.
--  Tümü tek işlem içinde çalışır ve sonunda geri alınır (veri değişmez).
--  Çalıştırma: python testler/kural_testleri.py  (ya da psql ... -f db/06_testler.sql)
-- ============================================================
\set QUIET on
\pset footer off
\o /dev/null
BEGIN;
SET search_path = salon, public;

CREATE TEMP TABLE test_sonuc (no serial, kural text, senaryo text, sonuc text);
-- Rol değiştirilen RLS testleri de sonuç yazabilsin
GRANT ALL ON test_sonuc, test_sonuc_no_seq TO PUBLIC;

-- Sorgu beklenen hata koduyla başarısız olmalı
CREATE FUNCTION pg_temp.hata_bekle(p_kural text, p_senaryo text, p_sorgu text, p_kod text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE p_sorgu;
        INSERT INTO test_sonuc (kural, senaryo, sonuc) VALUES (p_kural, p_senaryo, 'BAŞARISIZ (hata vermedi)');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO test_sonuc (kural, senaryo, sonuc)
        VALUES (p_kural, p_senaryo,
                CASE WHEN SQLSTATE = p_kod THEN 'GEÇTİ — ' || SQLERRM
                     ELSE 'BAŞARISIZ (' || SQLSTATE || ': ' || SQLERRM || ')' END);
    END;
END $$;

-- Koşul doğru olmalı
CREATE FUNCTION pg_temp.dogrula(p_kural text, p_senaryo text, p_kosul boolean, p_ayrinti text DEFAULT '')
RETURNS void LANGUAGE sql AS $$
    INSERT INTO test_sonuc (kural, senaryo, sonuc)
    VALUES (p_kural, p_senaryo, CASE WHEN p_kosul THEN 'GEÇTİ' ELSE 'BAŞARISIZ' END
                                || CASE WHEN p_ayrinti <> '' THEN ' — ' || p_ayrinti ELSE '' END);
$$;

-- Test için sabitler: Selin (kuaför), bir müşteri, gelecek ilk Salı
CREATE TEMP TABLE s AS
SELECT (SELECT kisi_id FROM kisi WHERE telefon = '05300000001') AS selin,
       (SELECT kisi_id FROM kisi WHERE telefon = '05300000003') AS derya,
       (SELECT kisi_id FROM kisi WHERE telefon = '05300000002') AS burak,
       (SELECT min(kisi_id) FROM musteri) AS mus,
       (SELECT min(kisi_id) + 1 FROM musteri) AS mus2,
       (SELECT hizmet_id FROM hizmet WHERE ad = 'Kadın saç kesimi') AS kesim,
       (SELECT hizmet_id FROM hizmet WHERE ad = 'Manikür') AS manikur,
       (current_date + 14 + (9 - extract(isodow FROM current_date + 14)::int) % 7) AS sali;

-- Test günü Selin'in tüm randevularını boşalt (temiz başlangıç)
UPDATE randevu SET durum = 'iptal'
 WHERE personel_id = (SELECT selin FROM s) AND baslangic::date = (SELECT sali FROM s)
   AND durum IN ('bekliyor', 'onaylandi');

-- ---------- Kural (i): çakışma ----------
SELECT pg_temp.dogrula('(i) Çakışma', 'Boş saate randevu alınır',
       randevu_al(mus, selin, sali + time '10:00', ARRAY[kesim]) > 0) FROM s;
SELECT pg_temp.hata_bekle('(i) Çakışma', 'Aynı saate ikinci randevu reddedilir',
       format('SELECT randevu_al(%s, %s, %L, ARRAY[%s])', mus2, selin, sali + time '10:00', kesim), 'SL409') FROM s;
SELECT pg_temp.hata_bekle('(i) Çakışma', 'Kısmen çakışan (10:30) randevu reddedilir',
       format('SELECT randevu_al(%s, %s, %L, ARRAY[%s])', mus2, selin, sali + time '10:30', kesim), 'SL409') FROM s;
SELECT pg_temp.dogrula('(i) Çakışma', 'Bitişe bitişik (10:45) randevu kabul edilir',
       randevu_al(mus2, selin, sali + time '10:45', ARRAY[kesim]) > 0) FROM s;
SELECT pg_temp.hata_bekle('(i) Çakışma', 'Yordamı atlayan doğrudan INSERT de dışlama kısıtına takılır',
       format('INSERT INTO randevu (musteri_id, personel_id, baslangic, bitis) VALUES (%s, %s, %L, %L)',
              mus2, selin, sali + time '10:15', sali + time '10:45'), '23P01') FROM s;
SELECT randevu_iptal(r.randevu_id) FROM randevu r, s
 WHERE r.personel_id = s.selin AND r.baslangic = s.sali + time '10:00' AND r.durum = 'bekliyor';
SELECT pg_temp.dogrula('(i) Çakışma', 'İptal edilen randevunun saati yeniden alınabilir',
       randevu_al(mus2, selin, sali + time '10:00', ARRAY[kesim]) > 0) FROM s;

-- ---------- Kural (ii): çalışma saati ve izin ----------
SELECT pg_temp.hata_bekle('(ii) Çalışma saati', 'Mesai başlamadan (08:00) randevu reddedilir',
       format('SELECT randevu_al(%s, %s, %L, ARRAY[%s])', mus, selin, sali + time '08:00', kesim), 'SL409') FROM s;
SELECT pg_temp.hata_bekle('(ii) Çalışma saati', 'Mesai bitişini aşan (18:30, 45 dk) randevu reddedilir',
       format('SELECT randevu_al(%s, %s, %L, ARRAY[%s])', mus, selin, sali + time '18:30', kesim), 'SL409') FROM s;
SELECT pg_temp.hata_bekle('(ii) Çalışma saati', 'Personelin çalışmadığı güne (Pazar) randevu reddedilir',
       format('SELECT randevu_al(%s, %s, %L, ARRAY[%s])', mus, selin, sali + 5 + time '11:00', kesim), 'SL409') FROM s;
SELECT pg_temp.dogrula('(ii) Çalışma saati', 'Mesainin son dilimine (18:15, 45 dk) randevu kabul edilir',
       randevu_al(mus, selin, sali + time '18:15', ARRAY[kesim]) > 0) FROM s;
INSERT INTO izin (personel_id, baslangic, bitis, aciklama)
SELECT selin, sali + time '14:00', sali + time '16:00', 'Test izni' FROM s;
SELECT pg_temp.hata_bekle('(ii) İzin', 'İzin aralığına randevu reddedilir',
       format('SELECT randevu_al(%s, %s, %L, ARRAY[%s])', mus, selin, sali + time '15:00', kesim), 'SL409') FROM s;
SELECT pg_temp.dogrula('(ii) İzin', 'Boş saatler listesi izin saatlerini içermez',
       NOT EXISTS (SELECT 1 FROM bos_saatler(selin, sali, 45) b WHERE b.saat >= '13:30' AND b.saat < '16:00')
       AND EXISTS (SELECT 1 FROM bos_saatler(selin, sali, 45) b WHERE b.saat = '16:00')) FROM s;

-- ---------- Kural (iii): personel–hizmet ----------
SELECT pg_temp.hata_bekle('(iii) Yapabilir', 'Kuaföre manikür randevusu reddedilir',
       format('SELECT randevu_al(%s, %s, %L, ARRAY[%s])', mus, selin, sali + time '12:00', manikur), 'SL409') FROM s;
SELECT pg_temp.dogrula('(iii) Yapabilir', 'Manikürcüye manikür randevusu kabul edilir',
       randevu_al(mus, derya, sali + time '12:00', ARRAY[manikur]) > 0) FROM s;

-- ---------- Kural (iv): paket seansı ----------
CREATE TEMP TABLE pk AS
SELECT paket_sat(s.mus, p.paket_id, 'kart') AS mp, p.hizmet_id, p.seans_sayisi
  FROM s, paket p WHERE p.ad = 'Hydrafacial 4 seans';
SELECT pg_temp.dogrula('(iv) Paket', 'Paket satışı kalan seansı ve ödemeyi oluşturur',
       (SELECT kalan_seans FROM musteri_paket WHERE musteri_paket_id = pk.mp) = 4
       AND EXISTS (SELECT 1 FROM odeme WHERE musteri_paket_id = pk.mp AND tutar = 6000)) FROM pk;
UPDATE musteri_paket SET kalan_seans = 1 WHERE musteri_paket_id = (SELECT mp FROM pk);
CREATE TEMP TABLE pr AS
SELECT randevu_al(s.mus, (SELECT kisi_id FROM kisi WHERE telefon = '05300000004'),
                  s.sali + time '10:00', ARRAY[pk.hizmet_id], pk.mp) AS id FROM s, pk;
SELECT pg_temp.dogrula('(iv) Paket', 'Seansı kalan paketle randevu alınır (hizmet ücreti 0)',
       (SELECT fiyat FROM randevu_hizmet WHERE randevu_id = pr.id) = 0) FROM pr;
SELECT pg_temp.hata_bekle('(iv) Paket', 'Tek seans zaten ayrılmışken ikinci paketli randevu reddedilir',
       format('SELECT randevu_al(%s, %s, %L, ARRAY[%s], %s)', s.mus,
              (SELECT kisi_id FROM kisi WHERE telefon = '05300000004'), s.sali + time '13:00', pk.hizmet_id, pk.mp),
       'SL409') FROM s, pk;
SELECT pg_temp.hata_bekle('(iv) Paket', 'Başka müşterinin paketi kullanılamaz',
       format('SELECT randevu_al(%s, %s, %L, ARRAY[%s], %s)', s.mus2,
              (SELECT kisi_id FROM kisi WHERE telefon = '05300000004'), s.sali + time '13:00', pk.hizmet_id, pk.mp),
       'SL409') FROM s, pk;
SELECT pg_temp.hata_bekle('(iv) Paket', 'Kalan seans sıfırın altına düşürülemez (CHECK)',
       format('UPDATE musteri_paket SET kalan_seans = -1 WHERE musteri_paket_id = %s', mp), '23514') FROM pk;

-- ---------- Kural (v) ve tamamlanma tetikleyicisi ----------
-- Geçmişte iptal edilmiş bir randevunun boşalan saatine, salonda kayda geçirilen bir randevu girilir
CREATE TEMP TABLE gecmis AS
SELECT r.personel_id, r.baslangic, r.bitis, rh.hizmet_id
  FROM randevu r JOIN randevu_hizmet rh USING (randevu_id)
  JOIN hizmet_urun hu USING (hizmet_id)
 WHERE r.durum = 'iptal' AND r.bitis < now() - interval '1 day'
   AND (SELECT count(*) FROM randevu_hizmet x WHERE x.randevu_id = r.randevu_id) = 1
   AND NOT EXISTS (SELECT 1 FROM randevu o WHERE o.personel_id = r.personel_id
                     AND o.durum IN ('bekliyor', 'onaylandi', 'tamamlandi')
                     AND tsrange(o.baslangic, o.bitis) && tsrange(r.baslangic, r.bitis))
 LIMIT 1;
CREATE TEMP TABLE once AS
SELECT (SELECT sum(u.stok) FROM urun u JOIN hizmet_urun hu USING (urun_id) WHERE hu.hizmet_id = g.hizmet_id) AS stok,
       (SELECT sadakat_puani FROM musteri WHERE kisi_id = (SELECT mus FROM s)) AS puan,
       (SELECT count(*) FROM prim) AS prim_sayisi
  FROM gecmis g;
WITH r AS (
    INSERT INTO randevu (musteri_id, personel_id, baslangic, bitis)
    SELECT (SELECT mus FROM s), personel_id, baslangic, bitis FROM gecmis RETURNING randevu_id
)
INSERT INTO randevu_hizmet SELECT r.randevu_id, h.hizmet_id, h.fiyat FROM r, gecmis g JOIN hizmet h USING (hizmet_id);
CREATE TEMP TABLE tr AS
SELECT max(randevu_id) AS id FROM randevu WHERE musteri_id = (SELECT mus FROM s);

SELECT pg_temp.hata_bekle('(v) Durum', 'Bekleyen randevu doğrudan "tamamlandı" yapılamaz',
       format('SELECT randevu_durum(%s, ''tamamlandi'')', id), 'SL409') FROM tr;
SELECT randevu_durum(id, 'onaylandi'), randevu_durum(id, 'tamamlandi') FROM tr;
SELECT pg_temp.dogrula('Tamamlanma', 'Kullanılan ürün stoktan düşer',
       (SELECT sum(u.stok) FROM urun u JOIN hizmet_urun hu USING (urun_id) WHERE hu.hizmet_id = g.hizmet_id) < o.stok,
       'önce ' || o.stok || ', sonra ' ||
       (SELECT sum(u.stok) FROM urun u JOIN hizmet_urun hu USING (urun_id) WHERE hu.hizmet_id = g.hizmet_id)) FROM gecmis g, once o;
SELECT pg_temp.dogrula('Tamamlanma', 'Personel primi yazılır',
       EXISTS (SELECT 1 FROM prim WHERE randevu_id = tr.id AND tutar > 0)) FROM tr;
SELECT pg_temp.dogrula('Tamamlanma', 'Müşteriye sadakat puanı eklenir',
       (SELECT sadakat_puani FROM musteri WHERE kisi_id = (SELECT mus FROM s)) > o.puan) FROM once o;
SELECT pg_temp.dogrula('Tamamlanma', 'Ödeme kalan tutar kadar alınır', odeme_al(id, 'nakit') > 0) FROM tr;
SELECT pg_temp.hata_bekle('Tamamlanma', 'Aynı randevuya ikinci ödeme alınamaz',
       format('SELECT odeme_al(%s, ''kart'')', id), 'SL409') FROM tr;
SELECT pg_temp.hata_bekle('(v) Durum', 'Tamamlanan randevu iptal edilemez',
       format('SELECT randevu_durum(%s, ''iptal'')', id), 'SL409') FROM tr;
SELECT pg_temp.hata_bekle('(v) Durum', 'İptal edilen randevu tamamlanamaz',
       format('SELECT randevu_durum(%s, ''tamamlandi'')',
              (SELECT min(randevu_id) FROM randevu WHERE durum = 'iptal')), 'SL409');
SELECT pg_temp.hata_bekle('(v) Durum', 'Saati gelmemiş randevu "gelmedi" yapılamaz',
       format('SELECT randevu_durum(%s, ''gelmedi'')',
              (SELECT min(randevu_id) FROM randevu WHERE durum = 'onaylandi' AND baslangic > now())), 'SL409');

-- Stok yetersizse tamamlanma reddedilir (aynı yöntemle ikinci bir geçmiş kayıt)
CREATE TEMP TABLE gecmis2 AS
SELECT r.personel_id, r.baslangic, r.bitis, rh.hizmet_id
  FROM randevu r JOIN randevu_hizmet rh USING (randevu_id)
  JOIN hizmet_urun hu USING (hizmet_id)
 WHERE r.durum = 'iptal' AND r.bitis < now() - interval '1 day'
   AND (SELECT count(*) FROM randevu_hizmet x WHERE x.randevu_id = r.randevu_id) = 1
   AND NOT EXISTS (SELECT 1 FROM randevu o WHERE o.personel_id = r.personel_id
                     AND o.durum IN ('bekliyor', 'onaylandi', 'tamamlandi')
                     AND tsrange(o.baslangic, o.bitis) && tsrange(r.baslangic, r.bitis))
 LIMIT 1;
WITH r AS (
    INSERT INTO randevu (musteri_id, personel_id, baslangic, bitis, durum)
    SELECT (SELECT mus2 FROM s), personel_id, baslangic, bitis, 'bekliyor' FROM gecmis2 RETURNING randevu_id
)
INSERT INTO randevu_hizmet SELECT r.randevu_id, h.hizmet_id, h.fiyat FROM r, gecmis2 g JOIN hizmet h USING (hizmet_id);
CREATE TEMP TABLE tr2 AS SELECT max(randevu_id) AS id FROM randevu WHERE musteri_id = (SELECT mus2 FROM s);
SELECT randevu_durum(id, 'onaylandi') FROM tr2;
UPDATE urun SET stok = 0
 WHERE urun_id IN (SELECT urun_id FROM hizmet_urun WHERE hizmet_id = (SELECT hizmet_id FROM gecmis2));
SELECT pg_temp.hata_bekle('Tamamlanma', 'Stok yetersizse tamamlanma reddedilir',
       format('SELECT randevu_durum(%s, ''tamamlandi'')', id), 'SL409') FROM tr2;

-- ---------- Değerlendirme ----------
INSERT INTO degerlendirme (randevu_id, puan) SELECT id, 5 FROM tr;
SELECT pg_temp.dogrula('Değerlendirme', 'Tamamlanan randevu değerlendirilir',
       EXISTS (SELECT 1 FROM degerlendirme WHERE randevu_id = tr.id)) FROM tr;
SELECT pg_temp.hata_bekle('Değerlendirme', 'Tamamlanmamış randevu değerlendirilemez',
       format('INSERT INTO degerlendirme (randevu_id, puan) VALUES (%s, 4)',
              (SELECT min(randevu_id) FROM randevu WHERE durum = 'bekliyor')), 'SL409');
SELECT pg_temp.hata_bekle('Değerlendirme', 'Puan 1–5 dışında olamaz (CHECK)',
       format('UPDATE degerlendirme SET puan = 6 WHERE randevu_id = %s', id), '23514') FROM tr;

-- ---------- Veri bütünlüğü ----------
SELECT pg_temp.hata_bekle('Bütünlük', 'Hatalı telefon numarası reddedilir (CHECK)',
       $q$INSERT INTO kisi (ad, soyad, telefon) VALUES ('Test', 'Kişi', '12345')$q$, '23514');
SELECT pg_temp.hata_bekle('Bütünlük', 'Aynı telefonla ikinci kişi eklenemez (UNIQUE)',
       $q$INSERT INTO kisi (ad, soyad, telefon) VALUES ('Test', 'Kişi', '05300000001')$q$, '23505');
SELECT pg_temp.hata_bekle('Bütünlük', 'Olmayan müşteriye randevu verilemez',
       format('SELECT randevu_al(999999, %s, %L, ARRAY[%s])', selin, sali + time '16:00', kesim), 'SL404') FROM s;
SELECT pg_temp.hata_bekle('Bütünlük', 'Geçmiş saate randevu alınamaz',
       format('SELECT randevu_al(%s, %s, %L, ARRAY[%s])', mus, selin, now()::date - 1 + time '10:00', kesim), 'SL400') FROM s;
SELECT pg_temp.hata_bekle('KVKK', 'Onay vermeyen müşteri kaydedilmez',
       $q$SELECT musteri_bul_veya_ekle('Test', 'Kişi', '05559998877', NULL, false)$q$, 'SL400');

-- ---------- Personel tanımlama ve örtüşen özelleştirme ----------
CREATE TEMP TABLE yp AS
SELECT personel_ekle('Test', 'Uzman', '05550001122', NULL, 'Kuaför', 0.12, ARRAY[(SELECT kesim FROM s)]) AS id;
SELECT pg_temp.dogrula('Personel', 'Yeni personel eklenir, varsayılan planı ve hizmetleri yazılır',
       (SELECT count(*) FROM calisma_plani WHERE personel_id = yp.id) = 6
       AND (SELECT count(*) FROM personel_hizmet WHERE personel_id = yp.id) = 1) FROM yp;
SELECT pg_temp.hata_bekle('Personel', 'Aynı telefonla ikinci personel eklenemez',
       $q$SELECT personel_ekle('Test', 'Uzman', '05550001122', NULL, 'Kuaför', 0.1, '{}')$q$, 'SL409');
CREATE TEMP TABLE ort AS
SELECT personel_ekle('-', '-', (SELECT telefon FROM kisi WHERE kisi_id = (SELECT mus FROM s)), NULL, 'Stajyer', 0.05, '{}') AS id;
SELECT pg_temp.dogrula('EER', 'Örtüşen özelleştirme: müşteri aynı kişi kaydıyla personel de olur',
       ort.id = (SELECT mus FROM s) AND EXISTS (SELECT 1 FROM musteri WHERE kisi_id = ort.id)
                                   AND EXISTS (SELECT 1 FROM personel WHERE kisi_id = ort.id)) FROM ort;
SELECT pg_temp.hata_bekle('Personel', 'Prim oranı %50 üstü olamaz',
       $q$SELECT personel_ekle('Test', 'Prim', '05550003344', NULL, 'Kuaför', 0.9, '{}')$q$, '23514');

-- ---------- Satır düzeyi güvenlik ----------
SELECT set_config('salon.kisi_id', (SELECT mus::text FROM s), true);
SET LOCAL ROLE salon_musteri;
SELECT pg_temp.dogrula('RLS', 'Müşteri yalnızca kendi randevularını görür',
       (SELECT count(DISTINCT musteri_id) FROM v_randevu_detay) = 1
       AND (SELECT min(musteri_id) FROM randevu) = oturum_kisi(),
       (SELECT count(*) FROM randevu) || ' randevu görüldü');
SELECT pg_temp.dogrula('RLS', 'Müşteri başka müşterinin telefonunu göremez',
       NOT EXISTS (SELECT 1 FROM kisi WHERE kisi_id <> oturum_kisi()
                     AND kisi_id NOT IN (SELECT kisi_id FROM personel)));
SELECT pg_temp.hata_bekle('RLS', 'Müşteri ödeme tablosunu okuyamaz', 'SELECT * FROM odeme', '42501');
RESET ROLE;

SELECT set_config('salon.kisi_id', (SELECT burak::text FROM s), true);
SET LOCAL ROLE salon_personel;
SELECT pg_temp.dogrula('RLS', 'Personel yalnızca kendi primini görür',
       (SELECT count(DISTINCT personel_id) FROM prim) = 1);
RESET ROLE;

-- ---------- Sonuç ----------
\o
SELECT no AS "#", kural AS "Kural", senaryo AS "Senaryo", sonuc AS "Sonuç" FROM test_sonuc ORDER BY no;
SELECT count(*) FILTER (WHERE sonuc LIKE 'GEÇTİ%') || ' / ' || count(*) || ' test geçti' AS "Özet" FROM test_sonuc;

ROLLBACK;
