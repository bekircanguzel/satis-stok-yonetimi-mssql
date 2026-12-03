/* =====================================================================
   test_04_triggers.sql  -  Trigger testleri
   Her test ROLLBACK ile geri alınır ya da hata nedeniyle hiçbir şey
   yazılmaz; veritabanı kirlenmez. Messages sekmesinde BASARILI / HATALI.
   ===================================================================== */
USE SatisStokDB;
GO
SET NOCOUNT ON;
GO

/* ---------------------------------------------------------------------
   Test 1: Çok satırlı fiyat UPDATE'i
   3 ürün güncellenir: 1 ve 3'ün fiyatı değişir, 2'ninki aynı kalır.
   Beklenen: yalnızca 2 log satırı, doğru eski/yeni fiyat,
             kullanıcı = SESSION_CONTEXT'teki değer.
   --------------------------------------------------------------------- */
DECLARE @Eski1 DECIMAL(18,2) = (SELECT BirimFiyat FROM dbo.Urunler WHERE UrunID = 1);
DECLARE @Eski3 DECIMAL(18,2) = (SELECT BirimFiyat FROM dbo.Urunler WHERE UrunID = 3);
DECLARE @OnceLog INT = (SELECT COUNT(*) FROM dbo.FiyatGecmisi);

EXEC sp_set_session_context @key = N'Kullanici', @value = N'test.kullanici';

BEGIN TRANSACTION;
    UPDATE dbo.Urunler
    SET    BirimFiyat = CASE UrunID WHEN 1 THEN BirimFiyat + 1000
                                    WHEN 2 THEN BirimFiyat          -- değişmiyor
                                    WHEN 3 THEN BirimFiyat - 500 END
    WHERE  UrunID IN (1, 2, 3);

    SELECT N'Test 1' AS Bilgi, UrunID, EskiFiyat, YeniFiyat, DegisimTarihi, DegistirenKullanici
    FROM   dbo.FiyatGecmisi
    WHERE  DegistirenKullanici = N'test.kullanici';

    IF  (SELECT COUNT(*) FROM dbo.FiyatGecmisi) = @OnceLog + 2
    AND EXISTS (SELECT 1 FROM dbo.FiyatGecmisi WHERE UrunID = 1 AND EskiFiyat = @Eski1 AND YeniFiyat = @Eski1 + 1000 AND DegistirenKullanici = N'test.kullanici')
    AND EXISTS (SELECT 1 FROM dbo.FiyatGecmisi WHERE UrunID = 3 AND EskiFiyat = @Eski3 AND YeniFiyat = @Eski3 - 500  AND DegistirenKullanici = N'test.kullanici')
    AND NOT EXISTS (SELECT 1 FROM dbo.FiyatGecmisi WHERE UrunID = 2 AND DegistirenKullanici = N'test.kullanici')
        PRINT N'Test 1 (çok satırlı fiyat değişimi)        : BASARILI';
    ELSE
        PRINT N'Test 1 (çok satırlı fiyat değişimi)        : HATALI';
ROLLBACK TRANSACTION;

EXEC sp_set_session_context @key = N'Kullanici', @value = NULL;
GO

/* ---------------------------------------------------------------------
   Test 2: Fiyatı değişmeyen UPDATE'ler loglanmaz
   (a) Tüm ürünlerde BirimFiyat = BirimFiyat   (b) Yalnızca UrunAdi değişir
   --------------------------------------------------------------------- */
DECLARE @OnceLog INT = (SELECT COUNT(*) FROM dbo.FiyatGecmisi);

BEGIN TRANSACTION;
    UPDATE dbo.Urunler SET BirimFiyat = BirimFiyat;
    UPDATE dbo.Urunler SET UrunAdi = UrunAdi + N' ' WHERE UrunID = 5;

    IF (SELECT COUNT(*) FROM dbo.FiyatGecmisi) = @OnceLog
        PRINT N'Test 2 (değişmeyen fiyat loglanmaz)        : BASARILI';
    ELSE
        PRINT N'Test 2 (değişmeyen fiyat loglanmaz)        : HATALI';
ROLLBACK TRANSACTION;
GO

/* ---------------------------------------------------------------------
   Test 3: Tek INSERT ile çok satırlı geçerli iade
   L1 ve L2: aynı depo + aynı ürün, farklı siparişler, daha önce iade yok.
   INSERT: L1 için 1+1, L2 için 1 adet (3 satır).
   Beklenen: o depo/ürün stoğu +3 (UPDATE...FROM tuzağı yok),
             3 IADE_GIRIS hareketi, mutabakat tutar.
   --------------------------------------------------------------------- */
DECLARE @L1 INT, @L2 INT, @Depo INT, @Urun INT, @OnceStok INT;

SELECT TOP (1) @L1 = a.SiparisDetayID, @L2 = b.SiparisDetayID, @Depo = sa.DepoID, @Urun = a.UrunID
FROM   dbo.SiparisDetaylari a
JOIN   dbo.Siparisler sa ON sa.SiparisID = a.SiparisID AND sa.Durum = 'TESLIM_EDILDI'
JOIN   dbo.SiparisDetaylari b ON b.UrunID = a.UrunID AND b.SiparisDetayID > a.SiparisDetayID
JOIN   dbo.Siparisler sb ON sb.SiparisID = b.SiparisID AND sb.Durum = 'TESLIM_EDILDI' AND sb.DepoID = sa.DepoID
WHERE  a.Miktar >= 2
  AND  NOT EXISTS (SELECT 1 FROM dbo.Iadeler i WHERE i.SiparisDetayID IN (a.SiparisDetayID, b.SiparisDetayID))
ORDER BY a.SiparisDetayID;

SELECT @OnceStok = Miktar FROM dbo.Stoklar WHERE DepoID = @Depo AND UrunID = @Urun;

BEGIN TRANSACTION;
    INSERT dbo.Iadeler (SiparisDetayID, Miktar, IadeNedeni, Aciklama, CalisanID)
    VALUES (@L1, 1, 'HASARLI', N'Test 3 - L1 a', 24),
           (@L1, 1, 'KUSURLU', N'Test 3 - L1 b', 24),
           (@L2, 1, 'DIGER',   N'Test 3 - L2',   24);

    SELECT N'Test 3' AS Bilgi, @L1 AS L1, @L2 AS L2, @Depo AS DepoID, @Urun AS UrunID,
           @OnceStok AS OnceStok,
           (SELECT Miktar FROM dbo.Stoklar WHERE DepoID = @Depo AND UrunID = @Urun) AS SonraStok;

    IF  (SELECT Miktar FROM dbo.Stoklar WHERE DepoID = @Depo AND UrunID = @Urun) = @OnceStok + 3
    AND (SELECT COUNT(*) FROM dbo.StokHareketleri h JOIN dbo.Iadeler i ON i.IadeID = h.IadeID
         WHERE i.SiparisDetayID IN (@L1, @L2) AND h.HareketTipi = 'IADE_GIRIS' AND h.DepoID = @Depo) = 3
    AND NOT EXISTS (SELECT 1 FROM dbo.Stoklar st
                    LEFT JOIN (SELECT DepoID, UrunID, SUM(IsaretliMiktar) AS T FROM dbo.StokHareketleri GROUP BY DepoID, UrunID) h
                      ON h.DepoID = st.DepoID AND h.UrunID = st.UrunID
                    WHERE st.Miktar <> ISNULL(h.T, 0))
        PRINT N'Test 3 (çok satırlı geçerli iade)          : BASARILI';
    ELSE
        PRINT N'Test 3 (çok satırlı geçerli iade)          : HATALI';
ROLLBACK TRANSACTION;
GO

/* ---------------------------------------------------------------------
   Test 4: Kalan iade hakkından 1 fazla -> 50201, hiçbir şey yazılmaz.
   Daha önce kısmi iadesi olan bir satır seçilir (kümülatif kontrol).
   --------------------------------------------------------------------- */
DECLARE @L INT, @Kalan INT, @Depo INT, @Urun INT, @OnceStok INT;
DECLARE @OnceIade INT = (SELECT COUNT(*) FROM dbo.Iadeler);

SELECT TOP (1) @L = sd.SiparisDetayID, @Kalan = sd.Miktar - t.Iade, @Depo = s.DepoID, @Urun = sd.UrunID
FROM   dbo.SiparisDetaylari sd
JOIN   dbo.Siparisler s ON s.SiparisID = sd.SiparisID
CROSS APPLY (SELECT SUM(i.Miktar) AS Iade FROM dbo.Iadeler i WHERE i.SiparisDetayID = sd.SiparisDetayID) t
WHERE  t.Iade IS NOT NULL
ORDER BY sd.SiparisDetayID;

SELECT @OnceStok = Miktar FROM dbo.Stoklar WHERE DepoID = @Depo AND UrunID = @Urun;

BEGIN TRY
    INSERT dbo.Iadeler (SiparisDetayID, Miktar, IadeNedeni, CalisanID)
    VALUES (@L, @Kalan + 1, 'DIGER', 24);
    PRINT N'Test 4 (kümülatif aşım)                    : HATALI (hata bekleniyordu)';
END TRY
BEGIN CATCH
    SELECT N'Test 4' AS Bilgi, ERROR_NUMBER() AS HataNo, ERROR_MESSAGE() AS Mesaj;
    IF  ERROR_NUMBER() = 50201
    AND @@TRANCOUNT = 0
    AND (SELECT COUNT(*) FROM dbo.Iadeler) = @OnceIade
    AND (SELECT Miktar FROM dbo.Stoklar WHERE DepoID = @Depo AND UrunID = @Urun) = @OnceStok
        PRINT N'Test 4 (kümülatif aşım)                    : BASARILI';
    ELSE
        PRINT N'Test 4 (kümülatif aşım)                    : HATALI';
END CATCH
GO

/* ---------------------------------------------------------------------
   Test 5: Aynı INSERT içinde aşım. Her satır tek başına geçerli,
   toplamı satılanı aşıyor -> 50201
   --------------------------------------------------------------------- */
DECLARE @L INT, @Satilan INT;
DECLARE @OnceIade INT = (SELECT COUNT(*) FROM dbo.Iadeler);

SELECT TOP (1) @L = sd.SiparisDetayID, @Satilan = sd.Miktar
FROM   dbo.SiparisDetaylari sd
JOIN   dbo.Siparisler s ON s.SiparisID = sd.SiparisID AND s.Durum = 'TESLIM_EDILDI'
WHERE  NOT EXISTS (SELECT 1 FROM dbo.Iadeler i WHERE i.SiparisDetayID = sd.SiparisDetayID)
ORDER BY sd.SiparisDetayID;

BEGIN TRY
    INSERT dbo.Iadeler (SiparisDetayID, Miktar, IadeNedeni, CalisanID)
    VALUES (@L, @Satilan, 'DIGER', 24),
           (@L, @Satilan, 'DIGER', 24);
    PRINT N'Test 5 (aynı INSERT içinde aşım)           : HATALI (hata bekleniyordu)';
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 50201 AND (SELECT COUNT(*) FROM dbo.Iadeler) = @OnceIade
        PRINT N'Test 5 (aynı INSERT içinde aşım)           : BASARILI';
    ELSE
        PRINT CONCAT(N'Test 5 (aynı INSERT içinde aşım)           : HATALI -> ', ERROR_NUMBER(), N' ', ERROR_MESSAGE());
END CATCH
GO

/* ---------------------------------------------------------------------
   Test 6: İptal edilmiş siparişe iade -> 50202
   --------------------------------------------------------------------- */
DECLARE @L INT, @SiparisID INT;

SELECT TOP (1) @L = sd.SiparisDetayID, @SiparisID = sd.SiparisID
FROM   dbo.SiparisDetaylari sd
JOIN   dbo.Siparisler s ON s.SiparisID = sd.SiparisID AND s.Durum = 'TESLIM_EDILDI'
WHERE  NOT EXISTS (SELECT 1 FROM dbo.Iadeler i WHERE i.SiparisDetayID = sd.SiparisDetayID)
ORDER BY sd.SiparisDetayID DESC;

BEGIN TRY
    BEGIN TRANSACTION;
        UPDATE dbo.Siparisler SET Durum = 'IPTAL' WHERE SiparisID = @SiparisID;
        INSERT dbo.Iadeler (SiparisDetayID, Miktar, IadeNedeni, CalisanID) VALUES (@L, 1, 'DIGER', 24);
    ROLLBACK TRANSACTION;
    PRINT N'Test 6 (iptal siparişe iade)               : HATALI (hata bekleniyordu)';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER() = 50202
       AND (SELECT Durum FROM dbo.Siparisler WHERE SiparisID = @SiparisID) = 'TESLIM_EDILDI'
        PRINT N'Test 6 (iptal siparişe iade)               : BASARILI';
    ELSE
        PRINT CONCAT(N'Test 6 (iptal siparişe iade)               : HATALI -> ', ERROR_NUMBER(), N' ', ERROR_MESSAGE());
END CATCH
GO

/* ---------------------------------------------------------------------
   Test 7: İade kaydı değiştirilemez
   (a) Aciklama güncellenebilir  (b) Miktar güncellenemez  (c) silinemez
   --------------------------------------------------------------------- */
DECLARE @IadeID INT = (SELECT MIN(IadeID) FROM dbo.Iadeler);
DECLARE @a BIT = 0, @b BIT = 0, @c BIT = 0;

BEGIN TRANSACTION;
    UPDATE dbo.Iadeler SET Aciklama = N'Test 7 güncelleme' WHERE IadeID = @IadeID;
    IF (SELECT Aciklama FROM dbo.Iadeler WHERE IadeID = @IadeID) = N'Test 7 güncelleme' SET @a = 1;
ROLLBACK TRANSACTION;

BEGIN TRY
    UPDATE dbo.Iadeler SET Miktar = Miktar + 1 WHERE IadeID = @IadeID;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 50203 SET @b = 1;
END CATCH

BEGIN TRY
    DELETE dbo.Iadeler WHERE IadeID = @IadeID;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 50203 SET @c = 1;
END CATCH

IF @a = 1 AND @b = 1 AND @c = 1 AND EXISTS (SELECT 1 FROM dbo.Iadeler WHERE IadeID = @IadeID)
    PRINT N'Test 7 (iade kaydı değiştirilemez)         : BASARILI';
ELSE
    PRINT CONCAT(N'Test 7 (iade kaydı değiştirilemez)         : HATALI -> a=', @a, N' b=', @b, N' c=', @c);
GO

/* Son kontrol: veri değişmemiş, açık transaction yok */
IF @@TRANCOUNT = 0
   AND NOT EXISTS (SELECT 1 FROM dbo.Stoklar st
                   LEFT JOIN (SELECT DepoID, UrunID, SUM(IsaretliMiktar) AS T
                              FROM dbo.StokHareketleri GROUP BY DepoID, UrunID) h
                     ON h.DepoID = st.DepoID AND h.UrunID = st.UrunID
                   WHERE st.Miktar <> ISNULL(h.T, 0))
    PRINT N'Stok mutabakatı                            : BASARILI';
ELSE
    PRINT N'Stok mutabakatı                            : HATALI';
GO
