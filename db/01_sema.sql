-- ============================================================
--  Güzellik Salonu Randevu Sistemi — 1. Şema (tablolar ve kısıtlar)
--  Öztürk Bağcı, 240312006
-- ============================================================
DROP SCHEMA IF EXISTS salon CASCADE;
CREATE SCHEMA salon;
SET search_path = salon, public;

-- Dışlama kısıtında "personel_id WITH =" için gerekli
CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA public;

CREATE TYPE randevu_durumu AS ENUM ('bekliyor', 'onaylandi', 'tamamlandi', 'iptal', 'gelmedi');

-- ---------- Kişi süper sınıfı ve örtüşen alt sınıfları ----------
CREATE TABLE kisi (
    kisi_id       serial PRIMARY KEY,
    ad            varchar(50)  NOT NULL CHECK (btrim(ad) <> ''),
    soyad         varchar(50)  NOT NULL CHECK (btrim(soyad) <> ''),
    telefon       varchar(15)  NOT NULL UNIQUE CHECK (telefon ~ '^0[0-9]{10}$'),
    eposta        varchar(100) UNIQUE CHECK (eposta ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    dogum_tarihi  date CHECK (dogum_tarihi > DATE '1900-01-01')
);

CREATE TABLE musteri (
    kisi_id        int PRIMARY KEY REFERENCES kisi ON DELETE CASCADE,
    sadakat_puani  int  NOT NULL DEFAULT 0 CHECK (sadakat_puani >= 0),
    kvkk_onay      boolean NOT NULL DEFAULT false,
    kayit_tarihi   date NOT NULL DEFAULT current_date
);

CREATE TABLE personel (
    kisi_id     int PRIMARY KEY REFERENCES kisi ON DELETE CASCADE,
    uzmanlik    varchar(60) NOT NULL,
    prim_orani  numeric(4,3) NOT NULL DEFAULT 0.10 CHECK (prim_orani BETWEEN 0 AND 0.5),
    ise_giris   date NOT NULL DEFAULT current_date,
    aktif       boolean NOT NULL DEFAULT true
);

-- ---------- Hizmetler ----------
CREATE TABLE kategori (
    kategori_id  serial PRIMARY KEY,
    ad           varchar(40) NOT NULL UNIQUE
);

CREATE TABLE hizmet (
    hizmet_id    serial PRIMARY KEY,
    kategori_id  int NOT NULL REFERENCES kategori,
    ad           varchar(60) NOT NULL UNIQUE,
    sure_dk      int NOT NULL CHECK (sure_dk > 0 AND sure_dk % 15 = 0 AND sure_dk <= 240),
    fiyat        numeric(10,2) NOT NULL CHECK (fiyat >= 0),
    aktif        boolean NOT NULL DEFAULT true
);

-- Personel–hizmet "yapabilir" (M:N)
CREATE TABLE personel_hizmet (
    personel_id  int REFERENCES personel ON DELETE CASCADE,
    hizmet_id    int REFERENCES hizmet ON DELETE CASCADE,
    PRIMARY KEY (personel_id, hizmet_id)
);

-- ---------- Çalışma planı (zayıf varlık) ve izin ----------
CREATE TABLE calisma_plani (
    personel_id  int REFERENCES personel ON DELETE CASCADE,
    gun          smallint CHECK (gun BETWEEN 1 AND 7),        -- 1 = Pazartesi (ISO)
    baslangic    time NOT NULL,
    bitis        time NOT NULL,
    PRIMARY KEY (personel_id, gun),
    CHECK (baslangic < bitis)
);

CREATE TABLE izin (
    izin_id      serial PRIMARY KEY,
    personel_id  int NOT NULL REFERENCES personel ON DELETE CASCADE,
    baslangic    timestamp NOT NULL,
    bitis        timestamp NOT NULL,
    aciklama     varchar(100),
    CHECK (baslangic < bitis),
    -- Aynı personelin izinleri üst üste binemez
    EXCLUDE USING gist (personel_id WITH =, tsrange(baslangic, bitis) WITH &&)
);

-- ---------- Ürün ve stok ----------
CREATE TABLE urun (
    urun_id        serial PRIMARY KEY,
    ad             varchar(60) NOT NULL UNIQUE,
    birim          varchar(10) NOT NULL,                       -- ml, gr, adet
    stok           numeric(10,2) NOT NULL DEFAULT 0 CHECK (stok >= 0),
    kritik_seviye  numeric(10,2) NOT NULL DEFAULT 0 CHECK (kritik_seviye >= 0)
);

-- Bir hizmette hangi üründen ne kadar harcandığı (M:N + nitelik)
CREATE TABLE hizmet_urun (
    hizmet_id  int REFERENCES hizmet ON DELETE CASCADE,
    urun_id    int REFERENCES urun,
    miktar     numeric(8,2) NOT NULL CHECK (miktar > 0),
    PRIMARY KEY (hizmet_id, urun_id)
);

-- ---------- Paketler ----------
CREATE TABLE paket (
    paket_id      serial PRIMARY KEY,
    ad            varchar(60) NOT NULL UNIQUE,
    hizmet_id     int NOT NULL REFERENCES hizmet,
    seans_sayisi  int NOT NULL CHECK (seans_sayisi > 1),
    fiyat         numeric(10,2) NOT NULL CHECK (fiyat >= 0)
);

CREATE TABLE musteri_paket (
    musteri_paket_id  serial PRIMARY KEY,
    musteri_id        int NOT NULL REFERENCES musteri,
    paket_id          int NOT NULL REFERENCES paket,
    alis_tarihi       date NOT NULL DEFAULT current_date,
    kalan_seans       int NOT NULL CHECK (kalan_seans >= 0)     -- Kural (iv)
);

-- ---------- Randevu ----------
CREATE TABLE randevu (
    randevu_id        serial PRIMARY KEY,
    musteri_id        int NOT NULL REFERENCES musteri,
    personel_id       int NOT NULL REFERENCES personel,
    baslangic         timestamp NOT NULL,
    bitis             timestamp NOT NULL,      -- hizmet sürelerinden yordamla hesaplanır
    durum             randevu_durumu NOT NULL DEFAULT 'bekliyor',
    musteri_paket_id  int REFERENCES musteri_paket,
    olusturma         timestamp NOT NULL DEFAULT now(),
    CHECK (baslangic < bitis),
    CHECK (bitis::date = baslangic::date),
    -- Kural (i): aynı personele zaman aralığı çakışan iki aktif randevu verilemez.
    -- Dışlama kısıtı eşzamanlı işlemlerde de geçerlidir (iki oturumdan biri hata alır).
    CONSTRAINT randevu_cakisma EXCLUDE USING gist (
        personel_id WITH =,
        tsrange(baslangic, bitis) WITH &&
    ) WHERE (durum IN ('bekliyor', 'onaylandi', 'tamamlandi'))
);

-- Randevu–hizmet (M:N); fiyat randevu anındaki fiyattır (sonradan zam yapılsa da değişmez)
CREATE TABLE randevu_hizmet (
    randevu_id  int REFERENCES randevu ON DELETE CASCADE,
    hizmet_id   int REFERENCES hizmet,
    fiyat       numeric(10,2) NOT NULL CHECK (fiyat >= 0),
    PRIMARY KEY (randevu_id, hizmet_id)
);

-- ---------- Ödeme, değerlendirme, prim, stok hareketi ----------
CREATE TABLE odeme (
    odeme_id    serial PRIMARY KEY,
    randevu_id  int REFERENCES randevu,
    musteri_paket_id int REFERENCES musteri_paket,
    tutar       numeric(10,2) NOT NULL CHECK (tutar > 0),
    yontem      varchar(10) NOT NULL CHECK (yontem IN ('nakit', 'kart', 'havale')),
    tarih       timestamp NOT NULL DEFAULT now(),
    -- Ödeme ya bir randevuya ya da bir paket satışına aittir
    CHECK ((randevu_id IS NULL) <> (musteri_paket_id IS NULL))
);

-- Zayıf varlık: randevu olmadan anlamı yok
CREATE TABLE degerlendirme (
    randevu_id  int PRIMARY KEY REFERENCES randevu ON DELETE CASCADE,
    puan        smallint NOT NULL CHECK (puan BETWEEN 1 AND 5),
    yorum       varchar(300),
    tarih       timestamp NOT NULL DEFAULT now()
);

CREATE TABLE prim (
    prim_id      serial PRIMARY KEY,
    personel_id  int NOT NULL REFERENCES personel,
    randevu_id   int NOT NULL UNIQUE REFERENCES randevu,
    tutar        numeric(10,2) NOT NULL CHECK (tutar >= 0),
    tarih        timestamp NOT NULL DEFAULT now()
);

CREATE TABLE stok_hareket (
    hareket_id  serial PRIMARY KEY,
    urun_id     int NOT NULL REFERENCES urun,
    randevu_id  int REFERENCES randevu,
    miktar      numeric(10,2) NOT NULL,      -- eksi: tüketim, artı: giriş
    tarih       timestamp NOT NULL DEFAULT now()
);

-- ---------- İndeksler ----------
-- (personel_id, zaman) için dışlama kısıtı zaten bir GiST indeksi oluşturur.
CREATE INDEX randevu_baslangic_ix ON randevu (baslangic);
CREATE INDEX randevu_musteri_ix   ON randevu (musteri_id);
CREATE INDEX randevu_hizmet_hizmet_ix ON randevu_hizmet (hizmet_id);
CREATE INDEX odeme_tarih_ix ON odeme (tarih);
