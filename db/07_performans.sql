-- ============================================================
--  7. İndeks etkisi: aynı sorgular indeksli ve indekssiz çalıştırılır.
--  İndeksler işlem içinde silinip sonunda geri alınır (veri ve şema değişmez).
-- ============================================================
\pset footer off
SET search_path = salon, public;

\echo '=== 1) Günlük randevu listesi — İNDEKSLİ ==='
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT * FROM randevu WHERE baslangic >= current_date AND baslangic < current_date + 1;

\echo '=== 2) Personelin o günkü dolu saatleri (dışlama kısıtının GiST indeksi) — İNDEKSLİ ==='
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT * FROM randevu
 WHERE personel_id = 1 AND tsrange(baslangic, bitis) && tsrange(current_date + time '09:00', current_date + time '19:00')
   AND durum IN ('bekliyor', 'onaylandi', 'tamamlandi');

\echo '=== 3) Müşterinin randevuları — İNDEKSLİ ==='
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT * FROM randevu WHERE musteri_id = 50;

BEGIN;
DROP INDEX randevu_baslangic_ix;
DROP INDEX randevu_musteri_ix;
ALTER TABLE randevu DROP CONSTRAINT randevu_cakisma;

\echo '=== 1) Günlük randevu listesi — İNDEKSSİZ ==='
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT * FROM randevu WHERE baslangic >= current_date AND baslangic < current_date + 1;

\echo '=== 2) Personelin o günkü dolu saatleri — İNDEKSSİZ ==='
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT * FROM randevu
 WHERE personel_id = 1 AND tsrange(baslangic, bitis) && tsrange(current_date + time '09:00', current_date + time '19:00')
   AND durum IN ('bekliyor', 'onaylandi', 'tamamlandi');

\echo '=== 3) Müşterinin randevuları — İNDEKSSİZ ==='
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT * FROM randevu WHERE musteri_id = 50;
ROLLBACK;
