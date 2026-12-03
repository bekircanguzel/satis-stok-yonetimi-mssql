/* =====================================================================
   01_schema.sql  -  Satış ve Stok Yönetimi Veritabanı (DDL)
   Hedef      : SQL Server 2019+  (COMPATIBILITY_LEVEL = 150)
   Veritabanı : SatisStokDB
   Not        : Script tekrar çalıştırılabilir; veritabanını silip
                baştan oluşturur.

   Tasarım kuralları
   - Tüm kısıtlar açıkça isimlendirilir: PK_, FK_, UQ_, CK_, DF_, IX_, UX_
   - Para: DECIMAL(18,2)  |  Oran: DECIMAL(5,2)  |  Miktar: INT
   - Tarih: DATETIME2 (SYSDATETIME)  |  Metin: NVARCHAR (Türkçe karakter)
   - Durum/tip alanları: büyük harf kod + CHECK (enum güvenliği)
   - Finansal kayıtlarda CASCADE yok; tüm FK'ler NO ACTION
   ===================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

USE master;
GO

IF DB_ID(N'SatisStokDB') IS NOT NULL
BEGIN
    ALTER DATABASE SatisStokDB SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE SatisStokDB;
END
GO

CREATE DATABASE SatisStokDB COLLATE Turkish_CI_AS;
GO

-- 2019 uyumluluğu garanti altına alınır.
ALTER DATABASE SatisStokDB SET COMPATIBILITY_LEVEL = 150;
-- Okuyucular yazanları bloklamasın (raporlama sorguları sipariş akışını kilitlemez).
-- Stok tutarlılığı SP içinde açık UPDLOCK ile sağlanır (bkz. 03_sp.sql).
ALTER DATABASE SatisStokDB SET READ_COMMITTED_SNAPSHOT ON;
GO

USE SatisStokDB;
GO

/* ---------------------------------------------------------------------
   1. Ulkeler
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Ulkeler
(
    UlkeID      SMALLINT       IDENTITY(1,1) NOT NULL,
    UlkeKodu    CHAR(2)        COLLATE Latin1_General_100_BIN2 NOT NULL,  -- ISO 3166-1 alpha-2
    UlkeAdi     NVARCHAR(100)  NOT NULL,
    CONSTRAINT PK_Ulkeler          PRIMARY KEY CLUSTERED (UlkeID),
    CONSTRAINT UQ_Ulkeler_UlkeKodu UNIQUE (UlkeKodu),
    CONSTRAINT UQ_Ulkeler_UlkeAdi  UNIQUE (UlkeAdi),
    CONSTRAINT CK_Ulkeler_UlkeKodu CHECK (UlkeKodu LIKE '[A-Z][A-Z]')
);
GO

/* ---------------------------------------------------------------------
   2. Sehirler
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Sehirler
(
    SehirID     INT            IDENTITY(1,1) NOT NULL,
    UlkeID      SMALLINT       NOT NULL,
    SehirAdi    NVARCHAR(100)  NOT NULL,
    CONSTRAINT PK_Sehirler              PRIMARY KEY CLUSTERED (SehirID),
    CONSTRAINT FK_Sehirler_Ulkeler      FOREIGN KEY (UlkeID) REFERENCES dbo.Ulkeler (UlkeID),
    CONSTRAINT UQ_Sehirler_Ulke_SehirAdi UNIQUE (UlkeID, SehirAdi),     -- FK indeksi olarak da kullanılır
    CONSTRAINT CK_Sehirler_SehirAdi     CHECK (LEN(TRIM(SehirAdi)) > 0)  -- NOT NULL, '' ve '   ' değerlerini engellemez
);
GO

/* ---------------------------------------------------------------------
   3. Musteriler
   MusteriTipi : B = Bireysel, K = Kurumsal
   Segment     : İndirim kuralının girdisi (bkz. 03_sp.sql)
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Musteriler
(
    MusteriID    INT            IDENTITY(1,1) NOT NULL,
    MusteriTipi  CHAR(1)        NOT NULL CONSTRAINT DF_Musteriler_MusteriTipi DEFAULT ('B'),
    Ad           NVARCHAR(50)   NULL,
    Soyad        NVARCHAR(50)   NULL,
    FirmaAdi     NVARCHAR(150)  NULL,
    VergiNo      VARCHAR(11)    NULL,      -- Bireysel: TCKN (11), Kurumsal: VKN (10)
    Email        VARCHAR(256)   NOT NULL,
    Telefon      VARCHAR(20)    NULL,
    Segment      VARCHAR(10)    NOT NULL CONSTRAINT DF_Musteriler_Segment     DEFAULT ('STANDART'),
    AktifMi      BIT            NOT NULL CONSTRAINT DF_Musteriler_AktifMi     DEFAULT (1),
    KayitTarihi  DATETIME2(0)   NOT NULL CONSTRAINT DF_Musteriler_KayitTarihi DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Musteriler             PRIMARY KEY CLUSTERED (MusteriID),
    CONSTRAINT UQ_Musteriler_Email       UNIQUE (Email),
    CONSTRAINT CK_Musteriler_MusteriTipi CHECK (MusteriTipi IN ('B', 'K')),
    CONSTRAINT CK_Musteriler_TipAlanlari CHECK (
           (MusteriTipi = 'B' AND Ad IS NOT NULL AND Soyad IS NOT NULL)
        OR (MusteriTipi = 'K' AND FirmaAdi IS NOT NULL)),
    CONSTRAINT CK_Musteriler_VergiNo     CHECK (
           VergiNo IS NULL
        OR (VergiNo NOT LIKE '%[^0-9]%'
            AND ((MusteriTipi = 'B' AND LEN(VergiNo) = 11) OR (MusteriTipi = 'K' AND LEN(VergiNo) = 10)))),
    CONSTRAINT CK_Musteriler_Email       CHECK (Email LIKE '%_@_%._%'),
    CONSTRAINT CK_Musteriler_Segment     CHECK (Segment IN ('STANDART', 'SILVER', 'GOLD', 'PLATINUM'))
);
GO
CREATE UNIQUE NONCLUSTERED INDEX UX_Musteriler_VergiNo
    ON dbo.Musteriler (VergiNo) WHERE VergiNo IS NOT NULL;
GO

/* ---------------------------------------------------------------------
   4. MusteriAdresleri
   UQ (MusteriID, AdresID): Siparisler'deki bileşik FK'nin hedefi.
   Böylece bir siparişe başka müşterinin adresi yazılamaz.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.MusteriAdresleri
(
    AdresID       INT            IDENTITY(1,1) NOT NULL,
    MusteriID     INT            NOT NULL,
    SehirID       INT            NOT NULL,
    AdresBasligi  NVARCHAR(50)   NOT NULL,
    AcikAdres     NVARCHAR(400)  NOT NULL,
    PostaKodu     VARCHAR(10)    NULL,
    VarsayilanMi  BIT            NOT NULL CONSTRAINT DF_MusteriAdresleri_VarsayilanMi DEFAULT (0),
    AktifMi       BIT            NOT NULL CONSTRAINT DF_MusteriAdresleri_AktifMi     DEFAULT (1),
    CONSTRAINT PK_MusteriAdresleri                 PRIMARY KEY CLUSTERED (AdresID),
    CONSTRAINT FK_MusteriAdresleri_Musteriler      FOREIGN KEY (MusteriID) REFERENCES dbo.Musteriler (MusteriID),
    CONSTRAINT FK_MusteriAdresleri_Sehirler        FOREIGN KEY (SehirID)   REFERENCES dbo.Sehirler (SehirID),
    CONSTRAINT UQ_MusteriAdresleri_Musteri_Adres   UNIQUE (MusteriID, AdresID),
    CONSTRAINT UQ_MusteriAdresleri_Musteri_Baslik  UNIQUE (MusteriID, AdresBasligi),
    -- Kargo için kullanılabilir bir adres olmalı
    CONSTRAINT CK_MusteriAdresleri_AcikAdres       CHECK (LEN(TRIM(AcikAdres)) >= 10),
    -- Yalnızca rakam; uzunluk ülkeye göre değiştiği için sınırlanmadı
    CONSTRAINT CK_MusteriAdresleri_PostaKodu       CHECK (PostaKodu IS NULL OR (LEN(PostaKodu) > 0 AND PostaKodu NOT LIKE '%[^0-9]%'))
);
GO
-- Her müşterinin en fazla bir varsayılan adresi olabilir.
CREATE UNIQUE NONCLUSTERED INDEX UX_MusteriAdresleri_Varsayilan
    ON dbo.MusteriAdresleri (MusteriID) WHERE VarsayilanMi = 1;
CREATE NONCLUSTERED INDEX IX_MusteriAdresleri_SehirID
    ON dbo.MusteriAdresleri (SehirID);
GO

/* ---------------------------------------------------------------------
   5. Kategoriler (UstKategoriID ile hiyerarşik, kök = NULL)
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Kategoriler
(
    KategoriID     INT            IDENTITY(1,1) NOT NULL,
    UstKategoriID  INT            NULL,
    KategoriAdi    NVARCHAR(100)  NOT NULL,
    AktifMi        BIT            NOT NULL CONSTRAINT DF_Kategoriler_AktifMi DEFAULT (1),
    CONSTRAINT PK_Kategoriler                PRIMARY KEY CLUSTERED (KategoriID),
    CONSTRAINT FK_Kategoriler_UstKategori    FOREIGN KEY (UstKategoriID) REFERENCES dbo.Kategoriler (KategoriID),
    CONSTRAINT UQ_Kategoriler_Ust_Ad         UNIQUE (UstKategoriID, KategoriAdi),   -- FK indeksi olarak da kullanılır
    CONSTRAINT CK_Kategoriler_KendiniGosteremez CHECK (UstKategoriID IS NULL OR UstKategoriID <> KategoriID)
);
GO

/* ---------------------------------------------------------------------
   6. Markalar
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Markalar
(
    MarkaID      INT            IDENTITY(1,1) NOT NULL,
    MarkaAdi     NVARCHAR(100)  NOT NULL,
    MenseUlkeID  SMALLINT       NULL,
    AktifMi      BIT            NOT NULL CONSTRAINT DF_Markalar_AktifMi DEFAULT (1),
    CONSTRAINT PK_Markalar          PRIMARY KEY CLUSTERED (MarkaID),
    CONSTRAINT FK_Markalar_Ulkeler  FOREIGN KEY (MenseUlkeID) REFERENCES dbo.Ulkeler (UlkeID),
    CONSTRAINT UQ_Markalar_MarkaAdi UNIQUE (MarkaAdi),
    CONSTRAINT CK_Markalar_MarkaAdi CHECK (LEN(TRIM(MarkaAdi)) > 0)
);
GO

/* ---------------------------------------------------------------------
   7. Urunler
   BirimFiyat = güncel satış fiyatı. Değişiklikler trigger ile
   FiyatGecmisi'ne loglanır (bkz. 04_triggers.sql).
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Urunler
(
    UrunID           INT            IDENTITY(1,1) NOT NULL,
    UrunKodu         VARCHAR(30)    NOT NULL,
    UrunAdi          NVARCHAR(200)  NOT NULL,
    KategoriID       INT            NOT NULL,
    MarkaID          INT            NOT NULL,
    BirimFiyat       DECIMAL(18,2)  NOT NULL,
    AktifMi          BIT            NOT NULL CONSTRAINT DF_Urunler_AktifMi         DEFAULT (1),
    OlusturmaTarihi  DATETIME2(0)   NOT NULL CONSTRAINT DF_Urunler_OlusturmaTarihi DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Urunler             PRIMARY KEY CLUSTERED (UrunID),
    CONSTRAINT FK_Urunler_Kategoriler FOREIGN KEY (KategoriID) REFERENCES dbo.Kategoriler (KategoriID),
    CONSTRAINT FK_Urunler_Markalar    FOREIGN KEY (MarkaID)    REFERENCES dbo.Markalar (MarkaID),
    CONSTRAINT UQ_Urunler_UrunKodu    UNIQUE (UrunKodu),
    CONSTRAINT CK_Urunler_BirimFiyat  CHECK (BirimFiyat > 0)
);
GO
CREATE NONCLUSTERED INDEX IX_Urunler_KategoriID ON dbo.Urunler (KategoriID) INCLUDE (UrunAdi);
CREATE NONCLUSTERED INDEX IX_Urunler_MarkaID    ON dbo.Urunler (MarkaID);
GO

/* ---------------------------------------------------------------------
   8. Tedarikciler
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Tedarikciler
(
    TedarikciID  INT            IDENTITY(1,1) NOT NULL,
    FirmaAdi     NVARCHAR(150)  NOT NULL,
    VergiNo      VARCHAR(10)    NOT NULL,
    SehirID      INT            NOT NULL,
    Email        VARCHAR(256)   NULL,
    Telefon      VARCHAR(20)    NULL,
    AktifMi      BIT            NOT NULL CONSTRAINT DF_Tedarikciler_AktifMi DEFAULT (1),
    CONSTRAINT PK_Tedarikciler          PRIMARY KEY CLUSTERED (TedarikciID),
    CONSTRAINT FK_Tedarikciler_Sehirler FOREIGN KEY (SehirID) REFERENCES dbo.Sehirler (SehirID),
    CONSTRAINT UQ_Tedarikciler_VergiNo  UNIQUE (VergiNo),
    CONSTRAINT CK_Tedarikciler_VergiNo  CHECK (LEN(VergiNo) = 10 AND VergiNo NOT LIKE '%[^0-9]%'),
    CONSTRAINT CK_Tedarikciler_Email    CHECK (Email IS NULL OR Email LIKE '%_@_%._%')
);
GO

/* ---------------------------------------------------------------------
   9. UrunTedarikci (çoka-çok)
   --------------------------------------------------------------------- */
CREATE TABLE dbo.UrunTedarikci
(
    UrunID            INT            NOT NULL,
    TedarikciID       INT            NOT NULL,
    AlisFiyati        DECIMAL(18,2)  NOT NULL,
    TedarikSuresiGun  SMALLINT       NOT NULL CONSTRAINT DF_UrunTedarikci_TedarikSuresiGun DEFAULT (7),
    TercihEdilenMi    BIT            NOT NULL CONSTRAINT DF_UrunTedarikci_TercihEdilenMi   DEFAULT (0),
    CONSTRAINT PK_UrunTedarikci               PRIMARY KEY CLUSTERED (UrunID, TedarikciID),
    CONSTRAINT FK_UrunTedarikci_Urunler       FOREIGN KEY (UrunID)      REFERENCES dbo.Urunler (UrunID),
    CONSTRAINT FK_UrunTedarikci_Tedarikciler  FOREIGN KEY (TedarikciID) REFERENCES dbo.Tedarikciler (TedarikciID),
    CONSTRAINT CK_UrunTedarikci_AlisFiyati    CHECK (AlisFiyati > 0),
    CONSTRAINT CK_UrunTedarikci_TedarikSuresi CHECK (TedarikSuresiGun BETWEEN 0 AND 365)
);
GO
CREATE NONCLUSTERED INDEX IX_UrunTedarikci_TedarikciID ON dbo.UrunTedarikci (TedarikciID);
-- Her ürünün en fazla bir tercih edilen tedarikçisi olabilir.
CREATE UNIQUE NONCLUSTERED INDEX UX_UrunTedarikci_Tercih
    ON dbo.UrunTedarikci (UrunID) WHERE TercihEdilenMi = 1;
GO

/* ---------------------------------------------------------------------
   10. Depolar
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Depolar
(
    DepoID    INT            IDENTITY(1,1) NOT NULL,
    DepoKodu  VARCHAR(10)    COLLATE Latin1_General_100_BIN2 NOT NULL,   -- Ör. IST-01; ikili collation: [A-Z] yalnızca ASCII büyük harf
    DepoAdi   NVARCHAR(100)  NOT NULL,
    SehirID   INT            NOT NULL,
    AktifMi   BIT            NOT NULL CONSTRAINT DF_Depolar_AktifMi DEFAULT (1),
    CONSTRAINT PK_Depolar          PRIMARY KEY CLUSTERED (DepoID),
    CONSTRAINT FK_Depolar_Sehirler FOREIGN KEY (SehirID) REFERENCES dbo.Sehirler (SehirID),
    CONSTRAINT UQ_Depolar_DepoKodu UNIQUE (DepoKodu),
    CONSTRAINT CK_Depolar_DepoKodu CHECK (DepoKodu LIKE '[A-Z][A-Z][A-Z]-[0-9][0-9]')
);
GO

/* ---------------------------------------------------------------------
   11. Stoklar (DepoID + UrunID -> Miktar)
   CK_Stoklar_Miktar: stoğun eksiye düşmemesinin son savunma hattı.
   Kümelenmiş PK (DepoID, UrunID): SP'deki tekil satır kilitleme
   (UPDLOCK) doğrudan bu anahtar üzerinden yapılır.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Stoklar
(
    DepoID         INT           NOT NULL,
    UrunID         INT           NOT NULL,
    Miktar         INT           NOT NULL CONSTRAINT DF_Stoklar_Miktar        DEFAULT (0),
    KritikSeviye   INT           NOT NULL CONSTRAINT DF_Stoklar_KritikSeviye  DEFAULT (0),
    SonGuncelleme  DATETIME2(3)  NOT NULL CONSTRAINT DF_Stoklar_SonGuncelleme DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Stoklar              PRIMARY KEY CLUSTERED (DepoID, UrunID),
    CONSTRAINT FK_Stoklar_Depolar      FOREIGN KEY (DepoID) REFERENCES dbo.Depolar (DepoID),
    CONSTRAINT FK_Stoklar_Urunler      FOREIGN KEY (UrunID) REFERENCES dbo.Urunler (UrunID),
    CONSTRAINT CK_Stoklar_Miktar       CHECK (Miktar >= 0),
    CONSTRAINT CK_Stoklar_KritikSeviye CHECK (KritikSeviye >= 0)
);
GO
CREATE NONCLUSTERED INDEX IX_Stoklar_UrunID ON dbo.Stoklar (UrunID) INCLUDE (Miktar);
GO

/* ---------------------------------------------------------------------
   13. Departmanlar
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Departmanlar
(
    DepartmanID   INT            IDENTITY(1,1) NOT NULL,
    DepartmanAdi  NVARCHAR(100)  NOT NULL,
    AktifMi       BIT            NOT NULL CONSTRAINT DF_Departmanlar_AktifMi DEFAULT (1),
    CONSTRAINT PK_Departmanlar              PRIMARY KEY CLUSTERED (DepartmanID),
    CONSTRAINT UQ_Departmanlar_DepartmanAdi UNIQUE (DepartmanAdi),
    CONSTRAINT CK_Departmanlar_DepartmanAdi CHECK (LEN(TRIM(DepartmanAdi)) > 0)
);
GO

/* ---------------------------------------------------------------------
   14. Calisanlar (YoneticiID ile kendine referans)
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Calisanlar
(
    CalisanID       INT            IDENTITY(1,1) NOT NULL,
    DepartmanID     INT            NOT NULL,
    YoneticiID      INT            NULL,
    Ad              NVARCHAR(50)   NOT NULL,
    Soyad           NVARCHAR(50)   NOT NULL,
    Email           VARCHAR(256)   NOT NULL,
    Unvan           NVARCHAR(100)  NOT NULL,
    IseGirisTarihi  DATE           NOT NULL,
    AktifMi         BIT            NOT NULL CONSTRAINT DF_Calisanlar_AktifMi DEFAULT (1),
    CONSTRAINT PK_Calisanlar               PRIMARY KEY CLUSTERED (CalisanID),
    CONSTRAINT FK_Calisanlar_Departmanlar  FOREIGN KEY (DepartmanID) REFERENCES dbo.Departmanlar (DepartmanID),
    CONSTRAINT FK_Calisanlar_Yonetici      FOREIGN KEY (YoneticiID)  REFERENCES dbo.Calisanlar (CalisanID),
    CONSTRAINT UQ_Calisanlar_Email         UNIQUE (Email),
    CONSTRAINT CK_Calisanlar_Email         CHECK (Email LIKE '%_@_%._%'),
    CONSTRAINT CK_Calisanlar_KendiYoneticisiOlamaz CHECK (YoneticiID IS NULL OR YoneticiID <> CalisanID)
);
GO
CREATE NONCLUSTERED INDEX IX_Calisanlar_DepartmanID ON dbo.Calisanlar (DepartmanID);
CREATE NONCLUSTERED INDEX IX_Calisanlar_YoneticiID  ON dbo.Calisanlar (YoneticiID);
GO

/* ---------------------------------------------------------------------
   15. Siparisler
   Tutarlar sipariş anında dondurulur (fiyat sonradan değişse de
   geçmiş sipariş değişmez). NetTutar = BrutTutar - IndirimTutari
   CHECK ile garanti edilir.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Siparisler
(
    SiparisID      INT            IDENTITY(1,1) NOT NULL,
    MusteriID      INT            NOT NULL,
    AdresID        INT            NOT NULL,
    DepoID         INT            NOT NULL,
    CalisanID      INT            NOT NULL,
    SiparisTarihi  DATETIME2(0)   NOT NULL CONSTRAINT DF_Siparisler_SiparisTarihi DEFAULT (SYSDATETIME()),
    Durum          VARCHAR(20)    NOT NULL CONSTRAINT DF_Siparisler_Durum         DEFAULT ('OLUSTURULDU'),
    BrutTutar      DECIMAL(18,2)  NOT NULL CONSTRAINT DF_Siparisler_BrutTutar     DEFAULT (0),
    IndirimOrani   DECIMAL(5,2)   NOT NULL CONSTRAINT DF_Siparisler_IndirimOrani  DEFAULT (0),
    IndirimTutari  DECIMAL(18,2)  NOT NULL CONSTRAINT DF_Siparisler_IndirimTutari DEFAULT (0),
    NetTutar       DECIMAL(18,2)  NOT NULL CONSTRAINT DF_Siparisler_NetTutar      DEFAULT (0),
    CONSTRAINT PK_Siparisler                  PRIMARY KEY CLUSTERED (SiparisID),
    CONSTRAINT FK_Siparisler_Musteriler       FOREIGN KEY (MusteriID)          REFERENCES dbo.Musteriler (MusteriID),
    CONSTRAINT FK_Siparisler_MusteriAdresleri FOREIGN KEY (MusteriID, AdresID) REFERENCES dbo.MusteriAdresleri (MusteriID, AdresID),
    CONSTRAINT FK_Siparisler_Depolar          FOREIGN KEY (DepoID)             REFERENCES dbo.Depolar (DepoID),
    CONSTRAINT FK_Siparisler_Calisanlar       FOREIGN KEY (CalisanID)          REFERENCES dbo.Calisanlar (CalisanID),
    CONSTRAINT CK_Siparisler_Durum            CHECK (Durum IN ('OLUSTURULDU', 'HAZIRLANIYOR', 'KARGODA', 'TESLIM_EDILDI', 'IPTAL')),
    CONSTRAINT CK_Siparisler_BrutTutar        CHECK (BrutTutar >= 0),
    CONSTRAINT CK_Siparisler_IndirimOrani     CHECK (IndirimOrani BETWEEN 0 AND 100),
    CONSTRAINT CK_Siparisler_IndirimTutari    CHECK (IndirimTutari >= 0 AND IndirimTutari <= BrutTutar),
    CONSTRAINT CK_Siparisler_NetTutar         CHECK (NetTutar = BrutTutar - IndirimTutari)
);
GO
CREATE NONCLUSTERED INDEX IX_Siparisler_SiparisTarihi
    ON dbo.Siparisler (SiparisTarihi)
    INCLUDE (MusteriID, AdresID, CalisanID, Durum, NetTutar);
CREATE NONCLUSTERED INDEX IX_Siparisler_Musteri_Tarih ON dbo.Siparisler (MusteriID, SiparisTarihi);
CREATE NONCLUSTERED INDEX IX_Siparisler_CalisanID     ON dbo.Siparisler (CalisanID) INCLUDE (NetTutar, Durum);
CREATE NONCLUSTERED INDEX IX_Siparisler_DepoID        ON dbo.Siparisler (DepoID);
GO

/* ---------------------------------------------------------------------
   16. SiparisDetaylari
   BirimFiyat ve IndirimOrani satıra kopyalanır: iade tutarı, satışın
   yapıldığı fiyattan hesaplanır. SatirTutari PERSISTED hesaplanmış kolon.
   UQ (SiparisID, UrunID): aynı ürün siparişte tek satırda toplanır.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.SiparisDetaylari
(
    SiparisDetayID  INT            IDENTITY(1,1) NOT NULL,
    SiparisID       INT            NOT NULL,
    UrunID          INT            NOT NULL,
    Miktar          INT            NOT NULL,
    BirimFiyat      DECIMAL(18,2)  NOT NULL,
    IndirimOrani    DECIMAL(5,2)   NOT NULL CONSTRAINT DF_SiparisDetaylari_IndirimOrani DEFAULT (0),
    SatirTutari     AS CAST(ROUND(Miktar * BirimFiyat * (100 - IndirimOrani) / 100, 2) AS DECIMAL(18,2)) PERSISTED,
    CONSTRAINT PK_SiparisDetaylari              PRIMARY KEY CLUSTERED (SiparisDetayID),
    CONSTRAINT FK_SiparisDetaylari_Siparisler   FOREIGN KEY (SiparisID) REFERENCES dbo.Siparisler (SiparisID),
    CONSTRAINT FK_SiparisDetaylari_Urunler      FOREIGN KEY (UrunID)    REFERENCES dbo.Urunler (UrunID),
    CONSTRAINT UQ_SiparisDetaylari_Siparis_Urun UNIQUE (SiparisID, UrunID),     -- FK indeksi olarak da kullanılır
    CONSTRAINT CK_SiparisDetaylari_Miktar       CHECK (Miktar > 0),
    CONSTRAINT CK_SiparisDetaylari_BirimFiyat   CHECK (BirimFiyat >= 0),
    CONSTRAINT CK_SiparisDetaylari_IndirimOrani CHECK (IndirimOrani BETWEEN 0 AND 100)
);
GO
CREATE NONCLUSTERED INDEX IX_SiparisDetaylari_UrunID
    ON dbo.SiparisDetaylari (UrunID) INCLUDE (SiparisID, Miktar, SatirTutari);
GO

/* ---------------------------------------------------------------------
   17. Odemeler (bir siparişe birden çok ödeme: kısmi ödeme / tekrar deneme)
   "Ödemesi tamamlanmış" = TAMAMLANDI tutarlarının toplamı >= NetTutar
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Odemeler
(
    OdemeID       INT            IDENTITY(1,1) NOT NULL,
    SiparisID     INT            NOT NULL,
    OdemeTarihi   DATETIME2(0)   NOT NULL CONSTRAINT DF_Odemeler_OdemeTarihi DEFAULT (SYSDATETIME()),
    Tutar         DECIMAL(18,2)  NOT NULL,
    OdemeYontemi  VARCHAR(15)    NOT NULL,
    Durum         VARCHAR(15)    NOT NULL CONSTRAINT DF_Odemeler_Durum DEFAULT ('BEKLIYOR'),
    IslemRefNo    VARCHAR(50)    NULL,
    CONSTRAINT PK_Odemeler              PRIMARY KEY CLUSTERED (OdemeID),
    CONSTRAINT FK_Odemeler_Siparisler   FOREIGN KEY (SiparisID) REFERENCES dbo.Siparisler (SiparisID),
    CONSTRAINT CK_Odemeler_Tutar        CHECK (Tutar > 0),
    CONSTRAINT CK_Odemeler_OdemeYontemi CHECK (OdemeYontemi IN ('KREDI_KARTI', 'HAVALE_EFT', 'KAPIDA', 'CARI_HESAP')),
    CONSTRAINT CK_Odemeler_Durum        CHECK (Durum IN ('BEKLIYOR', 'TAMAMLANDI', 'BASARISIZ', 'IADE_EDILDI'))
);
GO
CREATE NONCLUSTERED INDEX IX_Odemeler_SiparisID ON dbo.Odemeler (SiparisID) INCLUDE (Durum, Tutar);
CREATE UNIQUE NONCLUSTERED INDEX UX_Odemeler_IslemRefNo
    ON dbo.Odemeler (IslemRefNo) WHERE IslemRefNo IS NOT NULL;
GO

/* ---------------------------------------------------------------------
   18. Kargolar (sipariş başına tek gönderi)
   "Kargoya verilmemiş" = Kargolar kaydı yok veya KargoyaVerilisTarihi NULL
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Kargolar
(
    KargoID               INT            IDENTITY(1,1) NOT NULL,
    SiparisID             INT            NOT NULL,
    KargoFirmasi          NVARCHAR(50)   NOT NULL,
    TakipNo               VARCHAR(30)    NULL,
    Durum                 VARCHAR(15)    NOT NULL CONSTRAINT DF_Kargolar_Durum       DEFAULT ('HAZIRLANIYOR'),
    KargoyaVerilisTarihi  DATETIME2(0)   NULL,
    TeslimTarihi          DATETIME2(0)   NULL,
    KargoUcreti           DECIMAL(10,2)  NOT NULL CONSTRAINT DF_Kargolar_KargoUcreti DEFAULT (0),
    CONSTRAINT PK_Kargolar             PRIMARY KEY CLUSTERED (KargoID),
    CONSTRAINT FK_Kargolar_Siparisler  FOREIGN KEY (SiparisID) REFERENCES dbo.Siparisler (SiparisID),
    CONSTRAINT UQ_Kargolar_SiparisID   UNIQUE (SiparisID),
    CONSTRAINT CK_Kargolar_Durum       CHECK (Durum IN ('HAZIRLANIYOR', 'YOLDA', 'TESLIM_EDILDI', 'IADE')),
    CONSTRAINT CK_Kargolar_KargoUcreti CHECK (KargoUcreti >= 0),
    -- Hazırlanıyor dışındaki her durumda kargoya veriliş tarihi dolu olmalı
    CONSTRAINT CK_Kargolar_DurumTarih  CHECK (Durum = 'HAZIRLANIYOR' OR KargoyaVerilisTarihi IS NOT NULL),
    CONSTRAINT CK_Kargolar_TeslimTarih CHECK (
           TeslimTarihi IS NULL
        OR (KargoyaVerilisTarihi IS NOT NULL AND TeslimTarihi >= KargoyaVerilisTarihi))
);
GO
CREATE UNIQUE NONCLUSTERED INDEX UX_Kargolar_TakipNo
    ON dbo.Kargolar (TakipNo) WHERE TakipNo IS NOT NULL;
GO

/* ---------------------------------------------------------------------
   19. Iadeler
   Stok, siparişin çıktığı depoya geri eklenir (Siparisler.DepoID).
   İade miktarı kontrolü (toplam iade <= satılan) trigger'dadır.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Iadeler
(
    IadeID          INT            IDENTITY(1,1) NOT NULL,
    SiparisDetayID  INT            NOT NULL,
    Miktar          INT            NOT NULL,
    IadeTarihi      DATETIME2(0)   NOT NULL CONSTRAINT DF_Iadeler_IadeTarihi DEFAULT (SYSDATETIME()),
    IadeNedeni      VARCHAR(20)    NOT NULL,
    Aciklama        NVARCHAR(500)  NULL,
    CalisanID       INT            NULL,
    CONSTRAINT PK_Iadeler                  PRIMARY KEY CLUSTERED (IadeID),
    CONSTRAINT FK_Iadeler_SiparisDetaylari FOREIGN KEY (SiparisDetayID) REFERENCES dbo.SiparisDetaylari (SiparisDetayID),
    CONSTRAINT FK_Iadeler_Calisanlar       FOREIGN KEY (CalisanID)      REFERENCES dbo.Calisanlar (CalisanID),
    CONSTRAINT CK_Iadeler_Miktar           CHECK (Miktar > 0),
    CONSTRAINT CK_Iadeler_IadeNedeni       CHECK (IadeNedeni IN ('HASARLI', 'KUSURLU', 'YANLIS_URUN', 'MUSTERI_VAZGECTI', 'DIGER'))
);
GO
CREATE NONCLUSTERED INDEX IX_Iadeler_SiparisDetayID ON dbo.Iadeler (SiparisDetayID) INCLUDE (Miktar);
CREATE NONCLUSTERED INDEX IX_Iadeler_IadeTarihi     ON dbo.Iadeler (IadeTarihi);
GO

/* ---------------------------------------------------------------------
   12. StokHareketleri  (FK'leri Iadeler'e bağlı olduğu için sonda)
   Miktar her zaman pozitif; yön HareketTipi'nden türetilir.
   IsaretliMiktar ile SUM(...) = Stoklar.Miktar mutabakatı yapılabilir.
   Referans bütünlüğü: satış çıkışı -> SiparisDetayID, iade girişi -> IadeID.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.StokHareketleri
(
    HareketID       BIGINT         IDENTITY(1,1) NOT NULL,
    DepoID          INT            NOT NULL,
    UrunID          INT            NOT NULL,
    HareketTipi     VARCHAR(15)    NOT NULL,
    Miktar          INT            NOT NULL,
    IsaretliMiktar  AS (CASE WHEN HareketTipi IN ('SATIS_CIKIS', 'SAYIM_EKSIK') THEN -Miktar ELSE Miktar END) PERSISTED,
    HareketTarihi   DATETIME2(3)   NOT NULL CONSTRAINT DF_StokHareketleri_HareketTarihi DEFAULT (SYSDATETIME()),
    SiparisDetayID  INT            NULL,
    IadeID          INT            NULL,
    Aciklama        NVARCHAR(250)  NULL,
    Kullanici       NVARCHAR(128)  NOT NULL CONSTRAINT DF_StokHareketleri_Kullanici DEFAULT (SUSER_SNAME()),
    CONSTRAINT PK_StokHareketleri                  PRIMARY KEY CLUSTERED (HareketID),
    CONSTRAINT FK_StokHareketleri_Stoklar          FOREIGN KEY (DepoID, UrunID)   REFERENCES dbo.Stoklar (DepoID, UrunID),
    CONSTRAINT FK_StokHareketleri_SiparisDetaylari FOREIGN KEY (SiparisDetayID)   REFERENCES dbo.SiparisDetaylari (SiparisDetayID),
    CONSTRAINT FK_StokHareketleri_Iadeler          FOREIGN KEY (IadeID)           REFERENCES dbo.Iadeler (IadeID),
    CONSTRAINT CK_StokHareketleri_HareketTipi      CHECK (HareketTipi IN ('ALIS_GIRIS', 'SATIS_CIKIS', 'IADE_GIRIS', 'SAYIM_FAZLA', 'SAYIM_EKSIK')),
    CONSTRAINT CK_StokHareketleri_Miktar           CHECK (Miktar > 0),
    CONSTRAINT CK_StokHareketleri_Referans         CHECK (
           (HareketTipi = 'SATIS_CIKIS' AND SiparisDetayID IS NOT NULL AND IadeID IS NULL)
        OR (HareketTipi = 'IADE_GIRIS'  AND IadeID IS NOT NULL)
        OR (HareketTipi IN ('ALIS_GIRIS', 'SAYIM_FAZLA', 'SAYIM_EKSIK') AND SiparisDetayID IS NULL AND IadeID IS NULL))
);
GO
CREATE NONCLUSTERED INDEX IX_StokHareketleri_Depo_Urun_Tarih
    ON dbo.StokHareketleri (DepoID, UrunID, HareketTarihi) INCLUDE (IsaretliMiktar);
CREATE NONCLUSTERED INDEX IX_StokHareketleri_SiparisDetayID
    ON dbo.StokHareketleri (SiparisDetayID) WHERE SiparisDetayID IS NOT NULL;
CREATE NONCLUSTERED INDEX IX_StokHareketleri_IadeID
    ON dbo.StokHareketleri (IadeID) WHERE IadeID IS NOT NULL;
GO

/* ---------------------------------------------------------------------
   20. FiyatGecmisi
   Canlı kullanımda trg_Urunler_FiyatDegisim tarafından doldurulur;
   örnek geçmiş kayıtlar 02_data.sql'den gelir.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.FiyatGecmisi
(
    FiyatGecmisID        BIGINT         IDENTITY(1,1) NOT NULL,
    UrunID               INT            NOT NULL,
    EskiFiyat            DECIMAL(18,2)  NOT NULL,
    YeniFiyat            DECIMAL(18,2)  NOT NULL,
    DegisimTarihi        DATETIME2(3)   NOT NULL CONSTRAINT DF_FiyatGecmisi_DegisimTarihi       DEFAULT (SYSDATETIME()),
    DegistirenKullanici  NVARCHAR(128)  NOT NULL CONSTRAINT DF_FiyatGecmisi_DegistirenKullanici DEFAULT (SUSER_SNAME()),
    CONSTRAINT PK_FiyatGecmisi          PRIMARY KEY CLUSTERED (FiyatGecmisID),
    CONSTRAINT FK_FiyatGecmisi_Urunler  FOREIGN KEY (UrunID) REFERENCES dbo.Urunler (UrunID),
    CONSTRAINT CK_FiyatGecmisi_Fiyatlar CHECK (EskiFiyat > 0 AND YeniFiyat > 0 AND EskiFiyat <> YeniFiyat)
);
GO
CREATE NONCLUSTERED INDEX IX_FiyatGecmisi_Urun_Tarih
    ON dbo.FiyatGecmisi (UrunID, DegisimTarihi DESC) INCLUDE (EskiFiyat, YeniFiyat);
GO

/* ---------------------------------------------------------------------
   Doğrulama
   --------------------------------------------------------------------- */
DECLARE @TabloSayisi INT = (SELECT COUNT(*) FROM sys.tables WHERE is_ms_shipped = 0);
IF @TabloSayisi <> 20
    THROW 50000, N'Şema doğrulaması başarısız: 20 tablo bekleniyordu.', 1;

SELECT  t.name                                                   AS Tablo,
        (SELECT COUNT(*) FROM sys.foreign_keys       f WHERE f.parent_object_id = t.object_id) AS FK,
        (SELECT COUNT(*) FROM sys.check_constraints  c WHERE c.parent_object_id = t.object_id) AS [CHECK],
        (SELECT COUNT(*) FROM sys.default_constraints d WHERE d.parent_object_id = t.object_id) AS [DEFAULT],
        (SELECT COUNT(*) FROM sys.indexes            i WHERE i.object_id = t.object_id AND i.index_id > 0) AS Indeks
FROM    sys.tables t
ORDER BY t.name;

PRINT N'01_schema.sql tamamlandı: 20 tablo oluşturuldu.';
GO
