-- ============================================================
--  3. Görünümler: türetilmiş nitelikler ve raporlar
--  security_invoker: görünüm, sorgulayan rolün yetkileri ve satır politikalarıyla çalışır
-- ============================================================
SET search_path = salon, public;

-- Türetilmiş nitelik: yaş
CREATE VIEW v_musteri WITH (security_invoker = true) AS
SELECT k.kisi_id, k.ad, k.soyad, k.telefon, k.eposta, k.dogum_tarihi,
       extract(year FROM age(k.dogum_tarihi))::int AS yas,
       m.sadakat_puani, m.kvkk_onay, m.kayit_tarihi
  FROM kisi k JOIN musteri m USING (kisi_id);

-- Randevu ayrıntısı (süre türetilir, hizmetler tek satırda birleştirilir)
CREATE VIEW v_randevu_detay WITH (security_invoker = true) AS
SELECT r.randevu_id, r.baslangic, r.bitis,
       r.baslangic::date AS tarih,
       (extract(epoch FROM r.bitis - r.baslangic) / 60)::int AS sure_dk,
       r.durum, r.musteri_id,
       mk.ad || ' ' || mk.soyad AS musteri, mk.telefon,
       r.personel_id, pk.ad || ' ' || pk.soyad AS personel,
       string_agg(h.ad, ', ' ORDER BY h.ad) AS hizmetler,
       sum(rh.fiyat) AS tutar,
       r.musteri_paket_id IS NOT NULL AS paketli
  FROM randevu r
  JOIN kisi mk ON mk.kisi_id = r.musteri_id
  JOIN kisi pk ON pk.kisi_id = r.personel_id
  JOIN randevu_hizmet rh USING (randevu_id)
  JOIN hizmet h USING (hizmet_id)
 GROUP BY r.randevu_id, mk.kisi_id, pk.kisi_id;

CREATE VIEW v_gunluk_randevu WITH (security_invoker = true) AS
SELECT * FROM v_randevu_detay
 WHERE tarih = current_date
 ORDER BY baslangic;

-- Aylık gelir ve önceki aya göre değişim (pencere fonksiyonu LAG)
CREATE VIEW v_aylik_gelir WITH (security_invoker = true) AS
WITH aylik AS (
    SELECT date_trunc('month', tarih)::date AS ay,
           sum(tutar) AS gelir,
           count(*) FILTER (WHERE randevu_id IS NOT NULL) AS randevu_odemesi,
           count(*) FILTER (WHERE musteri_paket_id IS NOT NULL) AS paket_satisi
      FROM odeme GROUP BY 1
)
SELECT ay, gelir, randevu_odemesi, paket_satisi,
       round(100.0 * (gelir - lag(gelir) OVER w) / nullif(lag(gelir) OVER w, 0), 1) AS degisim_yuzde
  FROM aylik
WINDOW w AS (ORDER BY ay)
 ORDER BY ay;

-- Personel primi ve performansı (aylık)
CREATE VIEW v_personel_prim WITH (security_invoker = true) AS
SELECT date_trunc('month', pr.tarih)::date AS ay,
       p.kisi_id AS personel_id, k.ad || ' ' || k.soyad AS personel,
       count(*) AS tamamlanan, sum(pr.tutar) AS prim,
       round(avg(d.puan), 2) AS ortalama_puan,
       rank() OVER (PARTITION BY date_trunc('month', pr.tarih)::date ORDER BY sum(pr.tutar) DESC) AS sira
  FROM prim pr
  JOIN personel p ON p.kisi_id = pr.personel_id
  JOIN kisi k ON k.kisi_id = p.kisi_id
  LEFT JOIN degerlendirme d ON d.randevu_id = pr.randevu_id
 GROUP BY date_trunc('month', pr.tarih)::date, p.kisi_id, k.kisi_id;

-- Kritik stok uyarısı ve son 30 günlük tüketime göre kaç gün yeteceği
CREATE VIEW v_kritik_stok WITH (security_invoker = true) AS
SELECT u.urun_id, u.ad, u.birim, u.stok, u.kritik_seviye,
       coalesce(-sum(sh.miktar) FILTER (WHERE sh.miktar < 0), 0) AS son30_tuketim,
       CASE WHEN coalesce(sum(sh.miktar) FILTER (WHERE sh.miktar < 0), 0) = 0 THEN NULL
            ELSE floor(u.stok / (-sum(sh.miktar) FILTER (WHERE sh.miktar < 0) / 30.0))::int
       END AS kac_gun_yeter
  FROM urun u
  LEFT JOIN stok_hareket sh ON sh.urun_id = u.urun_id AND sh.tarih > now() - interval '30 days'
 GROUP BY u.urun_id
HAVING u.stok <= u.kritik_seviye
 ORDER BY u.stok / nullif(u.kritik_seviye, 0);

-- En çok tercih edilen hizmetler (genel ve kategori içi sıra)
CREATE VIEW v_populer_hizmet WITH (security_invoker = true) AS
SELECT h.hizmet_id, h.ad, k.ad AS kategori,
       count(r.randevu_id) AS randevu_sayisi,
       coalesce(sum(rh.fiyat), 0) AS ciro,
       rank() OVER (ORDER BY count(r.randevu_id) DESC) AS genel_sira,
       rank() OVER (PARTITION BY k.kategori_id ORDER BY count(r.randevu_id) DESC) AS kategori_sira
  FROM hizmet h
  JOIN kategori k USING (kategori_id)
  LEFT JOIN randevu_hizmet rh ON rh.hizmet_id = h.hizmet_id
  LEFT JOIN randevu r ON r.randevu_id = rh.randevu_id AND r.durum = 'tamamlandi'
 GROUP BY h.hizmet_id, k.kategori_id;

-- Müşteri paketleri ve kalan seanslar
CREATE VIEW v_musteri_paket WITH (security_invoker = true) AS
SELECT mp.musteri_paket_id, mp.musteri_id, k.ad || ' ' || k.soyad AS musteri,
       p.ad AS paket, h.ad AS hizmet, p.seans_sayisi, mp.kalan_seans, mp.alis_tarihi
  FROM musteri_paket mp
  JOIN paket p USING (paket_id)
  JOIN hizmet h USING (hizmet_id)
  JOIN kisi k ON k.kisi_id = mp.musteri_id;
