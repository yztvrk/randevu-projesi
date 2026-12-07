-- ============================================================
--  2. İş kuralları: tetikleyiciler ve saklı yordamlar
--  Hata kodları (SQLSTATE): SL400 hatalı istek, SL404 bulunamadı, SL409 kurala aykırı/çakışma
-- ============================================================
SET search_path = salon, public;

-- ------------------------------------------------------------
-- Kural (ii): randevu çalışma saatleri içinde ve izin dışında olmalı
-- ------------------------------------------------------------
CREATE FUNCTION trg_randevu_zaman_kontrol() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    plan calisma_plani%ROWTYPE;
BEGIN
    IF NEW.durum NOT IN ('bekliyor', 'onaylandi') THEN
        RETURN NEW;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM personel WHERE kisi_id = NEW.personel_id AND aktif) THEN
        RAISE EXCEPTION 'Seçilen personel şu an çalışmıyor.' USING ERRCODE = 'SL409';
    END IF;

    SELECT * INTO plan FROM calisma_plani
     WHERE personel_id = NEW.personel_id AND gun = extract(isodow FROM NEW.baslangic);
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Personel bu gün çalışmıyor.' USING ERRCODE = 'SL409';
    END IF;
    IF NEW.baslangic::time < plan.baslangic OR NEW.bitis::time > plan.bitis THEN
        RAISE EXCEPTION 'Randevu çalışma saatleri (% – %) dışında.',
              to_char(plan.baslangic, 'HH24:MI'), to_char(plan.bitis, 'HH24:MI')
              USING ERRCODE = 'SL409';
    END IF;

    IF EXISTS (SELECT 1 FROM izin
                WHERE personel_id = NEW.personel_id
                  AND tsrange(baslangic, bitis) && tsrange(NEW.baslangic, NEW.bitis)) THEN
        RAISE EXCEPTION 'Personel bu saatlerde izinli.' USING ERRCODE = 'SL409';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER randevu_zaman_kontrol
BEFORE INSERT OR UPDATE OF baslangic, bitis, personel_id ON randevu
FOR EACH ROW EXECUTE FUNCTION trg_randevu_zaman_kontrol();

-- ------------------------------------------------------------
-- Kural (iii): personel yalnızca "yapabilir" olduğu hizmete seçilebilir
-- ------------------------------------------------------------
CREATE FUNCTION trg_randevu_hizmet_kontrol() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    p int;
BEGIN
    SELECT personel_id INTO p FROM randevu WHERE randevu_id = NEW.randevu_id;
    IF NOT EXISTS (SELECT 1 FROM personel_hizmet
                    WHERE personel_id = p AND hizmet_id = NEW.hizmet_id) THEN
        RAISE EXCEPTION 'Seçilen personel "%" hizmetini vermiyor.',
              (SELECT ad FROM hizmet WHERE hizmet_id = NEW.hizmet_id)
              USING ERRCODE = 'SL409';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER randevu_hizmet_kontrol
BEFORE INSERT OR UPDATE ON randevu_hizmet
FOR EACH ROW EXECUTE FUNCTION trg_randevu_hizmet_kontrol();

-- ------------------------------------------------------------
-- Kural (v): durum geçişleri (Bekliyor → Onaylandı → Tamamlandı / Gelmedi; İptal)
-- ------------------------------------------------------------
CREATE FUNCTION trg_randevu_durum_gecis() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.durum = NEW.durum THEN
        RETURN NEW;
    END IF;
    IF NOT ((OLD.durum = 'bekliyor'  AND NEW.durum IN ('onaylandi', 'iptal')) OR
            (OLD.durum = 'onaylandi' AND NEW.durum IN ('tamamlandi', 'iptal', 'gelmedi'))) THEN
        RAISE EXCEPTION '"%" durumundaki randevu "%" yapılamaz.', OLD.durum, NEW.durum
              USING ERRCODE = 'SL409';
    END IF;
    IF NEW.durum IN ('tamamlandi', 'gelmedi') AND NEW.baslangic > now() THEN
        RAISE EXCEPTION 'Saati gelmemiş randevu "%" olarak işaretlenemez.', NEW.durum
              USING ERRCODE = 'SL409';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER randevu_durum_gecis
BEFORE UPDATE OF durum ON randevu
FOR EACH ROW EXECUTE FUNCTION trg_randevu_durum_gecis();

-- Kapanmış randevunun saati/personeli değiştirilemez
CREATE FUNCTION trg_randevu_kapali_degismez() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.durum IN ('tamamlandi', 'iptal', 'gelmedi') THEN
        RAISE EXCEPTION 'Kapanmış randevu değiştirilemez.' USING ERRCODE = 'SL409';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER randevu_kapali_degismez
BEFORE UPDATE OF baslangic, bitis, personel_id, musteri_id ON randevu
FOR EACH ROW EXECUTE FUNCTION trg_randevu_kapali_degismez();

-- ------------------------------------------------------------
-- Tamamlandı: seans düş (iv), stok düş, prim yaz, sadakat puanı ekle
-- ------------------------------------------------------------
CREATE FUNCTION trg_randevu_tamamlandi() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    eksik  record;
    deger  numeric(10,2);
BEGIN
    -- Stok yeterli mi? (CHECK stok >= 0 zaten engeller; burada anlaşılır mesaj veriyoruz)
    SELECT u.ad, u.stok, sum(hu.miktar) AS gereken INTO eksik
      FROM randevu_hizmet rh
      JOIN hizmet_urun hu USING (hizmet_id)
      JOIN urun u USING (urun_id)
     WHERE rh.randevu_id = NEW.randevu_id
     GROUP BY u.urun_id
    HAVING u.stok < sum(hu.miktar)
     LIMIT 1;
    IF FOUND THEN
        RAISE EXCEPTION '"%" stoğu yetersiz (stok %, gereken %).', eksik.ad, eksik.stok, eksik.gereken
              USING ERRCODE = 'SL409';
    END IF;

    -- Stoktan düş ve hareket kaydı tut
    WITH tuketim AS (
        SELECT hu.urun_id, sum(hu.miktar) AS miktar
          FROM randevu_hizmet rh JOIN hizmet_urun hu USING (hizmet_id)
         WHERE rh.randevu_id = NEW.randevu_id
         GROUP BY hu.urun_id
    ), dusum AS (
        UPDATE urun u SET stok = u.stok - t.miktar
          FROM tuketim t WHERE u.urun_id = t.urun_id
        RETURNING u.urun_id, t.miktar
    )
    INSERT INTO stok_hareket (urun_id, randevu_id, miktar)
    SELECT urun_id, NEW.randevu_id, -miktar FROM dusum;

    -- Paket seansı düş; kalan_seans >= 0 CHECK'i kural (iv)'ü garanti eder
    IF NEW.musteri_paket_id IS NOT NULL THEN
        UPDATE musteri_paket SET kalan_seans = kalan_seans - 1
         WHERE musteri_paket_id = NEW.musteri_paket_id;
    END IF;

    -- Hizmet değeri: ödenen fiyatlar + paketle yapılan hizmetin seans başı değeri
    SELECT coalesce(sum(rh.fiyat), 0)
           + coalesce((SELECT round(p.fiyat / p.seans_sayisi, 2)
                         FROM musteri_paket mp JOIN paket p USING (paket_id)
                        WHERE mp.musteri_paket_id = NEW.musteri_paket_id), 0)
      INTO deger
      FROM randevu_hizmet rh WHERE rh.randevu_id = NEW.randevu_id;

    INSERT INTO prim (personel_id, randevu_id, tutar, tarih)
    SELECT NEW.personel_id, NEW.randevu_id, round(deger * prim_orani, 2), NEW.bitis
      FROM personel WHERE kisi_id = NEW.personel_id;

    -- Her 10 TL için 1 sadakat puanı
    UPDATE musteri SET sadakat_puani = sadakat_puani + floor(deger / 10)::int
     WHERE kisi_id = NEW.musteri_id;
    RETURN NEW;
END $$;

CREATE TRIGGER randevu_tamamlandi
AFTER UPDATE OF durum ON randevu
FOR EACH ROW
WHEN (NEW.durum = 'tamamlandi' AND OLD.durum <> 'tamamlandi')
EXECUTE FUNCTION trg_randevu_tamamlandi();

-- Değerlendirme yalnızca tamamlanan randevuya yapılabilir
CREATE FUNCTION trg_degerlendirme_kontrol() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF (SELECT durum FROM randevu WHERE randevu_id = NEW.randevu_id) <> 'tamamlandi' THEN
        RAISE EXCEPTION 'Yalnızca tamamlanan randevu değerlendirilebilir.' USING ERRCODE = 'SL409';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER degerlendirme_kontrol
BEFORE INSERT ON degerlendirme
FOR EACH ROW EXECUTE FUNCTION trg_degerlendirme_kontrol();

-- ============================================================
--  Saklı yordamlar — her biri tek bir işlem (transaction) içinde çalışır
-- ============================================================

-- Telefon numarasıyla müşteriyi bul, yoksa ekle
CREATE FUNCTION musteri_bul_veya_ekle(p_ad text, p_soyad text, p_telefon text,
                                      p_eposta text DEFAULT NULL, p_kvkk boolean DEFAULT false)
RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    k int;
BEGIN
    IF NOT p_kvkk THEN
        RAISE EXCEPTION 'Kişisel veri (KVKK) onayı gerekli.' USING ERRCODE = 'SL400';
    END IF;
    SELECT kisi_id INTO k FROM kisi WHERE telefon = p_telefon;
    IF NOT FOUND THEN
        INSERT INTO kisi (ad, soyad, telefon, eposta)
        VALUES (btrim(p_ad), btrim(p_soyad), p_telefon, nullif(btrim(p_eposta), ''))
        RETURNING kisi_id INTO k;
    END IF;
    INSERT INTO musteri (kisi_id, kvkk_onay) VALUES (k, true)
    ON CONFLICT (kisi_id) DO UPDATE SET kvkk_onay = true;
    RETURN k;
END $$;

-- Randevu al: bitişi hizmet sürelerinden hesaplar, hizmetleri ekler
CREATE FUNCTION randevu_al(p_musteri int, p_personel int, p_baslangic timestamp,
                           p_hizmetler int[], p_musteri_paket int DEFAULT NULL)
RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    toplam_dk  int;
    r_id       int;
    pk         record;
    paket_hizmet int;
BEGIN
    IF p_hizmetler IS NULL OR cardinality(p_hizmetler) = 0 THEN
        RAISE EXCEPTION 'En az bir hizmet seçilmeli.' USING ERRCODE = 'SL400';
    END IF;
    IF p_baslangic < now() THEN
        RAISE EXCEPTION 'Geçmiş bir saate randevu alınamaz.' USING ERRCODE = 'SL400';
    END IF;
    IF extract(minute FROM p_baslangic)::int % 15 <> 0 THEN
        RAISE EXCEPTION 'Randevu saati 15 dakikalık dilimlerle başlamalı.' USING ERRCODE = 'SL400';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM musteri WHERE kisi_id = p_musteri) THEN
        RAISE EXCEPTION 'Müşteri bulunamadı.' USING ERRCODE = 'SL404';
    END IF;

    SELECT sum(sure_dk) INTO toplam_dk FROM hizmet WHERE hizmet_id = ANY (p_hizmetler);
    IF (SELECT count(*) FROM hizmet WHERE hizmet_id = ANY (p_hizmetler) AND aktif)
       <> cardinality(ARRAY(SELECT DISTINCT unnest(p_hizmetler))) THEN
        RAISE EXCEPTION 'Seçilen hizmetlerden biri bulunamadı.' USING ERRCODE = 'SL404';
    END IF;

    -- Paketle randevu: paket müşterinin olmalı, hizmeti içermeli, seansı kalmalı
    IF p_musteri_paket IS NOT NULL THEN
        SELECT mp.*, p.hizmet_id,
               mp.kalan_seans - (SELECT count(*) FROM randevu r
                                  WHERE r.musteri_paket_id = mp.musteri_paket_id
                                    AND r.durum IN ('bekliyor', 'onaylandi')) AS bos_seans
          INTO pk
          FROM musteri_paket mp JOIN paket p USING (paket_id)
         WHERE mp.musteri_paket_id = p_musteri_paket
           FOR UPDATE OF mp;
        IF NOT FOUND OR pk.musteri_id <> p_musteri THEN
            RAISE EXCEPTION 'Paket bu müşteriye ait değil.' USING ERRCODE = 'SL409';
        END IF;
        IF NOT pk.hizmet_id = ANY (p_hizmetler) THEN
            RAISE EXCEPTION 'Paket seçilen hizmetleri kapsamıyor.' USING ERRCODE = 'SL409';
        END IF;
        IF pk.bos_seans <= 0 THEN
            RAISE EXCEPTION 'Pakette kullanılabilir seans kalmadı.' USING ERRCODE = 'SL409';
        END IF;
        paket_hizmet := pk.hizmet_id;
    END IF;

    BEGIN
        INSERT INTO randevu (musteri_id, personel_id, baslangic, bitis, musteri_paket_id)
        VALUES (p_musteri, p_personel, p_baslangic,
                p_baslangic + make_interval(mins => toplam_dk), p_musteri_paket)
        RETURNING randevu_id INTO r_id;
    EXCEPTION WHEN exclusion_violation OR deadlock_detected THEN
        -- Kural (i) dışlama kısıtı tarafından yakalandı. Aynı saate tam aynı anda gelen iki
        -- işlem dışlama kısıtında birbirini bekleyebilir; PostgreSQL birini çıkmaz (deadlock)
        -- hatasıyla durdurur. Kullanıcı için ikisi de aynı anlama gelir: saat dolu.
        RAISE EXCEPTION 'Bu saat dolu, lütfen başka bir saat seçin.' USING ERRCODE = 'SL409';
    END;

    INSERT INTO randevu_hizmet (randevu_id, hizmet_id, fiyat)
    SELECT r_id, h.hizmet_id,
           CASE WHEN h.hizmet_id = paket_hizmet THEN 0 ELSE h.fiyat END
      FROM hizmet h WHERE h.hizmet_id = ANY (p_hizmetler);
    RETURN r_id;
END $$;

-- Durum değiştir (onayla, tamamla, gelmedi, iptal)
CREATE FUNCTION randevu_durum(p_randevu int, p_durum randevu_durumu) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE randevu SET durum = p_durum WHERE randevu_id = p_randevu;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Randevu bulunamadı.' USING ERRCODE = 'SL404';
    END IF;
END $$;

-- Müşteri iptali: yalnızca kendi randevusu ve en az 2 saat önceden
CREATE FUNCTION randevu_iptal(p_randevu int, p_musteri int DEFAULT NULL) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    r randevu%ROWTYPE;
BEGIN
    SELECT * INTO r FROM randevu WHERE randevu_id = p_randevu FOR UPDATE;
    IF NOT FOUND OR (p_musteri IS NOT NULL AND r.musteri_id <> p_musteri) THEN
        RAISE EXCEPTION 'Randevu bulunamadı.' USING ERRCODE = 'SL404';
    END IF;
    IF p_musteri IS NOT NULL AND r.baslangic < now() + interval '2 hours' THEN
        RAISE EXCEPTION 'Randevuya 2 saatten az kaldı, iptal için salonu arayın.' USING ERRCODE = 'SL409';
    END IF;
    UPDATE randevu SET durum = 'iptal' WHERE randevu_id = p_randevu;
END $$;

-- Paket satışı ve ödemesi
CREATE FUNCTION paket_sat(p_musteri int, p_paket int, p_yontem text) RETURNS int
LANGUAGE plpgsql AS $$
DECLARE
    mp int;
    pk paket%ROWTYPE;
BEGIN
    SELECT * INTO pk FROM paket WHERE paket_id = p_paket;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Paket bulunamadı.' USING ERRCODE = 'SL404';
    END IF;
    INSERT INTO musteri_paket (musteri_id, paket_id, kalan_seans)
    VALUES (p_musteri, p_paket, pk.seans_sayisi) RETURNING musteri_paket_id INTO mp;
    INSERT INTO odeme (musteri_paket_id, tutar, yontem) VALUES (mp, pk.fiyat, p_yontem);
    RETURN mp;
END $$;

-- Randevu ödemesi: kalan tutar kadar
CREATE FUNCTION odeme_al(p_randevu int, p_yontem text) RETURNS numeric
LANGUAGE plpgsql AS $$
DECLARE
    kalan numeric(10,2);
BEGIN
    IF (SELECT durum FROM randevu WHERE randevu_id = p_randevu) IS DISTINCT FROM 'tamamlandi' THEN
        RAISE EXCEPTION 'Yalnızca tamamlanan randevunun ödemesi alınır.' USING ERRCODE = 'SL409';
    END IF;
    SELECT (SELECT coalesce(sum(fiyat), 0) FROM randevu_hizmet WHERE randevu_id = p_randevu)
         - (SELECT coalesce(sum(tutar), 0) FROM odeme WHERE randevu_id = p_randevu)
      INTO kalan;
    IF kalan <= 0 THEN
        RAISE EXCEPTION 'Bu randevunun ödenecek tutarı yok.' USING ERRCODE = 'SL409';
    END IF;
    INSERT INTO odeme (randevu_id, tutar, yontem) VALUES (p_randevu, kalan, p_yontem);
    RETURN kalan;
END $$;

-- Boş saatler: personelin o günkü planından 15 dakikalık dilimlerle,
-- randevu ve izinlerle çakışmayan başlangıç saatleri
CREATE FUNCTION bos_saatler(p_personel int, p_tarih date, p_sure_dk int)
RETURNS TABLE (saat time) LANGUAGE sql STABLE AS $$
    SELECT s::time
      FROM calisma_plani cp,
           generate_series(p_tarih + cp.baslangic,
                           p_tarih + cp.bitis - make_interval(mins => p_sure_dk),
                           interval '15 minutes') AS s
     WHERE cp.personel_id = p_personel
       AND cp.gun = extract(isodow FROM p_tarih)
       AND s > now()
       AND NOT EXISTS (SELECT 1 FROM randevu r
                        WHERE r.personel_id = p_personel
                          AND r.durum IN ('bekliyor', 'onaylandi', 'tamamlandi')
                          AND tsrange(r.baslangic, r.bitis) && tsrange(s, s + make_interval(mins => p_sure_dk)))
       AND NOT EXISTS (SELECT 1 FROM izin i
                        WHERE i.personel_id = p_personel
                          AND tsrange(i.baslangic, i.bitis) && tsrange(s, s + make_interval(mins => p_sure_dk)))
     ORDER BY 1
$$;
