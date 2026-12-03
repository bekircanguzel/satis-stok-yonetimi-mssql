/* =====================================================================
   05_query.sql  -  Raporlama sorguları

   SORGU 1 (tek sorgu): Son 12 ay, ana kategori × şehir × ay kırılımı
   SORGU 2           : Her departmanda net satış tutarına göre ilk 3 çalışan
                       ve yöneticileri (farklı kırılım olduğu için ayrı sorgu)

   Tanımlar
   - Son 12 ay      : İçinde bulunulan ay dahil 12 takvim ayı.
   - Şehir          : Siparişin teslimat adresinin şehri.
   - Brüt ciro      : Müşteri indirimi sonrası satış tutarı (SatirTutari).
   - İade tutarı    : İade adedi × satırın indirimli birim tutarı
                      (SatirTutari × iade / satılan). İade, satışın
                      yapıldığı aydan düşülür.
   - Net ciro       : Brüt ciro - iade tutarı.
   - Ortalama sepet : Hücredeki brüt ciro / hücredeki sipariş sayısı.
   - Değişim %      : (Net ciro - önceki ayın net cirosu) / önceki ayın net cirosu.
                      Önceki ay 0 ise NULL; satışın sıfıra düştüğü ay -100.
   - Ödemesi tamamlanmamış: TAMAMLANDI ödemeler toplamı < NetTutar.
   - Kargoya verilmemiş   : Kargo kaydı yok veya KargoyaVerilisTarihi NULL.
   - İptal edilen siparişler hariçtir.
   ===================================================================== */
USE SatisStokDB;
GO
SET NOCOUNT ON;
GO

/* =====================================================================
   SORGU 1
   Akış
     Parametre      : rapor penceresi (12 ay) - LAG için 1 ay öncesinden okunur
     KategoriAgaci  : recursive CTE; her alt kategoriyi kök (ana) kategorisine bağlar
     SatisSatir     : sipariş satırı seviyesi (iade, ödeme, kargo bilgisiyle)
     SiparisHucre   : sipariş × hücre seviyesi (bayraklar burada tekilleşir)
     Hucre          : ana kategori × şehir × ay metrikleri
     Izgara         : kombinasyon × ay tam ızgarası (boş aylar 0)
     Trend          : LAG ile önceki ayın net cirosu (ızgara sayesinde gerçekten bir önceki ay)
     EnCokSatan     : ana kategori başına net adede göre 1. ürün (ROW_NUMBER)
   ===================================================================== */
WITH Parametre AS
(
    SELECT  DATEADD(MONTH, -11, DATEFROMPARTS(YEAR(SYSDATETIME()), MONTH(SYSDATETIME()), 1)) AS RaporBaslangic,
            DATEADD(MONTH,   1, DATEFROMPARTS(YEAR(SYSDATETIME()), MONTH(SYSDATETIME()), 1)) AS RaporBitis
),
KategoriAgaci AS
(
    -- Çapa: kök kategoriler
    SELECT  k.KategoriID, k.KategoriID AS AnaKategoriID, 1 AS Seviye
    FROM    dbo.Kategoriler k
    WHERE   k.UstKategoriID IS NULL

    UNION ALL

    -- Özyineleme: her alt kategori, ebeveyninin ana kategorisini devralır
    SELECT  c.KategoriID, p.AnaKategoriID, p.Seviye + 1
    FROM    dbo.Kategoriler c
    JOIN    KategoriAgaci   p ON c.UstKategoriID = p.KategoriID
),
IadeSatir AS
(
    SELECT  i.SiparisDetayID, SUM(i.Miktar) AS IadeMiktar
    FROM    dbo.Iadeler i
    GROUP BY i.SiparisDetayID
),
OdemeDurumu AS
(
    SELECT  o.SiparisID,
            SUM(CASE WHEN o.Durum = 'TAMAMLANDI' THEN o.Tutar ELSE 0 END) AS OdenenTutar
    FROM    dbo.Odemeler o
    GROUP BY o.SiparisID
),
SatisSatir AS
(
    SELECT  ka.AnaKategoriID,
            ma.SehirID,
            DATEFROMPARTS(YEAR(s.SiparisTarihi), MONTH(s.SiparisTarihi), 1)              AS Ay,
            s.SiparisID,
            s.MusteriID,
            sd.UrunID,
            sd.Miktar,
            ISNULL(ir.IadeMiktar, 0)                                                     AS IadeMiktar,
            sd.SatirTutari                                                               AS BrutTutar,
            CAST(ROUND(sd.SatirTutari * ISNULL(ir.IadeMiktar, 0) / sd.Miktar, 2) AS DECIMAL(18,2)) AS IadeTutar,
            CASE WHEN ISNULL(od.OdenenTutar, 0) < s.NetTutar THEN 1 ELSE 0 END           AS OdemeEksik,
            CASE WHEN kg.KargoyaVerilisTarihi IS NULL THEN 1 ELSE 0 END                  AS KargoyaVerilmedi
    FROM    dbo.Siparisler       s
    CROSS JOIN Parametre         p
    JOIN    dbo.SiparisDetaylari sd ON sd.SiparisID = s.SiparisID
    JOIN    dbo.Urunler          u  ON u.UrunID     = sd.UrunID
    JOIN    KategoriAgaci        ka ON ka.KategoriID = u.KategoriID
    JOIN    dbo.MusteriAdresleri ma ON ma.AdresID   = s.AdresID
    LEFT JOIN IadeSatir          ir ON ir.SiparisDetayID = sd.SiparisDetayID
    LEFT JOIN OdemeDurumu        od ON od.SiparisID = s.SiparisID
    LEFT JOIN dbo.Kargolar       kg ON kg.SiparisID = s.SiparisID
    WHERE   s.Durum <> 'IPTAL'
      AND   s.SiparisTarihi >= DATEADD(MONTH, -1, p.RaporBaslangic)   -- LAG için 1 ay öncesi
      AND   s.SiparisTarihi <  p.RaporBitis
),
SiparisHucre AS
(
    -- Bir sipariş aynı hücrede birden çok satıra sahip olabilir: sipariş seviyesine indir.
    SELECT  AnaKategoriID, SehirID, Ay, SiparisID, MusteriID,
            SUM(BrutTutar)        AS Brut,
            SUM(IadeTutar)        AS Iade,
            MAX(OdemeEksik)       AS OdemeEksik,
            MAX(KargoyaVerilmedi) AS KargoyaVerilmedi
    FROM    SatisSatir
    GROUP BY AnaKategoriID, SehirID, Ay, SiparisID, MusteriID
),
Hucre AS
(
    SELECT  AnaKategoriID, SehirID, Ay,
            SUM(Brut)                 AS BrutCiro,
            SUM(Iade)                 AS IadeTutari,
            SUM(Brut) - SUM(Iade)     AS NetCiro,
            COUNT(DISTINCT MusteriID) AS TekilMusteri,
            COUNT(*)                  AS SiparisSayisi,
            SUM(OdemeEksik)           AS OdemesiTamamlanmamisSiparis,
            SUM(KargoyaVerilmedi)     AS KargoyaVerilmemisSiparis
    FROM    SiparisHucre
    GROUP BY AnaKategoriID, SehirID, Ay
),
Aylar AS
(
    -- Rapor penceresi + 1 önceki ay = 13 ay
    SELECT  DATEADD(MONTH, v.n, DATEADD(MONTH, -1, p.RaporBaslangic)) AS Ay
    FROM    Parametre p
    CROSS JOIN (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9),(10),(11),(12)) v (n)
),
Izgara AS
(
    SELECT  kc.AnaKategoriID, kc.SehirID, a.Ay
    FROM   (SELECT DISTINCT AnaKategoriID, SehirID FROM Hucre) kc
    CROSS JOIN Aylar a
),
Trend AS
(
    SELECT  g.AnaKategoriID, g.SehirID, g.Ay,
            ISNULL(h.BrutCiro, 0)                    AS BrutCiro,
            ISNULL(h.IadeTutari, 0)                  AS IadeTutari,
            ISNULL(h.NetCiro, 0)                     AS NetCiro,
            ISNULL(h.TekilMusteri, 0)                AS TekilMusteri,
            ISNULL(h.SiparisSayisi, 0)               AS SiparisSayisi,
            ISNULL(h.OdemesiTamamlanmamisSiparis, 0) AS OdemesiTamamlanmamisSiparis,
            ISNULL(h.KargoyaVerilmemisSiparis, 0)    AS KargoyaVerilmemisSiparis,
            LAG(ISNULL(h.NetCiro, 0)) OVER (PARTITION BY g.AnaKategoriID, g.SehirID ORDER BY g.Ay) AS OncekiAyNetCiro
    FROM    Izgara g
    LEFT JOIN Hucre h
           ON h.AnaKategoriID = g.AnaKategoriID AND h.SehirID = g.SehirID AND h.Ay = g.Ay
),
EnCokSatan AS
(
    SELECT  x.AnaKategoriID, x.UrunID, x.NetAdet, x.NetCiro,
            ROW_NUMBER() OVER (PARTITION BY x.AnaKategoriID
                               ORDER BY x.NetAdet DESC, x.NetCiro DESC, x.UrunID) AS Sira
    FROM   (SELECT  ss.AnaKategoriID, ss.UrunID,
                    SUM(ss.Miktar - ss.IadeMiktar)   AS NetAdet,
                    SUM(ss.BrutTutar - ss.IadeTutar) AS NetCiro
            FROM    SatisSatir ss
            CROSS JOIN Parametre p
            WHERE   ss.Ay >= p.RaporBaslangic                          -- yalnızca rapor penceresi
            GROUP BY ss.AnaKategoriID, ss.UrunID) x
)
SELECT  ak.KategoriAdi                                                   AS AnaKategori,
        sh.SehirAdi                                                      AS Sehir,
        t.Ay                                                             AS Donem,   -- DATE (ayın 1'i); biçimlendirme istemcide
        t.BrutCiro,
        t.IadeTutari,
        t.NetCiro,
        t.TekilMusteri,
        t.SiparisSayisi,
        CAST(t.BrutCiro / NULLIF(t.SiparisSayisi, 0) AS DECIMAL(18,2))   AS OrtalamaSepetTutari,
        t.OncekiAyNetCiro,
        CAST(ROUND((t.NetCiro - t.OncekiAyNetCiro) * 100.0
                   / NULLIF(t.OncekiAyNetCiro, 0), 2) AS DECIMAL(9,2))   AS NetCiroDegisimYuzde,
        t.OdemesiTamamlanmamisSiparis,
        t.KargoyaVerilmemisSiparis,
        eu.UrunAdi                                                       AS AnaKategoriEnCokSatanUrun,
        e.NetAdet                                                        AS EnCokSatanNetAdet
FROM    Trend t
CROSS JOIN Parametre p
JOIN    dbo.Kategoriler ak ON ak.KategoriID = t.AnaKategoriID
JOIN    dbo.Sehirler    sh ON sh.SehirID    = t.SehirID
LEFT JOIN EnCokSatan    e  ON e.AnaKategoriID = t.AnaKategoriID AND e.Sira = 1
LEFT JOIN dbo.Urunler   eu ON eu.UrunID     = e.UrunID
WHERE   t.Ay >= p.RaporBaslangic                                   -- önceki ay yalnızca LAG içindi
  AND  (t.SiparisSayisi > 0 OR t.OncekiAyNetCiro > 0)              -- satışın sıfıra düştüğü ay da görünsün (-%100)
ORDER BY AnaKategori, Sehir, t.Ay
OPTION (MAXRECURSION 100);
GO

/* =====================================================================
   SORGU 2: Her departmanda (net) satış tutarına göre ilk 3 çalışan
            ve yöneticilerinin adı. Aynı 12 aylık pencere.
   - RANK: eşit satışta kimse haksız yere dışarıda kalmaz
     (3. sırada eşitlik varsa 3'ten fazla satır dönebilir).
   - Yönetici: Calisanlar self-join (YoneticiID).
   ===================================================================== */
WITH Parametre AS
(
    SELECT  DATEADD(MONTH, -11, DATEFROMPARTS(YEAR(SYSDATETIME()), MONTH(SYSDATETIME()), 1)) AS RaporBaslangic,
            DATEADD(MONTH,   1, DATEFROMPARTS(YEAR(SYSDATETIME()), MONTH(SYSDATETIME()), 1)) AS RaporBitis
),
IadeSatir AS
(
    SELECT  i.SiparisDetayID, SUM(i.Miktar) AS IadeMiktar
    FROM    dbo.Iadeler i
    GROUP BY i.SiparisDetayID
),
CalisanSatis AS
(
    SELECT  s.CalisanID,
            COUNT(DISTINCT s.SiparisID) AS SiparisSayisi,
            SUM(sd.SatirTutari)         AS BrutSatis,
            SUM(sd.SatirTutari - CAST(ROUND(sd.SatirTutari * ISNULL(ir.IadeMiktar, 0) / sd.Miktar, 2) AS DECIMAL(18,2))) AS NetSatis
    FROM    dbo.Siparisler s
    CROSS JOIN Parametre p
    JOIN    dbo.SiparisDetaylari sd ON sd.SiparisID = s.SiparisID
    LEFT JOIN IadeSatir ir          ON ir.SiparisDetayID = sd.SiparisDetayID
    WHERE   s.Durum <> 'IPTAL'
      AND   s.SiparisTarihi >= p.RaporBaslangic
      AND   s.SiparisTarihi <  p.RaporBitis
    GROUP BY s.CalisanID
),
Sirali AS
(
    SELECT  c.DepartmanID, c.CalisanID, c.YoneticiID,
            cs.SiparisSayisi, cs.BrutSatis, cs.NetSatis,
            RANK() OVER (PARTITION BY c.DepartmanID ORDER BY cs.NetSatis DESC) AS Sira
    FROM    CalisanSatis   cs
    JOIN    dbo.Calisanlar c ON c.CalisanID = cs.CalisanID
)
SELECT  d.DepartmanAdi                  AS Departman,
        r.Sira,
        CONCAT(c.Ad, N' ', c.Soyad)     AS Calisan,
        c.Unvan,
        r.SiparisSayisi,
        r.BrutSatis,
        r.NetSatis,
        CONCAT(y.Ad, N' ', y.Soyad)     AS Yonetici,
        y.Unvan                         AS YoneticiUnvan
FROM    Sirali r
JOIN    dbo.Departmanlar d ON d.DepartmanID = r.DepartmanID
JOIN    dbo.Calisanlar   c ON c.CalisanID   = r.CalisanID
LEFT JOIN dbo.Calisanlar y ON y.CalisanID   = r.YoneticiID
WHERE   r.Sira <= 3
ORDER BY d.DepartmanAdi, r.Sira, r.NetSatis DESC;
GO
