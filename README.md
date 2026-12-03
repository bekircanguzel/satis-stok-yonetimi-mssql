# Satış ve Stok Yönetimi Veritabanı (MS SQL Server)

Çok depolu bir dağıtım firması için 20 tablolu veritabanı: şema, örnek veri, sipariş prosedürü,
trigger'lar ve raporlama sorgusu.

**SQL Server 2019+** (`COMPATIBILITY_LEVEL = 150`) · Test ortamı: SQL Server 2022 Developer, SSMS 19
· Ayrıntılı tasarım kararları: **[README_DETAYLI.md](README_DETAYLI.md)**

## Çalıştırma

SSMS'te sırayla açılıp çalıştırılır (F5). `01_schema.sql` veritabanını (`SatisStokDB`) silip baştan
oluşturur; tüm dosyalar tekrar çalıştırılabilir.

| Dosya | İçerik |
|---|---|
| `01_schema.sql` | 20 tablo; PK, FK, CHECK, DEFAULT, UNIQUE kısıtları ve indeksler |
| `02_data.sql` | Örnek veri: 320 sipariş, 831 sipariş satırı; tarihler çalıştırma anına göre son ~13 aya yayılır |
| `03_sp.sql` | `sp_SiparisOlustur` (TVP) + `sp_SiparisOlusturJson` + `fn_MusteriIndirimOrani` |
| `04_triggers.sql` | `trg_Urunler_FiyatDegisim`, `trg_Iadeler_StokIade` (+ iade kaydını koruyan 2 trigger) |
| `05_query.sql` | Kategori × şehir × ay raporu + departman bazında ilk 3 çalışan |
| `06_bonus_indeksler.sql` | *Bonus, isteğe bağlı:* execution plan'a dayalı indeks önerileri |

**Testler:** `tests/test_03_sp.sql` (03'ten sonra) ve `tests/test_04_triggers.sql` (04'ten sonra).
Değişikliklerini geri alırlar; sonuç Messages sekmesinde `BASARILI / HATALI` olarak yazılır.
Ekran görüntüleri: **[docs/TEST_SONUCLARI.md](docs/TEST_SONUCLARI.md)**

## Öne çıkan kararlar

**sp_SiparisOlustur**
- **İndirim kuralı:** segment oranı (STANDART %0, SILVER %3, GOLD %5, PLATINUM %8) + son 12 ayda
  10+ siparişi olana %2 sadakat indirimi; üst sınır %10.
- **Stok yetersizse** eksik ürünlerin **tamamı** talep / mevcut / eksik miktarlarıyla tek hatada (`50101`) döner.
- **Kilitleme stratejisi:**
  1. Stok satırları transaction içinde `UPDLOCK, HOLDLOCK, ROWLOCK` ile okunur; ikinci oturum bekler ve güncel stoğu görür.
  2. Kilitler her zaman `UrunID` sırasıyla alınır; çapraz bekleme (deadlock) oluşmaz.
  3. Derinlemesine savunma: stok `UPDATE`'i `Miktar >= talep` koşulludur, son katman `CHECK (Miktar >= 0)`.

  *Kanıt:* İki oturumla yapılan testte ikinci sipariş **13,5 sn bekledi**, ardından `50101` aldı; stok **0**'da kaldı.

**Trigger'lar**
- Fiyat logu yalnızca **gerçekten değişen** satırları yazar; kullanıcı `SESSION_CONTEXT`, yoksa `ORIGINAL_LOGIN()`.
- İade kontrolü **kümülatiftir** (önceki + yeni iadeler ≤ satılan); stok artışı çok satırlı
  `INSERT`'te doğru sonuç için önce `(DepoID, UrunID)` bazında toplanır.

**Rapor**
- Alt kategoriler recursive CTE ile ana kategoriye toplanır; şehir = teslimat adresi; iade satış ayından düşülür.
- `LAG`, boş ayları da içeren tam ay ızgarası üzerinde çalışır (önceki ay gerçekten bir önceki ay olur).
- Departman raporu ayrı bir kırılım olduğu için aynı dosyada ikinci sorgudur.

**Bonus:** iki kapsayıcı indeks, gerçek plandaki Key Lookup'ları kaldırdı: rapor sorgusunda **−%10**,
departman sorgusunda **−%68** logical read. Planlar `plans/` klasöründe.

## Hata kodları

`50100` parametre/liste · `50101` stok yetersiz · `50102` ürün · `50103` müşteri · `50104` adres ·
`50105` depo · `50106` çalışan · `50201` iade > satılan · `50202` iptal siparişe iade · `50203` iade kaydı değiştirilemez
