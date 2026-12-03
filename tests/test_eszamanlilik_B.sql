/* =====================================================================
   Eşzamanlılık testi - PENCERE B
   A penceresi çalışırken (15 sn içinde) çalıştırın.
   Beklenen: ~15 sn bekleme, ardından 50101 "Stok yetersiz ... mevcut: 0".
   ===================================================================== */
USE SatisStokDB;
GO
SET NOCOUNT ON;

DECLARE @AdresID INT = (SELECT AdresID FROM dbo.MusteriAdresleri WHERE MusteriID = 41 AND VarsayilanMi = 1);
DECLARE @SiparisID INT, @Urunler dbo.SiparisUrunListesi;
DECLARE @Baslangic DATETIME2(3) = SYSDATETIME();

INSERT @Urunler (UrunID, Miktar) VALUES (9, 1);

BEGIN TRY
    EXEC dbo.sp_SiparisOlustur @MusteriID = 41, @AdresID = @AdresID, @DepoID = 3, @CalisanID = 9,
                               @Urunler = @Urunler, @SiparisID = @SiparisID OUTPUT;
    SELECT N'B: sipariş oluştu (A çalışmıyorsa beklenen)' AS Sonuc, @SiparisID AS SiparisID;
END TRY
BEGIN CATCH
    SELECT N'B: hata' AS Sonuc, ERROR_NUMBER() AS HataNo, ERROR_MESSAGE() AS Mesaj;
END CATCH

SELECT DATEDIFF(MILLISECOND, @Baslangic, SYSDATETIME()) AS BeklemeMs,
       (SELECT Miktar FROM dbo.Stoklar WHERE DepoID = 3 AND UrunID = 9) AS SonStok;
GO
