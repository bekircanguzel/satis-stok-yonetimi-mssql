/* =====================================================================
   Eşzamanlılık testi - PENCERE A
   Senaryo: İzmir deposundaki iPhone 15 stoğunun TAMAMINI A sipariş eder,
   transaction'ı 15 saniye açık tutar. Bu sürede B (test_eszamanlilik_B.sql)
   aynı ürünü ister.

   Beklenen:
     - B, A bitene kadar BEKLER (stok satırı A'nın UPDLOCK'unda).
     - A commit edince B güncel stoğu (0) görür ve 50101 "Stok yetersiz" alır.
     - Stok hiçbir anda eksiye düşmez.

   Çalıştırma: Önce bu pencerede F5, 15 saniye içinde B penceresinde F5.
   Not: A COMMIT eder (veri değişir). Temiz veriye dönmek için 01 -> 04 sırayla
        yeniden çalıştırılır.
   ===================================================================== */
USE SatisStokDB;
GO
SET NOCOUNT ON;

DECLARE @AdresID INT = (SELECT AdresID FROM dbo.MusteriAdresleri WHERE MusteriID = 44 AND VarsayilanMi = 1);
DECLARE @SiparisID INT, @Urunler dbo.SiparisUrunListesi;
DECLARE @Mevcut INT = (SELECT Miktar FROM dbo.Stoklar WHERE DepoID = 3 AND UrunID = 9);

IF @Mevcut = 0
BEGIN
    PRINT N'İzmir/iPhone stoğu zaten 0. Veriyi sıfırlamak için 01_schema.sql -> 04_triggers.sql sırayla çalıştırın.';
    RETURN;
END

INSERT @Urunler (UrunID, Miktar) VALUES (9, @Mevcut);

BEGIN TRANSACTION;

    EXEC dbo.sp_SiparisOlustur @MusteriID = 44, @AdresID = @AdresID, @DepoID = 3, @CalisanID = 8,
                               @Urunler = @Urunler, @SiparisID = @SiparisID OUTPUT;

    PRINT CONCAT(N'A: ', @Mevcut, N' adet iPhone için sipariş #', @SiparisID,
                 N' oluşturuldu. Kilit 15 sn tutuluyor (', CONVERT(VARCHAR(12), SYSDATETIME(), 114), N')');

    WAITFOR DELAY '00:00:15';

COMMIT TRANSACTION;

PRINT CONCAT(N'A: COMMIT (', CONVERT(VARCHAR(12), SYSDATETIME(), 114), N')');
SELECT N'A sonrası stok' AS Bilgi, Miktar FROM dbo.Stoklar WHERE DepoID = 3 AND UrunID = 9;
GO
