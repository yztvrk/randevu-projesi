-- Yönetici hesapları: kullanıcı adı veya e-posta + parola ile giriş.
-- Parolalar düz metin olarak DEĞİL, scrypt özeti olarak saklanır (uygulama üretir).
-- Tabloya yalnızca tablo sahibi (web sunucusu) erişir; salon_* rollerine hiçbir yetki verilmez,
-- böylece RLS rolleriyle çalışan sorgular parola özetlerini asla okuyamaz.
CREATE TABLE IF NOT EXISTS salon.yonetici_hesap (
  hesap_id      serial PRIMARY KEY,
  kullanici_adi varchar(40)  NOT NULL,
  eposta        varchar(120),
  ad            varchar(80)  NOT NULL DEFAULT 'Yönetici',
  parola_ozeti  text         NOT NULL,
  aktif         boolean      NOT NULL DEFAULT true,
  olusturma     timestamptz  NOT NULL DEFAULT now(),
  son_giris     timestamptz,
  CONSTRAINT yonetici_kullanici_bicim CHECK (kullanici_adi ~ '^[a-z0-9._-]{3,40}$'),
  CONSTRAINT yonetici_eposta_bicim CHECK (eposta IS NULL OR eposta ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$')
);
CREATE UNIQUE INDEX IF NOT EXISTS yonetici_kullanici_tekil ON salon.yonetici_hesap (lower(kullanici_adi));
CREATE UNIQUE INDEX IF NOT EXISTS yonetici_eposta_tekil ON salon.yonetici_hesap (lower(eposta));
REVOKE ALL ON salon.yonetici_hesap FROM PUBLIC;
