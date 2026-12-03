/* =====================================================================
   03_sp.sql  -  Sipariş oluşturma
   Nesneler
     - dbo.SiparisUrunListesi        : Table-Valued Parameter tipi
     - dbo.fn_MusteriIndirimOrani    : Müşteri bazlı indirim kuralı (inline TVF)
     - dbo.sp_SiparisOlustur         : Ana SP (TVP)
     - dbo.sp_SiparisOlusturJson     : JSON sarmalayıcı (ana SP'yi çağırır)

   İndirim kuralı
     Segment oranı : STANDART %0, SILVER %3, GOLD %5, PLATINUM %8
     Sadakat       : Son 12 ayda iptal edilmemiş 10+ siparişi varsa +%2
     Üst sınır     : %10
     İndirim sipariş satırlarına kopyalanır (iade tutarları buna göre hesaplanır).

   Hata kodları
     50100 Parametre / liste hatası      50104 Adres müşteriye ait değil veya pasif
     50101 Stok yetersiz                 50105 Depo bulunamadı veya pasif
     50102 Ürün bulunamadı veya pasif    50106 Çalışan bulunamadı veya pasif
     50103 Müşteri bulunamadı veya pasif

   Kilitleme stratejisi (özet; ayrıntı README_DETAYLI.md'de)
     1. Stok satırları transaction içinde UPDLOCK + HOLDLOCK + ROWLOCK ile
        okunur. Aynı satırı isteyen ikinci oturum, ilki bitene kadar bekler
        ve ardından güncel miktarı görür (RCSI açık olsa bile kilitli okuma
        son commit edilmiş veriyi okur). UPDLOCK, S->X dönüşüm deadlock'unu da
        önler; HOLDLOCK, stok satırı olmayan ürünün anahtar aralığını kilitler.
     2. Kilitler her zaman UrunID sırasıyla alınır (LOOP JOIN + FORCE ORDER,
        kümelenmiş anahtar sırası) -> çapraz bekleme / deadlock oluşmaz.
     3. Derinlemesine savunma: stok UPDATE'i "Miktar >= talep" koşuluyla
        yapılır, etkilenen satır sayısı kontrol edilir; son katman
        CK_Stoklar_Miktar (Miktar >= 0).
   ===================================================================== */
USE SatisStokDB;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- Tekrar çalıştırılabilirlik: tipe bağımlı prosedürler önce kaldırılır.
DROP PROCEDURE IF EXISTS dbo.sp_SiparisOlusturJson;
DROP PROCEDURE IF EXISTS dbo.sp_SiparisOlustur;
DROP TYPE      IF EXISTS dbo.SiparisUrunListesi;
GO

/* ---------------------------------------------------------------------
   TVP tipi. Aynı UrunID birden fazla satırda gelebilir; SP birleştirir.
   --------------------------------------------------------------------- */
CREATE TYPE dbo.SiparisUrunListesi AS TABLE
(
    UrunID  INT NOT NULL,
    Miktar  INT NOT NULL CHECK (Miktar > 0)
);
GO

/* ---------------------------------------------------------------------
   İndirim kuralı. Inline TVF: sorguya gömülür, skaler UDF maliyeti yok.
   Sipariş sayımı IX_Siparisler_Musteri_Tarih (MusteriID, SiparisTarihi) üzerinden seek eder.
   --------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION dbo.fn_MusteriIndirimOrani
(
    @MusteriID  INT,
    @Tarih      DATETIME2(0)
)
RETURNS TABLE
AS
RETURN
(
    SELECT  CAST(CASE WHEN seg.Oran + sad.Bonus > 10 THEN 10
                      ELSE seg.Oran + sad.Bonus END AS DECIMAL(5,2)) AS IndirimOrani,
            m.Segment,
            seg.Oran          AS SegmentOrani,
            sad.Bonus         AS SadakatBonusu,
            sad.SiparisSayisi AS Son12AySiparisSayisi
    FROM    dbo.Musteriler m
    CROSS APPLY (SELECT CASE m.Segment
                            WHEN 'SILVER'   THEN 3
                            WHEN 'GOLD'     THEN 5
                            WHEN 'PLATINUM' THEN 8
                            ELSE 0
                        END AS Oran) seg
    CROSS APPLY (SELECT COUNT(*) AS SiparisSayisi,
                        CASE WHEN COUNT(*) >= 10 THEN 2 ELSE 0 END AS Bonus
                 FROM   dbo.Siparisler s
                 WHERE  s.MusteriID      =  m.MusteriID
                   AND  s.Durum          <> 'IPTAL'
                   AND  s.SiparisTarihi  >= DATEADD(MONTH, -12, @Tarih)
                   AND  s.SiparisTarihi  <  @Tarih) sad
    WHERE   m.MusteriID = @MusteriID
);
GO

/* ---------------------------------------------------------------------
   sp_SiparisOlustur
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.sp_SiparisOlustur
    @MusteriID  INT,
    @AdresID    INT,
    @DepoID     INT,
    @CalisanID  INT,
    @Urunler    dbo.SiparisUrunListesi READONLY,
    @SiparisID  INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;      -- Çalışma zamanı hatasında (istemci zaman aşımı dahil) transaction'ın tamamı geri alınır; yarım iş kalmaz.

    SET @SiparisID = NULL;

    DECLARE @Simdi          DATETIME2(0) = SYSDATETIME();
    DECLARE @Hata           NVARCHAR(2048);
    DECLARE @Liste          NVARCHAR(MAX);
    DECLARE @DepoKodu       VARCHAR(10);
    DECLARE @IndirimOrani   DECIMAL(5,2);
    DECLARE @YeniSiparisID  INT;
    DECLARE @KalemSayisi    INT;
    DECLARE @Guncellenen    INT;

    DECLARE @Kalemler   TABLE (UrunID INT NOT NULL PRIMARY KEY CLUSTERED, Miktar INT NOT NULL);
    DECLARE @StokDurumu TABLE (UrunID INT NOT NULL PRIMARY KEY CLUSTERED, Talep INT NOT NULL, Mevcut INT NOT NULL);
    DECLARE @Detaylar   TABLE (SiparisDetayID INT NOT NULL PRIMARY KEY, UrunID INT NOT NULL, Miktar INT NOT NULL);

    BEGIN TRY
        /* ============================================================
           1. Doğrulamalar (transaction dışında: kilit tutmadan)
           ============================================================ */
        IF @MusteriID IS NULL OR @AdresID IS NULL OR @DepoID IS NULL OR @CalisanID IS NULL
            THROW 50100, N'MusteriID, AdresID, DepoID ve CalisanID zorunludur.', 1;

        -- Aynı ürün birden fazla satırda geldiyse birleştir.
        INSERT @Kalemler (UrunID, Miktar)
        SELECT UrunID, SUM(Miktar)
        FROM   @Urunler
        GROUP BY UrunID;

        SET @KalemSayisi = @@ROWCOUNT;

        IF @KalemSayisi = 0
            THROW 50100, N'Ürün listesi boş olamaz.', 1;

        IF NOT EXISTS (SELECT 1 FROM dbo.Musteriler WHERE MusteriID = @MusteriID AND AktifMi = 1)
        BEGIN
            SET @Hata = CONCAT(N'Müşteri bulunamadı veya pasif. MusteriID: ', @MusteriID);
            THROW 50103, @Hata, 1;
        END

        IF NOT EXISTS (SELECT 1 FROM dbo.MusteriAdresleri
                       WHERE AdresID = @AdresID AND MusteriID = @MusteriID AND AktifMi = 1)
        BEGIN
            SET @Hata = CONCAT(N'Adres bu müşteriye ait değil veya pasif. MusteriID: ', @MusteriID, N', AdresID: ', @AdresID);
            THROW 50104, @Hata, 1;
        END

        SELECT @DepoKodu = DepoKodu FROM dbo.Depolar WHERE DepoID = @DepoID AND AktifMi = 1;
        IF @DepoKodu IS NULL
        BEGIN
            SET @Hata = CONCAT(N'Depo bulunamadı veya pasif. DepoID: ', @DepoID);
            THROW 50105, @Hata, 1;
        END

        IF NOT EXISTS (SELECT 1 FROM dbo.Calisanlar WHERE CalisanID = @CalisanID AND AktifMi = 1)
        BEGIN
            SET @Hata = CONCAT(N'Çalışan bulunamadı veya pasif. CalisanID: ', @CalisanID);
            THROW 50106, @Hata, 1;
        END

        SELECT @Liste = STRING_AGG(CAST(CASE WHEN u.UrunID IS NULL
                                             THEN CONCAT(N'UrunID ', k.UrunID, N' (bulunamadı)')
                                             ELSE CONCAT(u.UrunKodu, N' (pasif)') END AS NVARCHAR(MAX)), N', ')
                        WITHIN GROUP (ORDER BY k.UrunID)
        FROM   @Kalemler k
        LEFT JOIN dbo.Urunler u ON u.UrunID = k.UrunID
        WHERE  u.UrunID IS NULL OR u.AktifMi = 0;

        IF @Liste IS NOT NULL
        BEGIN
            SET @Hata = LEFT(CONCAT(N'Sipariş verilemeyen ürünler: ', @Liste), 2048);
            THROW 50102, @Hata, 1;
        END

        /* ============================================================
           2. Transaction
           ============================================================ */
        BEGIN TRANSACTION;

        /* 2a. Stok satırlarını UrunID sırasıyla kilitle ve oku.
               - @Kalemler kümelenmiş PK (UrunID) sırasıyla taranır,
                 her ürün için Stoklar PK'sinde (DepoID, UrunID) seek yapılır.
               - FORCE ORDER + LOOP JOIN bu sırayı plan seviyesinde sabitler. */
        INSERT @StokDurumu (UrunID, Talep, Mevcut)
        SELECT k.UrunID, k.Miktar, ISNULL(s.Miktar, 0)
        FROM   @Kalemler k
        LEFT JOIN dbo.Stoklar s WITH (UPDLOCK, HOLDLOCK, ROWLOCK)
               ON s.DepoID = @DepoID
              AND s.UrunID = k.UrunID
        OPTION (LOOP JOIN, FORCE ORDER);

        /* 2b. Stok yeterliliği: eksik olan TÜM ürünler tek mesajda */
        IF EXISTS (SELECT 1 FROM @StokDurumu WHERE Mevcut < Talep)
        BEGIN
            SELECT @Liste = STRING_AGG(CAST(CONCAT(u.UrunKodu, N' ', u.UrunAdi,
                                                   N' [talep: ', sd.Talep,
                                                   N', mevcut: ', sd.Mevcut,
                                                   N', eksik: ', sd.Talep - sd.Mevcut, N']') AS NVARCHAR(MAX)), N'; ')
                            WITHIN GROUP (ORDER BY sd.UrunID)
            FROM   @StokDurumu sd
            JOIN   dbo.Urunler u ON u.UrunID = sd.UrunID
            WHERE  sd.Mevcut < sd.Talep;

            SET @Hata = LEFT(CONCAT(N'Stok yetersiz (Depo: ', @DepoKodu, N'). Eksik ürünler: ', @Liste), 2048);
            THROW 50101, @Hata, 1;
        END

        /* 2c. Müşteri indirimi */
        SELECT @IndirimOrani = IndirimOrani
        FROM   dbo.fn_MusteriIndirimOrani(@MusteriID, @Simdi);

        /* 2d. Sipariş başlığı */
        INSERT dbo.Siparisler (MusteriID, AdresID, DepoID, CalisanID, SiparisTarihi, Durum, IndirimOrani)
        VALUES (@MusteriID, @AdresID, @DepoID, @CalisanID, @Simdi, 'OLUSTURULDU', ISNULL(@IndirimOrani, 0));

        SET @YeniSiparisID = SCOPE_IDENTITY();

        /* 2e. Sipariş satırları: fiyat = ürünün güncel fiyatı */
        INSERT dbo.SiparisDetaylari (SiparisID, UrunID, Miktar, BirimFiyat, IndirimOrani)
        OUTPUT inserted.SiparisDetayID, inserted.UrunID, inserted.Miktar
          INTO @Detaylar (SiparisDetayID, UrunID, Miktar)
        SELECT @YeniSiparisID, k.UrunID, k.Miktar, u.BirimFiyat, ISNULL(@IndirimOrani, 0)
        FROM   @Kalemler k
        JOIN   dbo.Urunler u ON u.UrunID = k.UrunID;

        /* 2f. Başlık tutarları satırlardaki PERSISTED kolondan (yuvarlama farkı olmaz) */
        UPDATE s
        SET    BrutTutar     = t.Brut,
               IndirimTutari = t.Brut - t.Net,
               NetTutar      = t.Net
        FROM   dbo.Siparisler s
        CROSS APPLY (SELECT SUM(d.Miktar * d.BirimFiyat) AS Brut,
                            SUM(d.SatirTutari)          AS Net
                     FROM   dbo.SiparisDetaylari d
                     WHERE  d.SiparisID = s.SiparisID) t
        WHERE  s.SiparisID = @YeniSiparisID;

        /* 2g. Stoktan düş (kilitler zaten bizde; koşul ikinci savunma hattı) */
        UPDATE s
        SET    Miktar        = s.Miktar - k.Miktar,
               SonGuncelleme = SYSDATETIME()
        FROM   dbo.Stoklar s
        JOIN   @Kalemler k ON k.UrunID = s.UrunID
        WHERE  s.DepoID = @DepoID
          AND  s.Miktar >= k.Miktar;

        SET @Guncellenen = @@ROWCOUNT;

        IF @Guncellenen <> @KalemSayisi
            THROW 50101, N'Stok güncellemesi sırasında tutarsızlık tespit edildi; işlem geri alındı.', 1;

        /* 2h. Stok çıkış hareketleri */
        INSERT dbo.StokHareketleri (DepoID, UrunID, HareketTipi, Miktar, HareketTarihi, SiparisDetayID, Aciklama)
        SELECT @DepoID, d.UrunID, 'SATIS_CIKIS', d.Miktar, @Simdi, d.SiparisDetayID,
               CONCAT(N'Sipariş #', @YeniSiparisID)
        FROM   @Detaylar d;

        COMMIT TRANSACTION;

        SET @SiparisID = @YeniSiparisID;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        SET @SiparisID = NULL;
        THROW;      -- Orijinal hata numarası ve mesajıyla çağırana iletilir.
    END CATCH
END
GO

/* ---------------------------------------------------------------------
   sp_SiparisOlusturJson
   @UrunlerJson örneği: [{"UrunID":22,"Miktar":10},{"UrunID":23,"Miktar":5}]
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.sp_SiparisOlusturJson
    @MusteriID    INT,
    @AdresID      INT,
    @DepoID       INT,
    @CalisanID    INT,
    @UrunlerJson  NVARCHAR(MAX),
    @SiparisID    INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    SET @SiparisID = NULL;

    IF @UrunlerJson IS NULL OR ISJSON(@UrunlerJson) = 0 OR LEFT(LTRIM(@UrunlerJson), 1) <> N'['
        THROW 50100, N'UrunlerJson geçerli bir JSON dizisi olmalıdır. Örnek: [{"UrunID":1,"Miktar":2}]', 1;

    DECLARE @Ham TABLE (Sira INT NOT NULL, UrunID INT NULL, Miktar INT NULL);

    -- Nesne olmayan elemanlar (type <> 5) ve tamsayıya çevrilemeyen değerler NULL olur -> aşağıda raporlanır.
    INSERT @Ham (Sira, UrunID, Miktar)
    SELECT CAST(j.[key] AS INT),
           CASE WHEN j.[type] = 5 THEN TRY_CAST(JSON_VALUE(j.[value], '$.UrunID') AS INT) END,
           CASE WHEN j.[type] = 5 THEN TRY_CAST(JSON_VALUE(j.[value], '$.Miktar') AS INT) END
    FROM   OPENJSON(@UrunlerJson) j;

    IF NOT EXISTS (SELECT 1 FROM @Ham)
        THROW 50100, N'Ürün listesi boş olamaz.', 1;

    IF EXISTS (SELECT 1 FROM @Ham WHERE UrunID IS NULL OR Miktar IS NULL OR Miktar <= 0)
    BEGIN
        DECLARE @Hata NVARCHAR(2048) =
            LEFT(CONCAT(N'JSON içinde geçersiz satır(lar) (0 tabanlı sıra): ',
                        (SELECT STRING_AGG(CAST(Sira AS NVARCHAR(10)), N', ') WITHIN GROUP (ORDER BY Sira)
                         FROM @Ham WHERE UrunID IS NULL OR Miktar IS NULL OR Miktar <= 0),
                        N'. Her satırda pozitif "UrunID" ve "Miktar" olmalıdır.'), 2048);
        THROW 50100, @Hata, 1;
    END

    DECLARE @Urunler dbo.SiparisUrunListesi;
    INSERT @Urunler (UrunID, Miktar) SELECT UrunID, Miktar FROM @Ham;

    EXEC dbo.sp_SiparisOlustur
         @MusteriID = @MusteriID,
         @AdresID   = @AdresID,
         @DepoID    = @DepoID,
         @CalisanID = @CalisanID,
         @Urunler   = @Urunler,
         @SiparisID = @SiparisID OUTPUT;
END
GO

PRINT N'03_sp.sql tamamlandı.';
GO
