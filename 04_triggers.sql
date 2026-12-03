/* =====================================================================
   04_triggers.sql  -  Trigger'lar
     - trg_Urunler_FiyatDegisim     : Fiyat değişimlerini FiyatGecmisi'ne loglar
     - trg_Iadeler_StokIade         : İadeyi doğrular, stoğa geri ekler, hareket yazar
     - trg_Iadeler_Degistirilemez   : İade kaydının Miktar/satır değişikliğini engeller
     - trg_Iadeler_SilmeEngeli      : İade kaydının silinmesini engeller
                                      (ikisi de stok defteri tutarlılığı için)

   Ortak ilkeler
   - Trigger'lar satır başına değil İFADE başına bir kez çalışır;
     inserted/deleted tabloları set-based işlenir (çok satırlı işlemler doğru çalışır).
   - Kullanıcı bilgisi: uygulama tek servis login'i ile bağlanıyorsa gerçek
     kullanıcı SESSION_CONTEXT ile iletilir:
         EXEC sp_set_session_context @key = N'Kullanici', @value = N'ayse.koc';
     Yoksa ORIGINAL_LOGIN() (EXECUTE AS ile değişmez) kullanılır.
   - Trigger içinde THROW, tetikleyen ifadeyi ve içinde bulunduğu
     transaction'ı geri alır.

   Hata kodları
     50201 İade miktarı satılan miktarı aşıyor
     50202 İptal edilmiş siparişe iade
     50203 İade kaydı değiştirilemez / silinemez
   ===================================================================== */
USE SatisStokDB;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ---------------------------------------------------------------------
   trg_Urunler_FiyatDegisim
   - UrunID IDENTITY olduğundan UPDATE ile değiştirilemez; inserted/deleted
     eşleştirmesi UrunID üzerinden güvenlidir.
   - UPDATE(BirimFiyat) yalnızca kolonun SET listesinde olduğunu söyler,
     değerin değiştiğini değil. Asıl filtre: i.BirimFiyat <> d.BirimFiyat
     (BirimFiyat NOT NULL olduğundan <> karşılaştırması NULL açısından güvenlidir).
   - Tek ifadedeki tüm değişiklikler aynı zaman damgasını alır.
   --------------------------------------------------------------------- */
CREATE OR ALTER TRIGGER dbo.trg_Urunler_FiyatDegisim
ON dbo.Urunler
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT UPDATE(BirimFiyat) RETURN;               -- Fiyat kolonu SET listesinde yoksa ucuz çıkış
    IF NOT EXISTS (SELECT 1 FROM inserted) RETURN;  -- 0 satırlık UPDATE

    DECLARE @Simdi     DATETIME2(3)  = SYSDATETIME();
    DECLARE @Kullanici NVARCHAR(128) = COALESCE(CAST(SESSION_CONTEXT(N'Kullanici') AS NVARCHAR(128)), ORIGINAL_LOGIN());

    INSERT dbo.FiyatGecmisi (UrunID, EskiFiyat, YeniFiyat, DegisimTarihi, DegistirenKullanici)
    SELECT i.UrunID, d.BirimFiyat, i.BirimFiyat, @Simdi, @Kullanici
    FROM   inserted i
    JOIN   deleted  d ON d.UrunID = i.UrunID
    WHERE  i.BirimFiyat <> d.BirimFiyat;
END
GO

/* ---------------------------------------------------------------------
   trg_Iadeler_StokIade
   1. İlgili SiparisDetaylari satırları UPDLOCK ile kilitlenir (SiparisDetayID
      sırasıyla). Aynı satıra eşzamanlı iki iade sıraya girer; RCSI altında
      birbirini görmeden kontrolü geçemez.
   2. İptal edilmiş siparişe iade engellenir.
   3. Kümülatif kontrol: (önceki + bu ifadedeki) iadeler toplamı <= satılan.
      AFTER trigger'da yeni satırlar tabloda olduğundan SUM ikisini de kapsar;
      aynı INSERT içinde aynı satıra birden çok iade de yakalanır.
   4. Stok artışı önce (DepoID, UrunID) bazında TOPLANIR. UPDATE...FROM'da
      aynı hedef satıra birden çok kaynak satır eşleşirse yalnızca biri
      uygulanır; toplamadan yapılırsa çok satırlı iadede stok eksik artar.
   5. Her iade kaydı için bir IADE_GIRIS hareketi (IadeID referansıyla).
      Hareket tarihi = stoğa giriş anı (SYSDATETIME); iş tarihi Iadeler.IadeTarihi'ndedir.
   Depo: siparişin çıktığı depo (Siparisler.DepoID).
   --------------------------------------------------------------------- */
CREATE OR ALTER TRIGGER dbo.trg_Iadeler_StokIade
ON dbo.Iadeler
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM inserted) RETURN;

    DECLARE @Simdi     DATETIME2(3)  = SYSDATETIME();
    DECLARE @Kullanici NVARCHAR(128) = COALESCE(CAST(SESSION_CONTEXT(N'Kullanici') AS NVARCHAR(128)), ORIGINAL_LOGIN());
    DECLARE @Liste     NVARCHAR(MAX);
    DECLARE @Hata      NVARCHAR(2048);

    DECLARE @Satirlar TABLE
    (
        SiparisDetayID  INT          NOT NULL PRIMARY KEY CLUSTERED,
        SatilanMiktar   INT          NOT NULL,
        UrunID          INT          NOT NULL,
        DepoID          INT          NOT NULL,
        SiparisID       INT          NOT NULL,
        SiparisDurum    VARCHAR(20)  NOT NULL
    );

    DECLARE @StokArtis TABLE
    (
        DepoID  INT NOT NULL,
        UrunID  INT NOT NULL,
        Miktar  INT NOT NULL,
        PRIMARY KEY CLUSTERED (DepoID, UrunID)
    );

    /* 1. Sipariş satırlarını kilitle ve sipariş bilgisini al */
    INSERT @Satirlar (SiparisDetayID, SatilanMiktar, UrunID, DepoID, SiparisID, SiparisDurum)
    SELECT sd.SiparisDetayID, sd.Miktar, sd.UrunID, s.DepoID, s.SiparisID, s.Durum
    FROM  (SELECT DISTINCT SiparisDetayID FROM inserted) x
    JOIN   dbo.SiparisDetaylari sd WITH (UPDLOCK, ROWLOCK) ON sd.SiparisDetayID = x.SiparisDetayID
    JOIN   dbo.Siparisler       s                          ON s.SiparisID       = sd.SiparisID
    ORDER BY sd.SiparisDetayID
    OPTION (FORCE ORDER);

    /* 2. İptal edilmiş sipariş */
    IF EXISTS (SELECT 1 FROM @Satirlar WHERE SiparisDurum = 'IPTAL')
    BEGIN
        SELECT @Liste = STRING_AGG(CAST(SiparisID AS NVARCHAR(MAX)), N', ') WITHIN GROUP (ORDER BY SiparisID)
        FROM  (SELECT DISTINCT SiparisID FROM @Satirlar WHERE SiparisDurum = 'IPTAL') t;

        SET @Hata = LEFT(CONCAT(N'İptal edilmiş siparişlere iade yapılamaz. SiparisID: ', @Liste), 2048);
        THROW 50202, @Hata, 1;
    END

    /* 3. Kümülatif iade kontrolü
          Kilit alındıktan sonra çalışan ayrı bir ifade olduğundan en güncel
          commit'li veriyi görür; READCOMMITTEDLOCK bunu açıkça garanti eder. */
    SELECT @Liste = STRING_AGG(CAST(CONCAT(N'SiparisDetayID ', r.SiparisDetayID, N' (', u.UrunKodu, N'): satılan ',
                                           r.SatilanMiktar, N', toplam iade ', t.ToplamIade,
                                           N', fazla ', t.ToplamIade - r.SatilanMiktar) AS NVARCHAR(MAX)), N'; ')
                    WITHIN GROUP (ORDER BY r.SiparisDetayID)
    FROM   @Satirlar r
    JOIN   dbo.Urunler u ON u.UrunID = r.UrunID
    CROSS APPLY (SELECT SUM(i.Miktar) AS ToplamIade
                 FROM   dbo.Iadeler i WITH (READCOMMITTEDLOCK)
                 WHERE  i.SiparisDetayID = r.SiparisDetayID) t
    WHERE  t.ToplamIade > r.SatilanMiktar;

    IF @Liste IS NOT NULL
    BEGIN
        SET @Hata = LEFT(CONCAT(N'İade miktarı satılan miktarı aşıyor. ', @Liste), 2048);
        THROW 50201, @Hata, 1;
    END

    /* 4. Stoğa geri ekle: önce (DepoID, UrunID) bazında topla */
    INSERT @StokArtis (DepoID, UrunID, Miktar)
    SELECT r.DepoID, r.UrunID, SUM(i.Miktar)
    FROM   inserted i
    JOIN   @Satirlar r ON r.SiparisDetayID = i.SiparisDetayID
    GROUP BY r.DepoID, r.UrunID;

    -- Savunma: satış bu depodan yapıldığı için stok satırı normalde vardır.
    INSERT dbo.Stoklar (DepoID, UrunID, Miktar, SonGuncelleme)
    SELECT a.DepoID, a.UrunID, 0, @Simdi
    FROM   @StokArtis a
    WHERE  NOT EXISTS (SELECT 1 FROM dbo.Stoklar s WITH (UPDLOCK, HOLDLOCK)
                       WHERE s.DepoID = a.DepoID AND s.UrunID = a.UrunID);

    UPDATE s
    SET    Miktar        = s.Miktar + a.Miktar,
           SonGuncelleme = @Simdi
    FROM   dbo.Stoklar s
    JOIN   @StokArtis a ON a.DepoID = s.DepoID AND a.UrunID = s.UrunID;

    /* 5. Stok giriş hareketleri (iade başına bir hareket) */
    INSERT dbo.StokHareketleri (DepoID, UrunID, HareketTipi, Miktar, HareketTarihi, IadeID, Aciklama, Kullanici)
    SELECT r.DepoID, r.UrunID, 'IADE_GIRIS', i.Miktar, @Simdi, i.IadeID,
           CONCAT(N'İade #', i.IadeID, N' / Sipariş #', r.SiparisID, N' / ', i.IadeNedeni),
           @Kullanici
    FROM   inserted i
    JOIN   @Satirlar r ON r.SiparisDetayID = i.SiparisDetayID;
END
GO

/* ---------------------------------------------------------------------
   trg_Iadeler_Degistirilemez  (AFTER UPDATE)
   İade, stoğu etkilemiş bir defter kaydıdır. Miktar veya SiparisDetayID
   değişirse Stoklar/StokHareketleri ile tutarsızlık oluşur; bu engellenir.
   Aciklama, IadeNedeni gibi bilgi alanları güncellenebilir. Hatalı iade,
   stok düzeltme hareketiyle (SAYIM_EKSIK) ele alınır.
   --------------------------------------------------------------------- */
CREATE OR ALTER TRIGGER dbo.trg_Iadeler_Degistirilemez
ON dbo.Iadeler
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM inserted) RETURN;

    -- Stoğu etkileyen kolonlar değer bazında değişmiş mi?
    IF EXISTS (SELECT 1
               FROM   inserted i
               JOIN   deleted  d ON d.IadeID = i.IadeID
               WHERE  i.Miktar <> d.Miktar OR i.SiparisDetayID <> d.SiparisDetayID)
        THROW 50203, N'İade kaydının Miktar veya SiparisDetayID alanı değiştirilemez.', 1;
END
GO

/* ---------------------------------------------------------------------
   trg_Iadeler_SilmeEngeli  (INSTEAD OF DELETE)
   Neden AFTER değil de INSTEAD OF?
   SQL Server constraint'leri (FK dahil) AFTER trigger'dan ÖNCE denetler.
   Her iadenin StokHareketleri'nde FK ile bağlı bir hareketi olduğundan
   DELETE, AFTER trigger çalışmadan FK hatasıyla (547) reddedilir ve
   kullanıcı teknik bir mesaj görür. INSTEAD OF trigger constraint'lerden
   önce çalıştığı için anlamlı hata (50203) kullanıcıya ulaşır.
   Tetikleyen DELETE hiçbir satırı silmez.
   --------------------------------------------------------------------- */
CREATE OR ALTER TRIGGER dbo.trg_Iadeler_SilmeEngeli
ON dbo.Iadeler
INSTEAD OF DELETE
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM deleted) RETURN;

    THROW 50203, N'İade kayıtları silinemez. Düzeltme için stok düzeltme hareketi (SAYIM_EKSIK) kullanın.', 1;
END
GO

PRINT N'04_triggers.sql tamamlandı.';
GO
