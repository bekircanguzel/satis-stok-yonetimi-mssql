/* =====================================================================
   06_bonus_indeksler.sql  -  BONUS: Raporlama sorgusu için indeks önerileri

   Bu dosya İSTEĞE BAĞLIDIR. 01-05 dosyaları bu dosya olmadan eksiksiz
   çalışır. 05_query.sql'in metnine dokunulmaz; yalnızca indeks tasarımı
   iyileştirilir. Uygulamanın davranışı değişmez:
   unique constraint -> unique index dönüşümleri aynı tekilliği korur.

   Çalıştırma sırası : 01 -> 02 -> 03 -> 04 -> (05 ile ölçüm) -> 06 -> (05 ile tekrar ölçüm)
   Tekrar çalıştırma : Güvenli (her adım önce mevcut durumu kontrol eder).

   Önerilerin kaynağı: 05_query.sql'in gerçek (actual) execution plan'ı
   (plans/plan_sorgu1_once.sqlplan, plans/plan_sorgu1_sonra.sqlplan).

   Ölçülen sonuç (SQL Server 2022, compat 150, 02_data.sql verisi):
                                   Önce      Sonra
     Sorgu 1  logical reads        14.432    12.946   (-%10)   Kargolar Key Lookup kalktı
     Sorgu 1  CPU                  62 ms     53 ms
     Sorgu 2  logical reads         2.035       655   (-%68)   SiparisDetaylari Key Lookup kalktı
     Sorgu 2  CPU                  11 ms      5 ms

   Nasıl ölçülür?
     1. SSMS'te Query > Include Actual Execution Plan (Ctrl+M) açılır.
     2. 05_query.sql'in başına  SET STATISTICS IO, TIME ON;  eklenir.
     3. 05 çalıştırılır; Messages'taki "logical reads" ve plan karşılaştırılır.
   ===================================================================== */
USE SatisStokDB;
GO
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ---------------------------------------------------------------------
   ÖNERİ 1: Kargolar - kapsayıcı (covering) unique index

   Plandaki bulgu (Sorgu 1):
     Kargolar, UQ_Kargolar_SiparisID üzerinden seek ediliyor; ancak sorgu
     KargoyaVerilisTarihi kolonunu da istediği için her satırda tabloya
     geri dönülüyor (Key Lookup): 743 çalıştırma, 1.486 logical read.

   Çözüm:
     Unique constraint yerine aynı anahtarda INCLUDE'lu unique index.
     Tekillik (sipariş başına tek kargo) aynen korunur.
   --------------------------------------------------------------------- */
IF EXISTS (SELECT 1 FROM sys.key_constraints
           WHERE name = N'UQ_Kargolar_SiparisID' AND parent_object_id = OBJECT_ID(N'dbo.Kargolar'))
    ALTER TABLE dbo.Kargolar DROP CONSTRAINT UQ_Kargolar_SiparisID;

IF NOT EXISTS (SELECT 1 FROM sys.indexes
               WHERE name = N'UX_Kargolar_SiparisID' AND object_id = OBJECT_ID(N'dbo.Kargolar'))
    CREATE UNIQUE NONCLUSTERED INDEX UX_Kargolar_SiparisID
        ON dbo.Kargolar (SiparisID)
        INCLUDE (KargoyaVerilisTarihi, Durum);

PRINT N'Öneri 1 uygulandı: UX_Kargolar_SiparisID (SiparisID) INCLUDE (KargoyaVerilisTarihi, Durum)';
GO

/* ---------------------------------------------------------------------
   ÖNERİ 2: SiparisDetaylari - kapsayıcı unique index

   Plandaki bulgu (Sorgu 2 - departman raporu):
     Sipariş satırları UQ_SiparisDetaylari_Siparis_Urun ile bulunuyor;
     Miktar ve SatirTutari indekste olmadığı için Key Lookup:
     691 çalıştırma, 1.382 logical read.
     (Aynı erişim sp_SiparisOlustur'daki başlık toplamı hesaplamasında da var.)

   Çözüm:
     Aynı anahtarda (SiparisID, UrunID) INCLUDE'lu unique index.
     Bu constraint'e bağlı FK yoktur (FK'ler PK_SiparisDetaylari'ye bağlıdır);
     değiştirmek güvenlidir. "Aynı ürün siparişte tek satır" kuralı korunur.
     SatirTutari PERSISTED hesaplanmış kolon olduğu için INCLUDE edilebilir.
   --------------------------------------------------------------------- */
IF EXISTS (SELECT 1 FROM sys.key_constraints
           WHERE name = N'UQ_SiparisDetaylari_Siparis_Urun' AND parent_object_id = OBJECT_ID(N'dbo.SiparisDetaylari'))
    ALTER TABLE dbo.SiparisDetaylari DROP CONSTRAINT UQ_SiparisDetaylari_Siparis_Urun;

IF NOT EXISTS (SELECT 1 FROM sys.indexes
               WHERE name = N'UX_SiparisDetaylari_Siparis_Urun' AND object_id = OBJECT_ID(N'dbo.SiparisDetaylari'))
    CREATE UNIQUE NONCLUSTERED INDEX UX_SiparisDetaylari_Siparis_Urun
        ON dbo.SiparisDetaylari (SiparisID, UrunID)
        INCLUDE (Miktar, BirimFiyat, IndirimOrani, SatirTutari);

PRINT N'Öneri 2 uygulandı: UX_SiparisDetaylari_Siparis_Urun (SiparisID, UrunID) INCLUDE (Miktar, BirimFiyat, IndirimOrani, SatirTutari)';
GO

/* ---------------------------------------------------------------------
   Değerlendirilip UYGULANMAYAN öneriler

   - Denendi, ölçüldü, faydasız: Siparisler'e PERSISTED
     SiparisAyi = DATEFROMPARTS(YEAR(SiparisTarihi), MONTH(SiparisTarihi), 1)
     kolonu + istatistik. Amaç düşük satır tahminini (36 tahmin / 348
     gerçek) düzeltmekti; tahmin yalnızca 38'e çıktı. Sapmanın asıl
     nedeni kategori, şehir ve ayın üç farklı tablodan gelmesi
     (tablolar arası korelasyonu optimizer bilemez). Fayda göstermeyen
     şema değişikliği teslimata eklenmedi.

   - SatisSatir CTE'sinin tekrar çalışması: Plan, CTE gövdesinin 3 kez
     çalıştığını gösteriyor (SQL Server CTE'leri materialize etmez).
     Kalan okumanın büyük kısmı satır başına yapılan seek'lerden geliyor;
     bunların bir kısmı bu tekrar yüzünden katlanıyor (MusteriAdresleri
     3 kez, Iadeler 2 kez okunuyor). Çözüm ara sonucu #temp tabloya
     almak olurdu; ödev "tek sorgu" istediği için uygulanmadı.
     Üretimde: gece doldurulan aylık özet tablo.

   - Teslimat şehrinin siparişe kopyalanması (Siparisler.TeslimatSehirID):
     Hem MusteriAdresleri join'ini kaldırır hem de iş açısından daha
     doğrudur (müşteri adresini sonradan değiştirse geçmiş raporlar
     değişmez). Şema değişikliği olduğu için yalnızca öneri olarak bırakıldı.

   - MusteriAdresleri, Iadeler, Odemeler indeksleri: Zaten kapsayıcı
     (seek, lookup yok). Ek indeks yalnızca yazma maliyeti getirir.
   --------------------------------------------------------------------- */

/* Sonuç: ilgili tablolardaki indeksler */
SELECT  OBJECT_NAME(i.object_id)                                   AS Tablo,
        i.name                                                     AS Indeks,
        i.type_desc                                                AS Tip,
        i.is_unique                                                AS Tekil,
        STUFF((SELECT N', ' + c.name
               FROM sys.index_columns ic
               JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
               WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 0
               ORDER BY ic.key_ordinal
               FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 2, N'') AS AnahtarKolonlar,
        STUFF((SELECT N', ' + c.name
               FROM sys.index_columns ic
               JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
               WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 1
               ORDER BY c.name
               FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 2, N'') AS IncludeKolonlar
FROM    sys.indexes i
WHERE   i.object_id IN (OBJECT_ID(N'dbo.Kargolar'), OBJECT_ID(N'dbo.SiparisDetaylari'))
  AND   i.index_id > 0
ORDER BY Tablo, Indeks;

PRINT N'06_bonus_indeksler.sql tamamlandı.';
GO
