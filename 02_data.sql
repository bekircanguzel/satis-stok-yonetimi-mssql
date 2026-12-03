/* =====================================================================
   02_data.sql  -  Örnek veri
   Ön koşul : 01_schema.sql çalıştırılmış (boş veritabanı)
   Özellikler
   - Tarihler çalıştırma anına göredir: siparişler son ~400 güne yayılır,
     rapor her zaman dolu bir "son 12 ay" görür.
   - Deterministik: MD5 tabanlı yardımcı fonksiyon -> her çalıştırmada
     aynı veri (test sonuçları tekrarlanabilir).
   - Trigger'lar henüz yok; bu yüzden fiyat geçmişi, stok hareketleri ve
     iade stokları script tarafından tutarlı biçimde kurulur ve sonda
     mutabakat ile doğrulanır.
   ===================================================================== */
USE SatisStokDB;
GO
SET NOCOUNT ON;
GO

/* Yardımcı: deterministik sözde rastgele sayı [0, @Mod) */
CREATE OR ALTER FUNCTION dbo.tmp_Rnd (@Tuz VARCHAR(20), @Anahtar INT, @Mod INT)
RETURNS INT
WITH SCHEMABINDING
AS
BEGIN
    RETURN ABS(CAST(CAST(HASHBYTES('MD5', CONCAT(@Tuz, '|', @Anahtar)) AS BINARY(4)) AS INT) % @Mod);
END
GO

SET XACT_ABORT ON;
BEGIN TRY
    IF EXISTS (SELECT 1 FROM dbo.Ulkeler)
        THROW 50001, N'Veri zaten yüklü. Önce 01_schema.sql çalıştırılmalı.', 1;

    BEGIN TRANSACTION;

    DECLARE @Simdi         DATETIME2(0) = SYSDATETIME();
    DECLARE @Bugun         DATE         = CAST(@Simdi AS DATE);
    DECLARE @SiparisSayisi INT          = 320;

    /* Sayı tablosu 1..10000 */
    CREATE TABLE #N (n INT NOT NULL PRIMARY KEY);
    WITH d AS (SELECT v FROM (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) x(v))
    INSERT #N (n)
    SELECT a.v + b.v * 10 + c.v * 100 + e.v * 1000 + 1
    FROM d a CROSS JOIN d b CROSS JOIN d c CROSS JOIN d e;

    /* ------------------------------------------------------------
       Ülkeler / Şehirler
       ------------------------------------------------------------ */
    SET IDENTITY_INSERT dbo.Ulkeler ON;
    INSERT dbo.Ulkeler (UlkeID, UlkeKodu, UlkeAdi) VALUES
        (1, 'TR', N'Türkiye'), (2, 'DE', N'Almanya'), (3, 'US', N'Amerika Birleşik Devletleri'),
        (4, 'KR', N'Güney Kore'), (5, 'CN', N'Çin'), (6, 'NL', N'Hollanda'),
        (7, 'CH', N'İsviçre'), (8, 'JP', N'Japonya');
    SET IDENTITY_INSERT dbo.Ulkeler OFF;

    SET IDENTITY_INSERT dbo.Sehirler ON;
    INSERT dbo.Sehirler (SehirID, UlkeID, SehirAdi) VALUES
        (1, 1, N'İstanbul'), (2, 1, N'Ankara'),  (3, 1, N'İzmir'),     (4, 1, N'Bursa'),
        (5, 1, N'Antalya'),  (6, 1, N'Adana'),   (7, 1, N'Konya'),     (8, 1, N'Gaziantep'),
        (9, 1, N'Kocaeli'),  (10, 1, N'Kayseri'), (11, 2, N'Berlin'),  (12, 5, N'Shenzhen');
    SET IDENTITY_INSERT dbo.Sehirler OFF;

    /* ------------------------------------------------------------
       Kategoriler (4 seviyeye kadar; seviye seviye eklenir)
       ------------------------------------------------------------ */
    SET IDENTITY_INSERT dbo.Kategoriler ON;
    INSERT dbo.Kategoriler (KategoriID, UstKategoriID, KategoriAdi) VALUES
        (1, NULL, N'Elektronik'), (2, NULL, N'Ev ve Yaşam'), (3, NULL, N'Gıda ve İçecek'), (4, NULL, N'Kişisel Bakım');
    INSERT dbo.Kategoriler (KategoriID, UstKategoriID, KategoriAdi) VALUES
        (5, 1, N'Bilgisayar'), (6, 1, N'Telefon'), (17, 1, N'Televizyon'),
        (11, 2, N'Küçük Ev Aletleri'), (12, 2, N'Temizlik'),
        (13, 3, N'Kahve ve Çay'), (14, 3, N'Atıştırmalık'),
        (15, 4, N'Cilt Bakımı'), (16, 4, N'Saç Bakımı');
    INSERT dbo.Kategoriler (KategoriID, UstKategoriID, KategoriAdi) VALUES
        (7, 5, N'Dizüstü Bilgisayar'), (8, 5, N'Çevre Birimleri'),
        (9, 6, N'Akıllı Telefon'), (10, 6, N'Telefon Aksesuarları');
    INSERT dbo.Kategoriler (KategoriID, UstKategoriID, KategoriAdi) VALUES
        (18, 8, N'Klavye ve Mouse');
    SET IDENTITY_INSERT dbo.Kategoriler OFF;

    /* ------------------------------------------------------------
       Markalar / Ürünler
       ------------------------------------------------------------ */
    SET IDENTITY_INSERT dbo.Markalar ON;
    INSERT dbo.Markalar (MarkaID, MarkaAdi, MenseUlkeID) VALUES
        (1, N'Arçelik', 1), (2, N'Vestel', 1), (3, N'Samsung', 4), (4, N'Apple', 3), (5, N'Lenovo', 5),
        (6, N'Logitech', 7), (7, N'Philips', 6), (8, N'Bosch', 2), (9, N'Ülker', 1), (10, N'Eti', 1),
        (11, N'Doğadan', 1), (12, N'Nescafé', 7), (13, N'Nivea', 2), (14, N'Elidor', 1), (15, N'Xiaomi', 5);
    SET IDENTITY_INSERT dbo.Markalar OFF;

    SET IDENTITY_INSERT dbo.Urunler ON;
    INSERT dbo.Urunler (UrunID, UrunKodu, UrunAdi, KategoriID, MarkaID, BirimFiyat, OlusturmaTarihi) VALUES
        ( 1, 'ELK-NB-001', N'Lenovo IdeaPad Slim 5 14"',            7,  5, 32999.00, DATEADD(DAY, -500, @Simdi)),
        ( 2, 'ELK-NB-002', N'Apple MacBook Air 13" M3',             7,  4, 52999.00, DATEADD(DAY, -500, @Simdi)),
        ( 3, 'ELK-NB-003', N'Lenovo ThinkPad E14',                  7,  5, 38499.00, DATEADD(DAY, -500, @Simdi)),
        ( 4, 'ELK-CB-001', N'Logitech MX Keys S Klavye',           18,  6,  4299.00, DATEADD(DAY, -500, @Simdi)),
        ( 5, 'ELK-CB-002', N'Logitech MX Master 3S Mouse',         18,  6,  3899.00, DATEADD(DAY, -500, @Simdi)),
        ( 6, 'ELK-CB-003', N'Samsung 27" Monitör',                  8,  3,  8999.00, DATEADD(DAY, -500, @Simdi)),
        ( 7, 'ELK-CB-004', N'Logitech C920 Web Kamerası',           8,  6,  2799.00, DATEADD(DAY, -500, @Simdi)),
        ( 8, 'ELK-TL-001', N'Samsung Galaxy S24',                   9,  3, 44999.00, DATEADD(DAY, -500, @Simdi)),
        ( 9, 'ELK-TL-002', N'Apple iPhone 15',                      9,  4, 54999.00, DATEADD(DAY, -500, @Simdi)),
        (10, 'ELK-TL-003', N'Xiaomi Redmi Note 13',                 9, 15, 12999.00, DATEADD(DAY, -500, @Simdi)),
        (11, 'ELK-TA-001', N'Samsung 25W Hızlı Şarj Adaptörü',     10,  3,   599.00, DATEADD(DAY, -500, @Simdi)),
        (12, 'ELK-TA-002', N'Xiaomi 10000 mAh Powerbank',          10, 15,   899.00, DATEADD(DAY, -500, @Simdi)),
        (13, 'ELK-TA-003', N'Apple USB-C Şarj Kablosu 1 m',        10,  4,   749.00, DATEADD(DAY, -500, @Simdi)),
        (14, 'ELK-TV-001', N'Vestel 55" 4K Smart TV',              17,  2, 21999.00, DATEADD(DAY, -500, @Simdi)),
        (15, 'ELK-TV-002', N'Samsung 65" QLED TV',                 17,  3, 42999.00, DATEADD(DAY, -500, @Simdi)),
        (16, 'EVY-KE-001', N'Arçelik Türk Kahvesi Makinesi',       11,  1,  2899.00, DATEADD(DAY, -500, @Simdi)),
        (17, 'EVY-KE-002', N'Philips Airfryer XL',                 11,  7,  6499.00, DATEADD(DAY, -500, @Simdi)),
        (18, 'EVY-KE-003', N'Bosch El Blenderi',                   11,  8,  2499.00, DATEADD(DAY, -500, @Simdi)),
        (19, 'EVY-KE-004', N'Arçelik Çay Makinesi',                11,  1,  3299.00, DATEADD(DAY, -500, @Simdi)),
        (20, 'EVY-TM-001', N'Philips Dikey Süpürge',               12,  7, 11999.00, DATEADD(DAY, -500, @Simdi)),
        (21, 'EVY-TM-002', N'Bosch Toz Torbasız Süpürge',          12,  8,  7499.00, DATEADD(DAY, -500, @Simdi)),
        (22, 'GID-KC-001', N'Nescafé Gold 200 g',                  13, 12,   389.90, DATEADD(DAY, -500, @Simdi)),
        (23, 'GID-KC-002', N'Doğadan Yeşil Çay 20''li',            13, 11,    64.90, DATEADD(DAY, -500, @Simdi)),
        (24, 'GID-KC-003', N'Doğadan Earl Grey 25''li',            13, 11,    74.90, DATEADD(DAY, -500, @Simdi)),
        (25, 'GID-AT-001', N'Ülker Çikolatalı Gofret 24''lü Koli', 14,  9,   299.90, DATEADD(DAY, -500, @Simdi)),
        (26, 'GID-AT-002', N'Eti Burçak 12''li Koli',              14, 10,   239.90, DATEADD(DAY, -500, @Simdi)),
        (27, 'KSB-CB-001', N'Nivea Nemlendirici Krem 200 ml',      15, 13,   219.90, DATEADD(DAY, -500, @Simdi)),
        (28, 'KSB-CB-002', N'Nivea Güneş Kremi SPF50',             15, 13,   449.90, DATEADD(DAY, -500, @Simdi)),
        (29, 'KSB-SB-001', N'Elidor Şampuan 650 ml',               16, 14,   159.90, DATEADD(DAY, -500, @Simdi)),
        (30, 'KSB-SB-002', N'Philips Saç Kurutma Makinesi',        16,  7,  1899.00, DATEADD(DAY, -500, @Simdi));
    SET IDENTITY_INSERT dbo.Urunler OFF;

    /* Fiyat geçmişi: zincir tutarlı, son YeniFiyat = Urunler.BirimFiyat */
    INSERT dbo.FiyatGecmisi (UrunID, EskiFiyat, YeniFiyat, DegisimTarihi, DegistirenKullanici)
    SELECT f.UrunID, f.EskiFiyat, f.YeniFiyat,
           DATEADD(HOUR, 10, CAST(DATEADD(DAY, -f.GunOnce, @Bugun) AS DATETIME2(3))),
           N'fiyat.yonetimi'
    FROM (VALUES
        ( 2, 49999.00, 52999.00, 330),
        (22,   329.90,   359.90, 300),
        (25,   249.90,   279.90, 270),
        (16,  2499.00,  2899.00, 240),
        ( 9, 49999.00, 54999.00, 200),
        (17,  5999.00,  6499.00, 180),
        ( 1, 29999.00, 32999.00, 150),
        (22,   359.90,   389.90, 120),
        (27,   199.90,   219.90, 100),
        ( 8, 49999.00, 44999.00,  90),
        (14, 23999.00, 21999.00,  60),
        (25,   279.90,   299.90,  45)
    ) f (UrunID, EskiFiyat, YeniFiyat, GunOnce);

    /* ------------------------------------------------------------
       Tedarikçiler / Ürün-Tedarikçi
       ------------------------------------------------------------ */
    SET IDENTITY_INSERT dbo.Tedarikciler ON;
    INSERT dbo.Tedarikciler (TedarikciID, FirmaAdi, VergiNo, SehirID, Email, Telefon) VALUES
        (1, N'Anadolu Elektronik Dağıtım A.Ş.',        '1110000001',  1, 'satis@anadoluelektronik.com.tr', '02124440001'),
        (2, N'Ege Beyaz Eşya Tedarik Ltd. Şti.',       '1110000002',  3, 'info@egebeyazesya.com.tr',       '02324440002'),
        (3, N'Marmara Gıda Toptan A.Ş.',               '1110000003',  4, 'siparis@marmaragida.com.tr',     '02244440003'),
        (4, N'Başkent Kozmetik Dağıtım Ltd. Şti.',     '1110000004',  2, 'info@baskentkozmetik.com.tr',    '03124440004'),
        (5, N'Shenzhen Global Electronics Co. Ltd.',   '1110000005', 12, 'sales@sz-global.cn',             '8675544400005'),
        (6, N'Rhein Haushaltsgeräte GmbH',             '1110000006', 11, 'vertrieb@rhein-hg.de',           '4930444000006');
    SET IDENTITY_INSERT dbo.Tedarikciler OFF;

    -- Tercih edilen (ana) tedarikçi
    INSERT dbo.UrunTedarikci (UrunID, TedarikciID, AlisFiyati, TedarikSuresiGun, TercihEdilenMi)
    SELECT u.UrunID,
           CASE WHEN u.UrunID BETWEEN  1 AND 15 THEN 1
                WHEN u.UrunID BETWEEN 16 AND 21 THEN 2
                WHEN u.UrunID BETWEEN 22 AND 26 THEN 3
                ELSE 4 END,
           CAST(ROUND(u.BirimFiyat * 0.72, 2) AS DECIMAL(18,2)), 5, 1
    FROM dbo.Urunler u;

    -- Alternatif tedarikçiler (daha ucuz, daha uzun tedarik süresi)
    INSERT dbo.UrunTedarikci (UrunID, TedarikciID, AlisFiyati, TedarikSuresiGun, TercihEdilenMi)
    SELECT u.UrunID, a.TedarikciID, CAST(ROUND(u.BirimFiyat * 0.68, 2) AS DECIMAL(18,2)), a.Sure, 0
    FROM dbo.Urunler u
    JOIN (VALUES (1, 5, 30), (3, 5, 30), (6, 5, 30), (10, 5, 30), (12, 5, 30),
                 (18, 6, 21), (21, 6, 21), (30, 2, 10)) a (UrunID, TedarikciID, Sure)
      ON a.UrunID = u.UrunID;

    /* ------------------------------------------------------------
       Depolar
       ------------------------------------------------------------ */
    SET IDENTITY_INSERT dbo.Depolar ON;
    INSERT dbo.Depolar (DepoID, DepoKodu, DepoAdi, SehirID) VALUES
        (1, 'IST-01', N'İstanbul Hadımköy Ana Depo', 1),
        (2, 'ANK-01', N'Ankara Sincan Bölge Deposu', 2),
        (3, 'IZM-01', N'İzmir Kemalpaşa Bölge Deposu', 3),
        (4, 'BRS-01', N'Bursa Nilüfer Bölge Deposu', 4);
    SET IDENTITY_INSERT dbo.Depolar OFF;

    /* ------------------------------------------------------------
       Departmanlar / Çalışanlar (hiyerarşi seviye seviye)
       ------------------------------------------------------------ */
    SET IDENTITY_INSERT dbo.Departmanlar ON;
    INSERT dbo.Departmanlar (DepartmanID, DepartmanAdi) VALUES
        (1, N'Genel Müdürlük'), (2, N'Kurumsal Satış'), (3, N'Bireysel Satış'), (4, N'Bölge Satış'),
        (5, N'Telesatış'), (6, N'Depo ve Lojistik'), (7, N'Finans');
    SET IDENTITY_INSERT dbo.Departmanlar OFF;

    SET IDENTITY_INSERT dbo.Calisanlar ON;
    INSERT dbo.Calisanlar (CalisanID, DepartmanID, YoneticiID, Ad, Soyad, Email, Unvan, IseGirisTarihi) VALUES
        (1, 1, NULL, N'Ahmet', N'Yılmaz', 'ahmet.yilmaz@dagitim.com.tr', N'Genel Müdür', '2015-03-02');
    INSERT dbo.Calisanlar (CalisanID, DepartmanID, YoneticiID, Ad, Soyad, Email, Unvan, IseGirisTarihi) VALUES
        (2, 2, 1, N'Elif',  N'Kaya',   'elif.kaya@dagitim.com.tr',    N'Kurumsal Satış Müdürü',   '2017-06-12'),
        (3, 3, 1, N'Murat', N'Demir',  'murat.demir@dagitim.com.tr',  N'Bireysel Satış Müdürü',   '2018-01-08'),
        (4, 4, 1, N'Zeynep',N'Çelik',  'zeynep.celik@dagitim.com.tr', N'Bölge Satış Müdürü',      '2018-09-17'),
        (5, 5, 1, N'Can',   N'Arslan', 'can.arslan@dagitim.com.tr',   N'Telesatış Müdürü',        '2019-04-01'),
        (6, 6, 1, N'Hakan', N'Şahin',  'hakan.sahin@dagitim.com.tr',  N'Depo ve Lojistik Müdürü', '2016-11-21'),
        (7, 7, 1, N'Ayşe',  N'Koç',    'ayse.koc@dagitim.com.tr',     N'Finans Müdürü',           '2016-02-15');
    INSERT dbo.Calisanlar (CalisanID, DepartmanID, YoneticiID, Ad, Soyad, Email, Unvan, IseGirisTarihi) VALUES
        ( 8, 2, 2, N'Burak',  N'Öztürk',  'burak.ozturk@dagitim.com.tr',  N'Kurumsal Satış Uzmanı',  '2019-02-04'),
        ( 9, 2, 2, N'Selin',  N'Aydın',   'selin.aydin@dagitim.com.tr',   N'Kurumsal Satış Uzmanı',  '2020-05-18'),
        (10, 2, 2, N'Emre',   N'Doğan',   'emre.dogan@dagitim.com.tr',    N'Kurumsal Satış Uzmanı',  '2021-09-06'),
        (11, 2, 2, N'Deniz',  N'Kılıç',   'deniz.kilic@dagitim.com.tr',   N'Kurumsal Satış Uzmanı',  '2022-03-14'),
        (12, 3, 3, N'Merve',  N'Aslan',   'merve.aslan@dagitim.com.tr',   N'Satış Danışmanı',        '2019-07-01'),
        (13, 3, 3, N'Oğuz',   N'Polat',   'oguz.polat@dagitim.com.tr',    N'Satış Danışmanı',        '2020-10-12'),
        (14, 3, 3, N'Gizem',  N'Erdem',   'gizem.erdem@dagitim.com.tr',   N'Satış Danışmanı',        '2021-01-25'),
        (15, 3, 3, N'Kerem',  N'Yıldız',  'kerem.yildiz@dagitim.com.tr',  N'Satış Danışmanı',        '2023-04-03'),
        (16, 4, 4, N'Serkan', N'Güneş',   'serkan.gunes@dagitim.com.tr',  N'Bölge Satış Temsilcisi', '2019-11-11'),
        (17, 4, 4, N'Ebru',   N'Tekin',   'ebru.tekin@dagitim.com.tr',    N'Bölge Satış Temsilcisi', '2020-08-24'),
        (18, 4, 4, N'Volkan', N'Kara',    'volkan.kara@dagitim.com.tr',   N'Bölge Satış Temsilcisi', '2022-06-06'),
        (19, 4, 4, N'Pınar',  N'Özdemir', 'pinar.ozdemir@dagitim.com.tr', N'Bölge Satış Temsilcisi', '2023-01-16'),
        (20, 5, 5, N'Tolga',  N'Acar',    'tolga.acar@dagitim.com.tr',    N'Telesatış Temsilcisi',   '2021-02-22'),
        (21, 5, 5, N'Ceren',  N'Bulut',   'ceren.bulut@dagitim.com.tr',   N'Telesatış Temsilcisi',   '2021-12-13'),
        (22, 5, 5, N'Barış',  N'Uçar',    'baris.ucar@dagitim.com.tr',    N'Telesatış Temsilcisi',   '2022-09-05'),
        (23, 5, 5, N'İrem',   N'Şen',     'irem.sen@dagitim.com.tr',      N'Telesatış Temsilcisi',   '2024-02-19'),
        (24, 6, 6, N'Ali',    N'Yurt',    'ali.yurt@dagitim.com.tr',      N'Depo Sorumlusu',         '2018-05-07'),
        (25, 7, 7, N'Fatma',  N'Ateş',    'fatma.ates@dagitim.com.tr',    N'Muhasebe Uzmanı',        '2019-03-18');
    SET IDENTITY_INSERT dbo.Calisanlar OFF;

    /* ------------------------------------------------------------
       Müşteriler: 1-40 bireysel, 41-60 kurumsal
       ------------------------------------------------------------ */
    CREATE TABLE #MusteriSehir (MusteriID INT PRIMARY KEY, SehirID INT NOT NULL);

    SET IDENTITY_INSERT dbo.Musteriler ON;

    WITH ad AS (SELECT i, Ad FROM (VALUES (1, N'Ali'), (2, N'Ayşe'), (3, N'Mehmet'), (4, N'Fatma'),
                                          (5, N'Mustafa'), (6, N'Emine'), (7, N'Hüseyin'), (8, N'Zeynep')) v (i, Ad)),
         soyad AS (SELECT j, Soyad FROM (VALUES (1, N'Yılmaz'), (2, N'Kaya'), (3, N'Demir'),
                                                (4, N'Şahin'), (5, N'Çelik')) v (j, Soyad)),
         x AS (SELECT (a.i - 1) * 5 + s.j AS MusteriID, a.Ad, s.Soyad FROM ad a CROSS JOIN soyad s)
    INSERT dbo.Musteriler (MusteriID, MusteriTipi, Ad, Soyad, FirmaAdi, VergiNo, Email, Telefon, Segment, KayitTarihi)
    SELECT x.MusteriID, 'B', x.Ad, x.Soyad, NULL,
           CASE WHEN x.MusteriID % 2 = 1 THEN CONCAT('1', RIGHT(CONCAT('0000000000', x.MusteriID * 104729), 10)) END,
           CONCAT(TRANSLATE(LOWER(x.Ad), N'çğıöşü', N'cgiosu'), '.',
                  TRANSLATE(LOWER(x.Soyad), N'çğıöşü', N'cgiosu'), x.MusteriID, '@ornekmail.com'),
           CONCAT('05', 30 + x.MusteriID % 25, RIGHT(CONCAT('0000000', x.MusteriID * 7331), 7)),
           CASE WHEN x.MusteriID % 10 = 0 THEN 'GOLD' WHEN x.MusteriID % 4 = 0 THEN 'SILVER' ELSE 'STANDART' END,
           DATEADD(DAY, -(420 + x.MusteriID * 9), @Simdi)
    FROM x;

    INSERT #MusteriSehir (MusteriID, SehirID)
    SELECT m.MusteriID,
           CASE WHEN dbo.tmp_Rnd('sehir', m.MusteriID, 10) < 4 THEN 1
                ELSE 2 + dbo.tmp_Rnd('sehir2', m.MusteriID, 9) END
    FROM dbo.Musteriler m;

    DECLARE @Kurumsal TABLE (MusteriID INT, FirmaAdi NVARCHAR(150), Email VARCHAR(256), SehirID INT, Segment VARCHAR(10));
    INSERT @Kurumsal VALUES
        (41, N'Atlas Teknoloji A.Ş.',                 'satinalma@atlasteknoloji.com.tr',  1, 'PLATINUM'),
        (42, N'Boğaziçi Ofis Çözümleri Ltd. Şti.',    'info@bogaziciofis.com.tr',         1, 'PLATINUM'),
        (43, N'Kuzey Yazılım A.Ş.',                   'it@kuzeyyazilim.com.tr',           2, 'PLATINUM'),
        (44, N'Ege Otelcilik A.Ş.',                   'satinalma@egeotelcilik.com.tr',    3, 'PLATINUM'),
        (45, N'Toros Lojistik A.Ş.',                  'info@toroslojistik.com.tr',        6, 'PLATINUM'),
        (46, N'Anka Mimarlık Ltd. Şti.',              'ofis@ankamimarlik.com.tr',         2, 'GOLD'),
        (47, N'Kapadokya Turizm A.Ş.',                'info@kapadokyaturizm.com.tr',     10, 'GOLD'),
        (48, N'Marmara Eğitim Kurumları A.Ş.',        'satinalma@marmaraegitim.com.tr',   4, 'GOLD'),
        (49, N'Akdeniz Market Zinciri A.Ş.',          'tedarik@akdenizmarket.com.tr',     5, 'GOLD'),
        (50, N'Nova Sağlık Hizmetleri A.Ş.',          'satinalma@novasaglik.com.tr',      1, 'GOLD'),
        (51, N'Delta İnşaat A.Ş.',                    'info@deltainsaat.com.tr',          7, 'GOLD'),
        (52, N'Orion Danışmanlık Ltd. Şti.',          'ofis@oriondanismanlik.com.tr',     1, 'GOLD'),
        (53, N'Başkent Hukuk Bürosu',                 'buro@baskenthukuk.com.tr',         2, 'SILVER'),
        (54, N'Yıldız Kafe İşletmeleri Ltd. Şti.',    'info@yildizkafe.com.tr',           3, 'SILVER'),
        (55, N'Mavi Ofis Mobilya A.Ş.',               'satis@maviofis.com.tr',            9, 'SILVER'),
        (56, N'Sedef Kuaför Salonları Ltd. Şti.',     'info@sedefkuafor.com.tr',          1, 'SILVER'),
        (57, N'Pusula Muhasebe Ltd. Şti.',            'ofis@pusulamuhasebe.com.tr',       8, 'SILVER'),
        (58, N'Zirve Spor Kulübü Derneği',            'info@zirvespor.org.tr',            4, 'SILVER'),
        (59, N'Lale Restoran Grubu A.Ş.',             'satinalma@lalerestoran.com.tr',    5, 'SILVER'),
        (60, N'Kuzgun Oyun Stüdyosu A.Ş.',            'hello@kuzgunoyun.com.tr',          1, 'SILVER');

    INSERT dbo.Musteriler (MusteriID, MusteriTipi, Ad, Soyad, FirmaAdi, VergiNo, Email, Telefon, Segment, KayitTarihi)
    SELECT k.MusteriID, 'K', NULL, NULL, k.FirmaAdi,
           CONCAT('3', RIGHT(CONCAT('000000000', k.MusteriID * 7919), 9)),
           k.Email,
           CONCAT('0', CHOOSE(k.SehirID, '212', '312', '232', '224', '242', '322', '332', '342', '262', '352'),
                  RIGHT(CONCAT('0000000', k.MusteriID * 7331), 7)),
           k.Segment,
           DATEADD(DAY, -(450 + k.MusteriID * 3), @Simdi)
    FROM @Kurumsal k;

    SET IDENTITY_INSERT dbo.Musteriler OFF;

    INSERT #MusteriSehir (MusteriID, SehirID) SELECT MusteriID, SehirID FROM @Kurumsal;

    /* Adresler: herkese bir varsayılan adres + bazılarına ikinci adres */
    INSERT dbo.MusteriAdresleri (MusteriID, SehirID, AdresBasligi, AcikAdres, PostaKodu, VarsayilanMi)
    SELECT m.MusteriID, ms.SehirID,
           CASE m.MusteriTipi WHEN 'B' THEN N'Ev' ELSE N'Merkez' END,
           CONCAT(CHOOSE(dbo.tmp_Rnd('mah', m.MusteriID, 6) + 1,
                         N'Cumhuriyet', N'Atatürk', N'Yenimahalle', N'Bahçelievler', N'Fatih', N'Esentepe'),
                  N' Mah. ', dbo.tmp_Rnd('sok', m.MusteriID, 120) + 1, N'. Sok. No:', dbo.tmp_Rnd('no', m.MusteriID, 80) + 1),
           CONCAT(CHOOSE(ms.SehirID, '34', '06', '35', '16', '07', '01', '42', '27', '41', '38'),
                  RIGHT(CONCAT('000', dbo.tmp_Rnd('pk', m.MusteriID, 1000)), 3)),
           1
    FROM dbo.Musteriler m
    JOIN #MusteriSehir ms ON ms.MusteriID = m.MusteriID;

    INSERT dbo.MusteriAdresleri (MusteriID, SehirID, AdresBasligi, AcikAdres, PostaKodu, VarsayilanMi)
    SELECT m.MusteriID, s.SehirID,
           CASE m.MusteriTipi WHEN 'B' THEN N'İş' ELSE N'Şube' END,
           CONCAT(N'Organize Sanayi Bölgesi ', dbo.tmp_Rnd('osb', m.MusteriID, 9) + 1, N'. Cad. No:', dbo.tmp_Rnd('osbno', m.MusteriID, 60) + 1),
           CONCAT(CHOOSE(s.SehirID, '34', '06', '35', '16', '07', '01', '42', '27', '41', '38'),
                  RIGHT(CONCAT('000', dbo.tmp_Rnd('pk2', m.MusteriID, 1000)), 3)),
           0
    FROM dbo.Musteriler m
    CROSS APPLY (SELECT CASE WHEN m.MusteriTipi = 'B' THEN 1 ELSE (m.MusteriID % 3) + 2 END AS SehirID) s
    WHERE (m.MusteriTipi = 'B' AND m.MusteriID % 4 = 0)
       OR (m.MusteriTipi = 'K' AND m.MusteriID BETWEEN 41 AND 50);

    /* ------------------------------------------------------------
       Siparişler (önce geçici tabloda üretilir)
       - %35'i ilk 10 kurumsal müşteriden (41-50, PLATINUM/GOLD) gelir;
         böylece sadakat indirimi (12 ayda 10+ sipariş) gerçekten oluşur
       - Depo: adresin şehrine göre en yakın depo
       - Satış temsilcisi: kurumsal -> Kurumsal Satış,
         İstanbul bireysel -> Bireysel Satış / Telesatış, diğer -> Bölge Satış
       ------------------------------------------------------------ */
    CREATE TABLE #Sip
    (
        SiparisID      INT           NOT NULL PRIMARY KEY,
        MusteriID      INT           NOT NULL,
        MusteriTipi    CHAR(1)       NOT NULL,
        AdresID        INT           NOT NULL,
        DepoID         INT           NOT NULL,
        CalisanID      INT           NOT NULL,
        SiparisTarihi  DATETIME2(0)  NOT NULL,
        GunOnce        INT           NOT NULL,
        SatirSayisi    INT           NOT NULL,
        IndirimOrani   DECIMAL(5,2)  NOT NULL DEFAULT (0)
    );

    WITH s AS
    (
        SELECT  n AS k,
                CASE WHEN dbo.tmp_Rnd('seg', n, 100) < 35 THEN 41 + dbo.tmp_Rnd('kur', n, 10)
                     ELSE 1 + dbo.tmp_Rnd('mus', n, 60) END            AS MusteriID,
                400 - ((n - 1) * 399) / (@SiparisSayisi - 1)          AS GunOnce,
                dbo.tmp_Rnd('dak', n, 600)                             AS Dakika,
                dbo.tmp_Rnd('sat', n, 4) + 1                           AS SatirSayisi
        FROM #N
        WHERE n <= @SiparisSayisi
    )
    INSERT #Sip (SiparisID, MusteriID, MusteriTipi, AdresID, DepoID, CalisanID, SiparisTarihi, GunOnce, SatirSayisi)
    SELECT  s.k, s.MusteriID, m.MusteriTipi, a.AdresID, d.DepoID, c.CalisanID,
            DATEADD(MINUTE, 480 + s.Dakika, CAST(DATEADD(DAY, -s.GunOnce, @Bugun) AS DATETIME2(0))),
            s.GunOnce, s.SatirSayisi
    FROM s
    JOIN dbo.Musteriler m ON m.MusteriID = s.MusteriID
    CROSS APPLY
    (
        SELECT x.AdresID, x.SehirID
        FROM (SELECT ma.AdresID, ma.SehirID,
                     ROW_NUMBER() OVER (ORDER BY ma.AdresID) AS rn,
                     COUNT(*)     OVER ()                    AS cnt
              FROM dbo.MusteriAdresleri ma
              WHERE ma.MusteriID = s.MusteriID) x
        WHERE x.rn = dbo.tmp_Rnd('adr', s.k, x.cnt) + 1
    ) a
    CROSS APPLY (SELECT CASE WHEN a.SehirID IN (1, 9) THEN 1
                             WHEN a.SehirID IN (3, 5) THEN 3
                             WHEN a.SehirID = 4       THEN 4
                             ELSE 2 END AS DepoID) d
    CROSS APPLY (SELECT CASE WHEN m.MusteriTipi = 'K' THEN 8 + dbo.tmp_Rnd('cal', s.k, 4)
                             WHEN a.SehirID = 1 THEN CASE WHEN dbo.tmp_Rnd('kanal', s.k, 2) = 0 THEN 12 ELSE 20 END
                                                     + dbo.tmp_Rnd('cal', s.k, 4)
                             ELSE 16 + dbo.tmp_Rnd('cal', s.k, 4) END AS CalisanID) c;

    /* İndirim kuralı (03_sp.sql'deki dbo.fn_MusteriIndirimOrani ile aynı):
       Segment: STANDART 0, SILVER 3, GOLD 5, PLATINUM 8
       + son 12 ayda 10 veya daha fazla (iptal olmayan) sipariş -> +2
       Üst sınır: %10 */
    UPDATE s
    SET    IndirimOrani = CAST(CASE WHEN seg.Oran + sad.Bonus > 10 THEN 10 ELSE seg.Oran + sad.Bonus END AS DECIMAL(5,2))
    FROM   #Sip s
    JOIN   dbo.Musteriler m ON m.MusteriID = s.MusteriID
    CROSS APPLY (SELECT CASE m.Segment WHEN 'SILVER' THEN 3 WHEN 'GOLD' THEN 5 WHEN 'PLATINUM' THEN 8 ELSE 0 END AS Oran) seg
    CROSS APPLY (SELECT CASE WHEN COUNT(*) >= 10 THEN 2 ELSE 0 END AS Bonus
                 FROM #Sip p
                 WHERE p.MusteriID = s.MusteriID
                   AND p.SiparisTarihi <  s.SiparisTarihi
                   AND p.SiparisTarihi >= DATEADD(MONTH, -12, s.SiparisTarihi)) sad;

    SET IDENTITY_INSERT dbo.Siparisler ON;
    INSERT dbo.Siparisler (SiparisID, MusteriID, AdresID, DepoID, CalisanID, SiparisTarihi, IndirimOrani)
    SELECT SiparisID, MusteriID, AdresID, DepoID, CalisanID, SiparisTarihi, IndirimOrani
    FROM #Sip;
    SET IDENTITY_INSERT dbo.Siparisler OFF;

    /* Sipariş detayları: sipariş başına 1-4 farklı ürün,
       fiyat = sipariş tarihindeki geçerli fiyat (FiyatGecmisi'nden) */
    INSERT dbo.SiparisDetaylari (SiparisID, UrunID, Miktar, BirimFiyat, IndirimOrani)
    SELECT  s.SiparisID, u.UrunID, q.Miktar, fp.Fiyat, s.IndirimOrani
    FROM    #Sip s
    JOIN    #N j ON j.n <= s.SatirSayisi
    CROSS APPLY (SELECT ((dbo.tmp_Rnd('urn', s.SiparisID, 30) + (j.n - 1) * 7) % 30) + 1 AS UrunID) p
    JOIN    dbo.Urunler u ON u.UrunID = p.UrunID
    CROSS APPLY
    (
        SELECT COALESCE(
                 (SELECT TOP (1) f.YeniFiyat FROM dbo.FiyatGecmisi f
                  WHERE f.UrunID = u.UrunID AND f.DegisimTarihi <= s.SiparisTarihi
                  ORDER BY f.DegisimTarihi DESC),
                 (SELECT TOP (1) f.EskiFiyat FROM dbo.FiyatGecmisi f
                  WHERE f.UrunID = u.UrunID AND f.DegisimTarihi > s.SiparisTarihi
                  ORDER BY f.DegisimTarihi ASC),
                 u.BirimFiyat) AS Fiyat
    ) fp
    CROSS APPLY (SELECT dbo.tmp_Rnd('mik', s.SiparisID * 10 + j.n, 1000) AS r) rr
    CROSS APPLY
    (
        SELECT CASE WHEN u.BirimFiyat < 1000 THEN CASE s.MusteriTipi WHEN 'K' THEN 20 + rr.r % 181 ELSE 1 + rr.r % 10 END
                    ELSE CASE s.MusteriTipi WHEN 'K' THEN 1 + rr.r % 8 ELSE 1 + CASE WHEN rr.r % 10 = 0 THEN 1 ELSE 0 END END
               END AS Miktar
    ) q;

    /* Sipariş başlık tutarları */
    UPDATE s
    SET    BrutTutar     = t.Brut,
           IndirimTutari = t.Brut - t.Net,
           NetTutar      = t.Net
    FROM   dbo.Siparisler s
    JOIN  (SELECT SiparisID,
                  SUM(Miktar * BirimFiyat) AS Brut,
                  SUM(SatirTutari)         AS Net
           FROM dbo.SiparisDetaylari
           GROUP BY SiparisID) t ON t.SiparisID = s.SiparisID;

    /* ------------------------------------------------------------
       Kargolar + sipariş durumları
       GunOnce <= 2      : yarısı HAZIRLANIYOR kaydı, yarısı kargo kaydı yok
       GunOnce 3..7      : YOLDA
       GunOnce  > 7      : TESLIM_EDILDI (her 25. sipariş takılı: kargoya verilmemiş)
       ------------------------------------------------------------ */
    INSERT dbo.Kargolar (SiparisID, KargoFirmasi, TakipNo, Durum, KargoyaVerilisTarihi, TeslimTarihi, KargoUcreti)
    SELECT  s.SiparisID,
            CHOOSE(dbo.tmp_Rnd('kargo', s.SiparisID, 5) + 1,
                   N'Yurtiçi Kargo', N'Aras Kargo', N'MNG Kargo', N'Sürat Kargo', N'PTT Kargo'),
            CASE WHEN g.Durum = 'HAZIRLANIYOR' THEN NULL
                 ELSE CONCAT('TK', RIGHT(CONCAT('0000000', s.SiparisID), 7), dbo.tmp_Rnd('takip', s.SiparisID, 90) + 10) END,
            g.Durum,
            CASE WHEN g.Durum = 'HAZIRLANIYOR' THEN NULL ELSE g.Verilis END,
            CASE WHEN g.Durum = 'TESLIM_EDILDI'
                 THEN DATEADD(HOUR, 24 + dbo.tmp_Rnd('teslim', s.SiparisID, 48), g.Verilis) END,
            CASE WHEN s.MusteriTipi = 'B' AND o.NetTutar < 1000 THEN 49.90 ELSE 0 END
    FROM    #Sip s
    JOIN    dbo.Siparisler o ON o.SiparisID = s.SiparisID
    CROSS APPLY
    (
        SELECT CASE WHEN s.GunOnce <= 2 THEN 'HAZIRLANIYOR'
                    WHEN s.GunOnce <= 7 THEN 'YOLDA'
                    ELSE 'TESLIM_EDILDI' END AS Durum,
               DATEADD(HOUR, 20 + dbo.tmp_Rnd('verilis', s.SiparisID, 8), s.SiparisTarihi) AS Verilis
    ) g
    WHERE NOT (s.GunOnce <= 2 AND s.SiparisID % 2 = 1)      -- son 2 günün yarısında kargo kaydı yok
      AND NOT (s.GunOnce > 7 AND s.SiparisID % 25 = 0);     -- takılı kalmış eski siparişler

    UPDATE o
    SET    Durum = CASE k.Durum
                       WHEN 'TESLIM_EDILDI' THEN 'TESLIM_EDILDI'
                       WHEN 'YOLDA'         THEN 'KARGODA'
                       WHEN 'HAZIRLANIYOR'  THEN 'HAZIRLANIYOR'
                       ELSE CASE WHEN s.GunOnce > 7 THEN 'HAZIRLANIYOR' ELSE 'OLUSTURULDU' END
                   END
    FROM   dbo.Siparisler o
    JOIN   #Sip s ON s.SiparisID = o.SiparisID
    LEFT JOIN dbo.Kargolar k ON k.SiparisID = o.SiparisID;

    /* ------------------------------------------------------------
       Ödemeler
       GunOnce <= 2  : BEKLIYOR (bireysel kapıda, kurumsal havale)
       her 17.       : havale bekleniyor (BEKLIYOR)
       her 29.       : kısmi ödeme (%50 TAMAMLANDI)
       diğerleri     : TAMAMLANDI; her 23.'de önce BASARISIZ deneme
       ------------------------------------------------------------ */
    -- Başarısız denemeler
    INSERT dbo.Odemeler (SiparisID, OdemeTarihi, Tutar, OdemeYontemi, Durum, IslemRefNo)
    SELECT s.SiparisID, DATEADD(MINUTE, 3, s.SiparisTarihi), o.NetTutar, 'KREDI_KARTI', 'BASARISIZ',
           CONCAT('PAY', RIGHT(CONCAT('000000', s.SiparisID), 6), '-F')
    FROM #Sip s
    JOIN dbo.Siparisler o ON o.SiparisID = s.SiparisID
    WHERE s.GunOnce > 2 AND s.SiparisID % 17 <> 0 AND s.SiparisID % 29 <> 0 AND s.SiparisID % 23 = 0;

    -- Ana ödeme kayıtları
    INSERT dbo.Odemeler (SiparisID, OdemeTarihi, Tutar, OdemeYontemi, Durum, IslemRefNo)
    SELECT  s.SiparisID,
            DATEADD(MINUTE, 5, s.SiparisTarihi),
            CASE WHEN s.GunOnce > 2 AND s.SiparisID % 17 <> 0 AND s.SiparisID % 29 = 0
                 THEN CAST(ROUND(o.NetTutar / 2, 2) AS DECIMAL(18,2))
                 ELSE o.NetTutar END,
            CASE WHEN s.GunOnce <= 2 THEN CASE s.MusteriTipi WHEN 'B' THEN 'KAPIDA' ELSE 'HAVALE_EFT' END
                 WHEN s.SiparisID % 17 = 0 THEN 'HAVALE_EFT'
                 WHEN s.MusteriTipi = 'K' THEN CASE WHEN s.SiparisID % 3 = 0 THEN 'CARI_HESAP' ELSE 'HAVALE_EFT' END
                 WHEN s.SiparisID % 7 = 0 THEN 'HAVALE_EFT'
                 ELSE 'KREDI_KARTI' END,
            CASE WHEN s.GunOnce <= 2 OR s.SiparisID % 17 = 0 THEN 'BEKLIYOR' ELSE 'TAMAMLANDI' END,
            CASE WHEN s.GunOnce <= 2 OR s.SiparisID % 17 = 0 THEN NULL
                 ELSE CONCAT('PAY', RIGHT(CONCAT('000000', s.SiparisID), 6), '-A') END
    FROM #Sip s
    JOIN dbo.Siparisler o ON o.SiparisID = s.SiparisID;

    /* ------------------------------------------------------------
       İadeler: teslim edilmiş satırların ~%8'i, kısmi veya tam
       ------------------------------------------------------------ */
    INSERT dbo.Iadeler (SiparisDetayID, Miktar, IadeTarihi, IadeNedeni, Aciklama, CalisanID)
    SELECT  sd.SiparisDetayID,
            1 + dbo.tmp_Rnd('iadem', sd.SiparisDetayID, sd.Miktar),
            CASE WHEN DATEADD(DAY, 2 + dbo.tmp_Rnd('iadet', sd.SiparisDetayID, 10), k.TeslimTarihi) > DATEADD(HOUR, -1, @Simdi)
                 THEN DATEADD(HOUR, -1, @Simdi)
                 ELSE DATEADD(DAY, 2 + dbo.tmp_Rnd('iadet', sd.SiparisDetayID, 10), k.TeslimTarihi) END,
            CHOOSE(dbo.tmp_Rnd('neden', sd.SiparisDetayID, 5) + 1,
                   'HASARLI', 'KUSURLU', 'YANLIS_URUN', 'MUSTERI_VAZGECTI', 'DIGER'),
            N'Müşteri iade talebi onaylandı.',
            24
    FROM dbo.SiparisDetaylari sd
    JOIN dbo.Kargolar k ON k.SiparisID = sd.SiparisID AND k.Durum = 'TESLIM_EDILDI'
    WHERE dbo.tmp_Rnd('iade', sd.SiparisDetayID, 100) < 8;

    /* ------------------------------------------------------------
       Stoklar ve stok hareketleri
       Başlangıç alışı = satılan + tampon  ->  Son stok = tampon + iade
       Test için kasıtlı düşük tampon (son stok = tampon + varsa iadeler):
         İzmir  / iPhone 15         -> tampon 2
         Bursa  / Samsung 65" QLED  -> tampon 0
         Ankara / MacBook Air       -> tampon 1
       ------------------------------------------------------------ */
    CREATE TABLE #Stok
    (
        DepoID   INT NOT NULL,
        UrunID   INT NOT NULL,
        Satilan  INT NOT NULL,
        Iade     INT NOT NULL,
        Tampon   INT NOT NULL,
        PRIMARY KEY (DepoID, UrunID)
    );

    INSERT #Stok (DepoID, UrunID, Satilan, Iade, Tampon)
    SELECT  d.DepoID, u.UrunID,
            ISNULL(sat.Miktar, 0),
            ISNULL(ia.Miktar, 0),
            CASE WHEN d.DepoID = 3 AND u.UrunID = 9  THEN 2
                 WHEN d.DepoID = 4 AND u.UrunID = 15 THEN 0
                 WHEN d.DepoID = 2 AND u.UrunID = 2  THEN 1
                 WHEN u.BirimFiyat < 1000 THEN 150 + dbo.tmp_Rnd('tampon', d.DepoID * 100 + u.UrunID, 350)
                 ELSE 8 + dbo.tmp_Rnd('tampon', d.DepoID * 100 + u.UrunID, 40) END
    FROM dbo.Depolar d
    CROSS JOIN dbo.Urunler u
    OUTER APPLY (SELECT SUM(sd.Miktar) AS Miktar
                 FROM dbo.SiparisDetaylari sd
                 JOIN dbo.Siparisler s ON s.SiparisID = sd.SiparisID
                 WHERE s.DepoID = d.DepoID AND sd.UrunID = u.UrunID) sat
    OUTER APPLY (SELECT SUM(i.Miktar) AS Miktar
                 FROM dbo.Iadeler i
                 JOIN dbo.SiparisDetaylari sd ON sd.SiparisDetayID = i.SiparisDetayID
                 JOIN dbo.Siparisler s ON s.SiparisID = sd.SiparisID
                 WHERE s.DepoID = d.DepoID AND sd.UrunID = u.UrunID) ia;

    -- Son stok = başlangıç alışı - satış + iade = tampon + iade (sondaki mutabakat bunu doğrular).
    INSERT dbo.Stoklar (DepoID, UrunID, Miktar, KritikSeviye, SonGuncelleme)
    SELECT  st.DepoID, st.UrunID, st.Tampon + st.Iade,
            CASE WHEN u.BirimFiyat < 1000 THEN 50 ELSE 5 END,
            @Simdi
    FROM #Stok st
    JOIN dbo.Urunler u ON u.UrunID = st.UrunID;

    -- Başlangıç alışları
    INSERT dbo.StokHareketleri (DepoID, UrunID, HareketTipi, Miktar, HareketTarihi, Aciklama, Kullanici)
    SELECT DepoID, UrunID, 'ALIS_GIRIS', Satilan + Tampon,
           DATEADD(HOUR, 9, CAST(DATEADD(DAY, -420, @Bugun) AS DATETIME2(3))),
           N'Açılış stoğu / tedarikçi alışı', N'seed'
    FROM #Stok
    WHERE Satilan + Tampon > 0;

    -- Satış çıkışları
    INSERT dbo.StokHareketleri (DepoID, UrunID, HareketTipi, Miktar, HareketTarihi, SiparisDetayID, Aciklama, Kullanici)
    SELECT s.DepoID, sd.UrunID, 'SATIS_CIKIS', sd.Miktar, s.SiparisTarihi, sd.SiparisDetayID,
           CONCAT(N'Sipariş #', s.SiparisID), N'seed'
    FROM dbo.SiparisDetaylari sd
    JOIN dbo.Siparisler s ON s.SiparisID = sd.SiparisID;

    -- İade girişleri
    INSERT dbo.StokHareketleri (DepoID, UrunID, HareketTipi, Miktar, HareketTarihi, IadeID, Aciklama, Kullanici)
    SELECT s.DepoID, sd.UrunID, 'IADE_GIRIS', i.Miktar, i.IadeTarihi, i.IadeID,
           CONCAT(N'İade #', i.IadeID, N' / Sipariş #', s.SiparisID), N'seed'
    FROM dbo.Iadeler i
    JOIN dbo.SiparisDetaylari sd ON sd.SiparisDetayID = i.SiparisDetayID
    JOIN dbo.Siparisler s ON s.SiparisID = sd.SiparisID;

    /* ------------------------------------------------------------
       Doğrulamalar
       ------------------------------------------------------------ */
    IF (SELECT COUNT(*) FROM dbo.Siparisler) < 200 OR (SELECT COUNT(*) FROM dbo.SiparisDetaylari) < 200
        THROW 50002, N'Sipariş tablolarında en az 200 kayıt olmalı.', 1;

    IF EXISTS (SELECT st.DepoID, st.UrunID
               FROM dbo.Stoklar st
               LEFT JOIN (SELECT DepoID, UrunID, SUM(IsaretliMiktar) AS Toplam
                          FROM dbo.StokHareketleri GROUP BY DepoID, UrunID) h
                 ON h.DepoID = st.DepoID AND h.UrunID = st.UrunID
               WHERE st.Miktar <> ISNULL(h.Toplam, 0))
        THROW 50003, N'Stok mutabakatı başarısız: Stoklar <> SUM(StokHareketleri).', 1;

    IF EXISTS (SELECT 1 FROM dbo.Iadeler i
               JOIN dbo.SiparisDetaylari sd ON sd.SiparisDetayID = i.SiparisDetayID
               GROUP BY sd.SiparisDetayID, sd.Miktar
               HAVING SUM(i.Miktar) > sd.Miktar)
        THROW 50004, N'İade miktarı satılan miktarı aşıyor.', 1;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO

DROP FUNCTION IF EXISTS dbo.tmp_Rnd;
GO

/* Özet */
SELECT 'Ulkeler' AS Tablo, COUNT(*) AS Kayit FROM dbo.Ulkeler
UNION ALL SELECT 'Sehirler',         COUNT(*) FROM dbo.Sehirler
UNION ALL SELECT 'Musteriler',       COUNT(*) FROM dbo.Musteriler
UNION ALL SELECT 'MusteriAdresleri', COUNT(*) FROM dbo.MusteriAdresleri
UNION ALL SELECT 'Kategoriler',      COUNT(*) FROM dbo.Kategoriler
UNION ALL SELECT 'Markalar',         COUNT(*) FROM dbo.Markalar
UNION ALL SELECT 'Urunler',          COUNT(*) FROM dbo.Urunler
UNION ALL SELECT 'Tedarikciler',     COUNT(*) FROM dbo.Tedarikciler
UNION ALL SELECT 'UrunTedarikci',    COUNT(*) FROM dbo.UrunTedarikci
UNION ALL SELECT 'Depolar',          COUNT(*) FROM dbo.Depolar
UNION ALL SELECT 'Stoklar',          COUNT(*) FROM dbo.Stoklar
UNION ALL SELECT 'StokHareketleri',  COUNT(*) FROM dbo.StokHareketleri
UNION ALL SELECT 'Departmanlar',     COUNT(*) FROM dbo.Departmanlar
UNION ALL SELECT 'Calisanlar',       COUNT(*) FROM dbo.Calisanlar
UNION ALL SELECT 'Siparisler',       COUNT(*) FROM dbo.Siparisler
UNION ALL SELECT 'SiparisDetaylari', COUNT(*) FROM dbo.SiparisDetaylari
UNION ALL SELECT 'Odemeler',         COUNT(*) FROM dbo.Odemeler
UNION ALL SELECT 'Kargolar',         COUNT(*) FROM dbo.Kargolar
UNION ALL SELECT 'Iadeler',          COUNT(*) FROM dbo.Iadeler
UNION ALL SELECT 'FiyatGecmisi',     COUNT(*) FROM dbo.FiyatGecmisi;

SELECT Durum, COUNT(*) AS Adet FROM dbo.Siparisler GROUP BY Durum ORDER BY Durum;

PRINT N'02_data.sql tamamlandı.';
GO
