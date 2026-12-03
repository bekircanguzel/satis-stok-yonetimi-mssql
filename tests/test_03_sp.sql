/* =====================================================================
   test_03_sp.sql  -  sp_SiparisOlustur fonksiyonel testleri
   Her test kendi transaction'ında çalışır ve ROLLBACK ile geri alınır;
   veritabanı kirlenmez. Messages sekmesinde her test için
   BASARILI / HATALI yazdırılır.
   ===================================================================== */
USE SatisStokDB;
GO
SET NOCOUNT ON;
GO

/* ---------------------------------------------------------------------
   Test 1: Başarılı sipariş (TVP). Aynı ürün iki satırda -> birleştirilir.
   Beklenen: sipariş + 2 detay, stok düşer, 2 SATIS_CIKIS hareketi,
             başlık tutarları detaylarla tutarlı.
   --------------------------------------------------------------------- */
DECLARE @AdresID INT = (SELECT AdresID FROM dbo.MusteriAdresleri WHERE MusteriID = 44 AND VarsayilanMi = 1);
DECLARE @SiparisID INT, @Urunler dbo.SiparisUrunListesi;
DECLARE @OnceKahve INT, @OnceCay INT;

INSERT @Urunler (UrunID, Miktar) VALUES (22, 10), (23, 5), (22, 2);

BEGIN TRANSACTION;
    SELECT @OnceKahve = Miktar FROM dbo.Stoklar WHERE DepoID = 3 AND UrunID = 22;
    SELECT @OnceCay   = Miktar FROM dbo.Stoklar WHERE DepoID = 3 AND UrunID = 23;

    EXEC dbo.sp_SiparisOlustur @MusteriID = 44, @AdresID = @AdresID, @DepoID = 3, @CalisanID = 8,
                               @Urunler = @Urunler, @SiparisID = @SiparisID OUTPUT;

    SELECT N'Test 1 - Başlık' AS Bilgi, s.SiparisID, s.Durum, s.BrutTutar, s.IndirimOrani, s.IndirimTutari, s.NetTutar,
           i.Segment, i.SegmentOrani, i.SadakatBonusu, i.Son12AySiparisSayisi
    FROM dbo.Siparisler s
    CROSS APPLY dbo.fn_MusteriIndirimOrani(s.MusteriID, s.SiparisTarihi) i
    WHERE s.SiparisID = @SiparisID;

    SELECT N'Test 1 - Detay' AS Bilgi, SiparisDetayID, UrunID, Miktar, BirimFiyat, IndirimOrani, SatirTutari
    FROM dbo.SiparisDetaylari WHERE SiparisID = @SiparisID;

    SELECT N'Test 1 - Hareket' AS Bilgi, h.HareketID, h.UrunID, h.HareketTipi, h.Miktar, h.IsaretliMiktar
    FROM dbo.StokHareketleri h
    JOIN dbo.SiparisDetaylari d ON d.SiparisDetayID = h.SiparisDetayID
    WHERE d.SiparisID = @SiparisID;

    IF  @SiparisID IS NOT NULL
    AND (SELECT COUNT(*) FROM dbo.SiparisDetaylari WHERE SiparisID = @SiparisID) = 2
    AND (SELECT Miktar FROM dbo.SiparisDetaylari WHERE SiparisID = @SiparisID AND UrunID = 22) = 12
    AND (SELECT Miktar FROM dbo.Stoklar WHERE DepoID = 3 AND UrunID = 22) = @OnceKahve - 12
    AND (SELECT Miktar FROM dbo.Stoklar WHERE DepoID = 3 AND UrunID = 23) = @OnceCay - 5
    AND (SELECT COUNT(*) FROM dbo.StokHareketleri h JOIN dbo.SiparisDetaylari d ON d.SiparisDetayID = h.SiparisDetayID
         WHERE d.SiparisID = @SiparisID AND h.HareketTipi = 'SATIS_CIKIS') = 2
    AND EXISTS (SELECT 1 FROM dbo.Siparisler s
                WHERE s.SiparisID = @SiparisID
                  AND s.NetTutar = (SELECT SUM(SatirTutari) FROM dbo.SiparisDetaylari WHERE SiparisID = @SiparisID))
        PRINT N'Test 1 (başarılı sipariş)            : BASARILI';
    ELSE
        PRINT N'Test 1 (başarılı sipariş)            : HATALI';
ROLLBACK TRANSACTION;
GO

/* ---------------------------------------------------------------------
   Test 2: Stok yetersiz. İki ürün eksik, biri yeterli.
   Beklenen: 50101, mesajda iki eksik ürün listelenir, yeterli olan
             listelenmez; hiçbir kayıt yazılmaz, açık transaction kalmaz.
   --------------------------------------------------------------------- */
DECLARE @AdresID INT = (SELECT AdresID FROM dbo.MusteriAdresleri WHERE MusteriID = 44 AND VarsayilanMi = 1);
DECLARE @SiparisID INT, @Urunler dbo.SiparisUrunListesi;
DECLARE @OnceSiparis INT = (SELECT COUNT(*) FROM dbo.Siparisler);

INSERT @Urunler (UrunID, Miktar) VALUES (9, 50), (22, 100000), (23, 1);

BEGIN TRY
    EXEC dbo.sp_SiparisOlustur @MusteriID = 44, @AdresID = @AdresID, @DepoID = 3, @CalisanID = 8,
                               @Urunler = @Urunler, @SiparisID = @SiparisID OUTPUT;
    PRINT N'Test 2 (stok yetersiz)               : HATALI (hata bekleniyordu)';
END TRY
BEGIN CATCH
    SELECT N'Test 2' AS Bilgi, ERROR_NUMBER() AS HataNo, ERROR_MESSAGE() AS Mesaj, @@TRANCOUNT AS AcikTransaction;
    IF ERROR_NUMBER() = 50101
       AND ERROR_MESSAGE() LIKE N'%ELK-TL-002%' AND ERROR_MESSAGE() LIKE N'%GID-KC-001%'
       AND ERROR_MESSAGE() NOT LIKE N'%GID-KC-002%'
       AND @@TRANCOUNT = 0
       AND (SELECT COUNT(*) FROM dbo.Siparisler) = @OnceSiparis
        PRINT N'Test 2 (stok yetersiz)               : BASARILI';
    ELSE
        PRINT N'Test 2 (stok yetersiz)               : HATALI';
END CATCH
GO

/* ---------------------------------------------------------------------
   Test 3: Başka müşterinin adresi -> 50104
   --------------------------------------------------------------------- */
DECLARE @BaskaAdres INT = (SELECT AdresID FROM dbo.MusteriAdresleri WHERE MusteriID = 1 AND VarsayilanMi = 1);
DECLARE @SiparisID INT, @Urunler dbo.SiparisUrunListesi;
INSERT @Urunler (UrunID, Miktar) VALUES (22, 1);

BEGIN TRY
    EXEC dbo.sp_SiparisOlustur @MusteriID = 44, @AdresID = @BaskaAdres, @DepoID = 3, @CalisanID = 8,
                               @Urunler = @Urunler, @SiparisID = @SiparisID OUTPUT;
    PRINT N'Test 3 (yabancı adres)               : HATALI (hata bekleniyordu)';
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 50104 PRINT N'Test 3 (yabancı adres)               : BASARILI';
    ELSE PRINT CONCAT(N'Test 3 (yabancı adres)               : HATALI -> ', ERROR_NUMBER(), N' ', ERROR_MESSAGE());
END CATCH
GO

/* ---------------------------------------------------------------------
   Test 4: Boş liste -> 50100
   --------------------------------------------------------------------- */
DECLARE @AdresID INT = (SELECT AdresID FROM dbo.MusteriAdresleri WHERE MusteriID = 44 AND VarsayilanMi = 1);
DECLARE @SiparisID INT, @Urunler dbo.SiparisUrunListesi;

BEGIN TRY
    EXEC dbo.sp_SiparisOlustur @MusteriID = 44, @AdresID = @AdresID, @DepoID = 3, @CalisanID = 8,
                               @Urunler = @Urunler, @SiparisID = @SiparisID OUTPUT;
    PRINT N'Test 4 (boş liste)                   : HATALI (hata bekleniyordu)';
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 50100 PRINT N'Test 4 (boş liste)                   : BASARILI';
    ELSE PRINT CONCAT(N'Test 4 (boş liste)                   : HATALI -> ', ERROR_NUMBER(), N' ', ERROR_MESSAGE());
END CATCH
GO

/* ---------------------------------------------------------------------
   Test 5: Olmayan ürün -> 50102
   --------------------------------------------------------------------- */
DECLARE @AdresID INT = (SELECT AdresID FROM dbo.MusteriAdresleri WHERE MusteriID = 44 AND VarsayilanMi = 1);
DECLARE @SiparisID INT, @Urunler dbo.SiparisUrunListesi;
INSERT @Urunler (UrunID, Miktar) VALUES (22, 1), (9999, 1);

BEGIN TRY
    EXEC dbo.sp_SiparisOlustur @MusteriID = 44, @AdresID = @AdresID, @DepoID = 3, @CalisanID = 8,
                               @Urunler = @Urunler, @SiparisID = @SiparisID OUTPUT;
    PRINT N'Test 5 (olmayan ürün)                : HATALI (hata bekleniyordu)';
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 50102 AND ERROR_MESSAGE() LIKE N'%9999%'
        PRINT N'Test 5 (olmayan ürün)                : BASARILI';
    ELSE PRINT CONCAT(N'Test 5 (olmayan ürün)                : HATALI -> ', ERROR_NUMBER(), N' ', ERROR_MESSAGE());
END CATCH
GO

/* ---------------------------------------------------------------------
   Test 6: JSON sarmalayıcı - başarılı
   --------------------------------------------------------------------- */
DECLARE @AdresID INT = (SELECT AdresID FROM dbo.MusteriAdresleri WHERE MusteriID = 44 AND VarsayilanMi = 1);
DECLARE @SiparisID INT;

BEGIN TRANSACTION;
    EXEC dbo.sp_SiparisOlusturJson @MusteriID = 44, @AdresID = @AdresID, @DepoID = 3, @CalisanID = 8,
         @UrunlerJson = N'[{"UrunID":22,"Miktar":3},{"UrunID":27,"Miktar":4}]',
         @SiparisID = @SiparisID OUTPUT;

    IF @SiparisID IS NOT NULL AND (SELECT COUNT(*) FROM dbo.SiparisDetaylari WHERE SiparisID = @SiparisID) = 2
        PRINT N'Test 6 (JSON başarılı)               : BASARILI';
    ELSE
        PRINT N'Test 6 (JSON başarılı)               : HATALI';
ROLLBACK TRANSACTION;
GO

/* ---------------------------------------------------------------------
   Test 7: JSON - geçersiz satırlar (negatif miktar, eksik alan) -> 50100
   --------------------------------------------------------------------- */
DECLARE @AdresID INT = (SELECT AdresID FROM dbo.MusteriAdresleri WHERE MusteriID = 44 AND VarsayilanMi = 1);
DECLARE @SiparisID INT;

BEGIN TRY
    EXEC dbo.sp_SiparisOlusturJson @MusteriID = 44, @AdresID = @AdresID, @DepoID = 3, @CalisanID = 8,
         @UrunlerJson = N'[{"UrunID":22,"Miktar":3},{"UrunID":23,"Miktar":-1},{"Miktar":2}]',
         @SiparisID = @SiparisID OUTPUT;
    PRINT N'Test 7 (JSON geçersiz satır)         : HATALI (hata bekleniyordu)';
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 50100 AND ERROR_MESSAGE() LIKE N'%1, 2%'
        PRINT N'Test 7 (JSON geçersiz satır)         : BASARILI';
    ELSE PRINT CONCAT(N'Test 7 (JSON geçersiz satır)         : HATALI -> ', ERROR_NUMBER(), N' ', ERROR_MESSAGE());
END CATCH
GO

/* ---------------------------------------------------------------------
   Test 8: Bozuk JSON -> 50100
   --------------------------------------------------------------------- */
DECLARE @SiparisID INT;
BEGIN TRY
    EXEC dbo.sp_SiparisOlusturJson @MusteriID = 44, @AdresID = 1, @DepoID = 3, @CalisanID = 8,
         @UrunlerJson = N'{bozuk', @SiparisID = @SiparisID OUTPUT;
    PRINT N'Test 8 (bozuk JSON)                  : HATALI (hata bekleniyordu)';
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 50100 PRINT N'Test 8 (bozuk JSON)                  : BASARILI';
    ELSE PRINT CONCAT(N'Test 8 (bozuk JSON)                  : HATALI -> ', ERROR_NUMBER(), N' ', ERROR_MESSAGE());
END CATCH
GO

/* Son kontrol: testler veriyi değiştirmemiş, transaction açık bırakmamış olmalı */
IF @@TRANCOUNT = 0
   AND NOT EXISTS (SELECT 1 FROM dbo.Stoklar st
                   LEFT JOIN (SELECT DepoID, UrunID, SUM(IsaretliMiktar) AS T
                              FROM dbo.StokHareketleri GROUP BY DepoID, UrunID) h
                     ON h.DepoID = st.DepoID AND h.UrunID = st.UrunID
                   WHERE st.Miktar <> ISNULL(h.T, 0))
    PRINT N'Stok mutabakatı                      : BASARILI';
ELSE
    PRINT N'Stok mutabakatı                      : HATALI';
GO
