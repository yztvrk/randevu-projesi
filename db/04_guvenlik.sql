-- ============================================================
--  4. Güvenlik: roller ve satır düzeyi güvenlik (RLS), KVKK
--  Oturumdaki kişi: SET salon.kisi_id = '<id>'
-- ============================================================
SET search_path = salon, public;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'salon_yonetici') THEN CREATE ROLE salon_yonetici; END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'salon_personel') THEN CREATE ROLE salon_personel; END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'salon_musteri')  THEN CREATE ROLE salon_musteri;  END IF;
END $$;

CREATE FUNCTION oturum_kisi() RETURNS int LANGUAGE sql STABLE AS
$$ SELECT nullif(current_setting('salon.kisi_id', true), '')::int $$;

GRANT USAGE ON SCHEMA salon TO salon_yonetici, salon_personel, salon_musteri;

-- Yönetici: her şey
GRANT ALL ON ALL TABLES IN SCHEMA salon TO salon_yonetici;
GRANT ALL ON ALL SEQUENCES IN SCHEMA salon TO salon_yonetici;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA salon TO salon_yonetici;

-- Personel: katalog + kendi randevuları; durum güncelleyebilir
GRANT SELECT ON kisi, personel, hizmet, kategori, personel_hizmet, calisma_plani, izin,
               randevu, randevu_hizmet, urun, degerlendirme, prim,
               v_randevu_detay, v_gunluk_randevu, v_kritik_stok TO salon_personel;
GRANT UPDATE (durum) ON randevu TO salon_personel;

-- Müşteri: katalog + yalnızca kendi kayıtları
GRANT SELECT ON kisi, personel, hizmet, kategori, personel_hizmet, calisma_plani, izin, paket,
               randevu, randevu_hizmet, musteri_paket, degerlendirme,
               v_randevu_detay, v_musteri_paket TO salon_musteri;
GRANT INSERT ON degerlendirme TO salon_musteri;
GRANT EXECUTE ON FUNCTION bos_saatler(int, date, int), oturum_kisi() TO salon_musteri, salon_personel;

-- ---------- Satır düzeyi güvenlik ----------
ALTER TABLE randevu ENABLE ROW LEVEL SECURITY;
ALTER TABLE kisi ENABLE ROW LEVEL SECURITY;
ALTER TABLE musteri_paket ENABLE ROW LEVEL SECURITY;
ALTER TABLE degerlendirme ENABLE ROW LEVEL SECURITY;
ALTER TABLE prim ENABLE ROW LEVEL SECURITY;

CREATE POLICY yonetici_hepsi ON randevu       TO salon_yonetici USING (true);
CREATE POLICY yonetici_hepsi ON kisi          TO salon_yonetici USING (true);
CREATE POLICY yonetici_hepsi ON musteri_paket TO salon_yonetici USING (true);
CREATE POLICY yonetici_hepsi ON degerlendirme TO salon_yonetici USING (true);
CREATE POLICY yonetici_hepsi ON prim          TO salon_yonetici USING (true);

-- Müşteri yalnızca kendi randevusunu, paketini, değerlendirmesini görür
CREATE POLICY musteri_kendi ON randevu TO salon_musteri USING (musteri_id = oturum_kisi());
CREATE POLICY musteri_kendi ON musteri_paket TO salon_musteri USING (musteri_id = oturum_kisi());
CREATE POLICY musteri_kendi ON degerlendirme TO salon_musteri
    USING (randevu_id IN (SELECT randevu_id FROM randevu WHERE musteri_id = oturum_kisi()))
    WITH CHECK (randevu_id IN (SELECT randevu_id FROM randevu WHERE musteri_id = oturum_kisi()));

-- KVKK: müşteri, kendi kaydını ve personelin adını görebilir; başka müşteriyi göremez
CREATE POLICY musteri_kisi ON kisi TO salon_musteri
    USING (kisi_id = oturum_kisi() OR kisi_id IN (SELECT kisi_id FROM personel));

-- Personel kendi randevularını ve o randevulardaki müşterileri görür; yalnızca kendi primini
CREATE POLICY personel_kendi ON randevu TO salon_personel USING (personel_id = oturum_kisi());
CREATE POLICY personel_kisi ON kisi TO salon_personel
    USING (kisi_id = oturum_kisi()
           OR kisi_id IN (SELECT kisi_id FROM personel)
           OR kisi_id IN (SELECT musteri_id FROM randevu WHERE personel_id = oturum_kisi()));
CREATE POLICY personel_kendi ON prim TO salon_personel USING (personel_id = oturum_kisi());
CREATE POLICY personel_kendi ON degerlendirme TO salon_personel
    USING (randevu_id IN (SELECT randevu_id FROM randevu WHERE personel_id = oturum_kisi()));

-- Tamamlanma tetikleyicisi stok/prim/puan tablolarına yazar; personelin yetkisi olmadığı için
-- bu fonksiyon sahibinin yetkisiyle çalışır
ALTER FUNCTION trg_randevu_tamamlandi() SECURITY DEFINER SET search_path = salon, public;
