-- Yeni personel tanımlama (Veri Haberleşmesi önerisi: "yönetici personel tanımlar").
-- Örtüşen özelleştirme: aynı telefonla kayıtlı bir müşteri varsa yeni KİŞİ açılmaz,
-- mevcut kişi aynı zamanda PERSONEL alt sınıfına eklenir.
SET search_path = salon, public;

CREATE OR REPLACE FUNCTION personel_ekle(
    p_ad text, p_soyad text, p_telefon text, p_eposta text,
    p_uzmanlik text, p_prim numeric, p_hizmetler int[])
RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    v_kisi int;
BEGIN
    IF coalesce(btrim(p_uzmanlik), '') = '' THEN
        RAISE EXCEPTION 'Uzmanlık alanı boş olamaz.' USING ERRCODE = 'SL400';
    END IF;
    SELECT kisi_id INTO v_kisi FROM kisi WHERE telefon = p_telefon;
    IF v_kisi IS NULL THEN
        INSERT INTO kisi (ad, soyad, telefon, eposta)
        VALUES (btrim(p_ad), btrim(p_soyad), p_telefon, nullif(btrim(p_eposta), ''))
        RETURNING kisi_id INTO v_kisi;
    ELSIF EXISTS (SELECT 1 FROM personel WHERE kisi_id = v_kisi) THEN
        RAISE EXCEPTION 'Bu telefonla kayıtlı bir personel zaten var.' USING ERRCODE = 'SL409';
    END IF;

    INSERT INTO personel (kisi_id, uzmanlik, prim_orani) VALUES (v_kisi, btrim(p_uzmanlik), p_prim);

    -- Yapabilir (M:N): yalnızca var olan ve aktif hizmetler
    INSERT INTO personel_hizmet (personel_id, hizmet_id)
    SELECT v_kisi, h.hizmet_id FROM hizmet h WHERE h.hizmet_id = ANY (coalesce(p_hizmetler, '{}')) AND h.aktif;

    -- Varsayılan çalışma planı: Pazartesi–Cumartesi 09:00–19:00 (yönetim panelinden değiştirilebilir)
    INSERT INTO calisma_plani (personel_id, gun, baslangic, bitis)
    SELECT v_kisi, g, '09:00', '19:00' FROM generate_series(1, 6) g;
    RETURN v_kisi;
END $$;
