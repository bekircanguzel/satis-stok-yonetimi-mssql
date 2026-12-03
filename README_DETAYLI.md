# Satış ve Stok Yönetimi Veritabanı (MS SQL Server) — Ayrıntılı Dokümantasyon

> Kısa özet ve çalıştırma adımları için: [README.md](README.md)

Birden çok depodan satış yapan bir dağıtım firması için 20 tablolu veritabanı. Teslim edilenler:
şema, örnek veri, sipariş oluşturma prosedürü, trigger'lar, raporlama sorgusu ve bonus olarak
ölçüme dayalı indeks önerileri.

- **Hedef sürüm:** SQL Server 2019+ (veritabanı `COMPATIBILITY_LEVEL = 150`)
- **Test ortamı:** SQL Server 2022 Developer Edition (16.0), SSMS 19
- **Veritabanı adı:** `SatisStokDB` (`01_schema.sql` oluşturur)

---

## Klasör yapısı

```
├── 01_schema.sql             20 tablo: PK, FK, CHECK, DEFAULT, UNIQUE, indeksler
├── 02_data.sql               Örnek veri (320 sipariş, 831 sipariş satırı)
├── 03_sp.sql                 sp_SiparisOlustur (+ JSON sarmalayıcı, indirim fonksiyonu)
├── 04_triggers.sql           trg_Urunler_FiyatDegisim, trg_Iadeler_StokIade (+2 koruma trigger'ı)
├── 05_query.sql              Raporlama sorgusu + departman bazında ilk 3 çalışan
├── 06_bonus_indeksler.sql    BONUS: ölçüme dayalı indeks önerileri (isteğe bağlı)
├── README.md                 Kısa özet
├── README_DETAYLI.md         Bu dosya
├── docs/
│   ├── TEST_SONUCLARI.md          Çalıştırma ve test sonuçlarının ekran görüntüleri
│   └── ekran-goruntuleri/         Görsel dosyaları (8 adet .png)
├── tests/
│   ├── test_03_sp.sql             SP fonksiyonel testleri (8 test)
│   ├── test_04_triggers.sql       Trigger testleri (7 test)
│   ├── test_eszamanlilik_A.sql    Eşzamanlılık testi - pencere A
│   └── test_eszamanlilik_B.sql    Eşzamanlılık testi - pencere B
└── plans/
    ├── plan_sorgu1_once.sqlplan   05_query.sql gerçek execution plan (06 öncesi)
    └── plan_sorgu1_sonra.sqlplan  05_query.sql gerçek execution plan (06 sonrası)
```

## Çalıştırma

Dosyalar SSMS'te sırayla açılıp çalıştırılır (F5). Tüm dosyalar tekrar çalıştırılabilir;
`01_schema.sql` veritabanını silip baştan oluşturur.

| Sıra | Dosya | Beklenen çıktı |
|---|---|---|
| 1 | `01_schema.sql` | 20 tablonun FK/CHECK/DEFAULT/indeks sayıları, "01_schema.sql tamamlandı" |
| 2 | `02_data.sql` | Tablo başına kayıt sayıları, sipariş durum dağılımı |
| 3 | `03_sp.sql` | "03_sp.sql tamamlandı" |
| 4 | `04_triggers.sql` | "04_triggers.sql tamamlandı" |
| 5 | `05_query.sql` | 1) Kategori × şehir × ay raporu  2) Departman ilk 3 |
| 6 | `06_bonus_indeksler.sql` | *(isteğe bağlı)* Uygulanan indeksler |

### Testler

| Dosya | Ne zaman | Beklenen |
|---|---|---|
| `tests/test_03_sp.sql` | 03'ten sonra | Messages'ta 9 × `BASARILI` (8 test + stok mutabakatı) |
| `tests/test_04_triggers.sql` | 04'ten sonra | Messages'ta 8 × `BASARILI` (7 test + stok mutabakatı) |

Bu testler kendi değişikliklerini geri alır; veritabanı kirlenmez.

**Eşzamanlılık testi** (iki ayrı SSMS sekmesi): `test_eszamanlilik_A.sql` çalıştırılır,
15 saniye içinde başka bir sekmede `test_eszamanlilik_B.sql` çalıştırılır. A siparişi gerçekten
commit ettiği için bu test veriyi değiştirir; temiz veriye dönmek için 01 → 04 yeniden çalıştırılır.

Tüm adımların ve testlerin ekran görüntüleri: **[docs/TEST_SONUCLARI.md](docs/TEST_SONUCLARI.md)**

---

## 1. Şema (`01_schema.sql`)

**Genel kurallar**
- Tüm kısıtlar açıkça isimlendirilmiştir (`PK_`, `FK_`, `UQ_`, `CK_`, `DF_`, `IX_`, `UX_`).
- Para `DECIMAL(18,2)`, oran `DECIMAL(5,2)`, tarih `DATETIME2`, metin `NVARCHAR`.
- Durum/tip alanları büyük harf kod + `CHECK` ile sınırlandırılmıştır (enum güvenliği).
- Finansal kayıtlarda `CASCADE` yoktur; tüm FK'ler `NO ACTION`.
- `READ_COMMITTED_SNAPSHOT ON`: raporlama sorguları sipariş akışını bloklamaz.

**Öne çıkan kararlar**

| Karar | Gerekçe |
|---|---|
| `Siparisler (MusteriID, AdresID)` → `MusteriAdresleri (MusteriID, AdresID)` bileşik FK | Siparişe başka müşterinin adresi yazılamaz; kural veritabanında garanti. |
| `CK_Stoklar_Miktar CHECK (Miktar >= 0)` | Stoğun eksiye düşmemesinin son savunma hattı. |
| Fiyat ve indirim oranı `SiparisDetaylari`'na kopyalanır; `SatirTutari` PERSISTED hesaplanmış kolon | Ürün fiyatı değişse de geçmiş sipariş ve iade tutarları bozulmaz. |
| `CK_Siparisler_NetTutar: NetTutar = BrutTutar - IndirimTutari` | Başlık tutarları kendi içinde tutarsız olamaz. |
| `StokHareketleri`: miktar hep pozitif, yön `HareketTipi`'nden (`IsaretliMiktar` PERSISTED) | `SUM(IsaretliMiktar) = Stoklar.Miktar` mutabakatı yapılabilir. |
| `CK_StokHareketleri_Referans` | Satış çıkışı `SiparisDetayID`'ye, iade girişi `IadeID`'ye bağlanmak zorunda. |
| Filtered unique index'ler | Müşteri başına tek varsayılan adres, ürün başına tek tercih edilen tedarikçi, boş olmayan VergiNo/TakipNo tekil. |
| `Kategoriler.UstKategoriID` self-FK + `CHECK (UstKategoriID <> KategoriID)` | Hiyerarşi; 4 seviyeye kadar örnek veri var. |
| `Calisanlar.YoneticiID` self-FK + `CHECK (YoneticiID <> CalisanID)` | Yönetici hiyerarşisi. |
| Ad alanlarında `CHECK (LEN(TRIM(...)) > 0)` | `NOT NULL`, `''` ve `'   '` değerlerini engellemez. |
| `Depolar.DepoKodu` ikili collation + `CHECK (LIKE '[A-Z][A-Z][A-Z]-[0-9][0-9]')` | Kod formatı (`IST-01`) garanti; ikili collation `[A-Z]` aralığını Türkçe sıralamadan bağımsız kılar (`UlkeKodu` ile aynı yaklaşım). |
| `MusteriAdresleri`: açık adres ≥ 10 karakter, posta kodu yalnızca rakam | Kargo için kullanılabilir adres; posta kodu uzunluğu ülkeye göre değiştiği için sınırlanmadı. |

`DEFAULT` yalnızca anlamlı bir varsayılan değer olan kolonlara konmuştur (`AktifMi`, tarih, durum, tutar);
`Ulkeler` ve `Sehirler` gibi sözlük tablolarında yapay kolon eklenmemiştir.

## 2. Örnek veri (`02_data.sql`)

- **Tarihler çalıştırma anına göredir:** siparişler son ~400 güne yayılır. Rapor ne zaman
  çalıştırılırsa çalıştırılsın son 12 ay dolu olur; ilk ayın LAG değeri de hesaplanabilir.
- **Deterministiktir:** değerler MD5 tabanlı yardımcı fonksiyonla üretilir (script sonunda silinir).
  Her çalıştırmada aynı veri oluşur; test sonuçları tekrarlanabilir.
- **Tutarlıdır:** sipariş fiyatı `FiyatGecmisi`'ne göre o tarihteki fiyattır; indirim SP'deki
  kuralla aynı hesaplanır; stok = açılış alışı − satışlar + iadeler. Script sonunda stok
  mutabakatı, ≥200 sipariş ve iade ≤ satılan kontrolleri yapılır; biri tutmazsa her şey geri alınır.
- **Rapor için kasıtlı durumlar:** ödemesi bekleyen / kısmi ödenmiş / başarısız denemeden sonra
  ödenmiş siparişler, kargoya verilmemiş eski siparişler, SP testi için kasıtlı olarak düşük stoklu
  depo-ürünler (ör. İzmir deposunda iPhone 15).

## 3. `sp_SiparisOlustur` (`03_sp.sql`)

```sql
DECLARE @Urunler dbo.SiparisUrunListesi, @SiparisID INT;
DECLARE @AdresID INT = (SELECT AdresID FROM dbo.MusteriAdresleri WHERE MusteriID = 44 AND VarsayilanMi = 1);
INSERT @Urunler (UrunID, Miktar) VALUES (22, 10), (23, 5);

EXEC dbo.sp_SiparisOlustur
     @MusteriID = 44, @AdresID = @AdresID, @DepoID = 3, @CalisanID = 8,
     @Urunler   = @Urunler,
     @SiparisID = @SiparisID OUTPUT;

-- JSON ile:
EXEC dbo.sp_SiparisOlusturJson
     @MusteriID = 44, @AdresID = @AdresID, @DepoID = 3, @CalisanID = 8,
     @UrunlerJson = N'[{"UrunID":22,"Miktar":10},{"UrunID":23,"Miktar":5}]',
     @SiparisID   = @SiparisID OUTPUT;
```

**Akış (tek transaction, `XACT_ABORT ON`, `TRY...CATCH` + `ROLLBACK`)**
1. Ucuz doğrulamalar transaction **dışında** (kilit tutmadan): müşteri aktif mi, adres bu müşteriye
   ait mi, depo/çalışan aktif mi, ürünler var ve aktif mi. Aynı ürün listede birden fazla geçerse birleştirilir.
2. Stok satırları kilitlenerek okunur (aşağıda).
3. Stok yetersizse **eksik olan tüm ürünler** tek mesajda (talep / mevcut / eksik) `50101` ile fırlatılır.
4. İndirim hesaplanır, `Siparisler` + `SiparisDetaylari` yazılır (fiyat = ürünün güncel fiyatı).
5. Başlık tutarları satırlardaki PERSISTED kolondan hesaplanır (yuvarlama farkı oluşmaz).
6. Stok düşülür, `StokHareketleri`'ne `SATIS_CIKIS` yazılır, `COMMIT`; `@SiparisID` OUTPUT döner.

**İndirim kuralı** (`dbo.fn_MusteriIndirimOrani`, inline TVF)

| Segment | Oran |
|---|---|
| STANDART | %0 |
| SILVER | %3 |
| GOLD | %5 |
| PLATINUM | %8 |

\+ Son 12 ayda iptal edilmemiş **10 veya daha fazla** siparişi olan müşteriye **+%2** sadakat indirimi.
Üst sınır **%10**. Oran sipariş satırlarına kopyalanır.

### Kilitleme stratejisi

**Sorun:** İki eşzamanlı sipariş aynı stoğu okur, ikisi de "yeterli" görür, ikisi de düşer
(check-then-act yarışı). RCSI açıkken normal `SELECT` kilit almadan eski sürümü okuduğu için
bu yarış daha da kolay oluşur.

**Çözüm (üç katman):**
1. **`UPDLOCK, HOLDLOCK, ROWLOCK` ile okuma.** Stok satırları transaction içinde update kilidiyle
   okunur. Aynı satırı isteyen ikinci oturum, ilki bitene kadar bekler ve ardından **güncel**
   miktarı görür (kilitli okuma, RCSI'da da son commit'li veriyi okur). `UPDLOCK`, S→X kilit
   dönüşümü kaynaklı deadlock'u da önler; `HOLDLOCK`, stok satırı olmayan ürünün anahtar aralığını kilitler.
2. **Sabit kilit sırası.** Kilitler her zaman `UrunID` sırasıyla alınır
   (`OPTION (LOOP JOIN, FORCE ORDER)` + kümelenmiş anahtar sırası). [1,2] ve [2,1] sipariş
   veren iki oturum çapraz beklemeye (deadlock) girmez.
3. **Derinlemesine savunma.** Stok `UPDATE`'i `WHERE Miktar >= talep` koşuluyla yapılır ve etkilenen
   satır sayısı kontrol edilir; son katman `CK_Stoklar_Miktar`.

**Kanıt (`tests/test_eszamanlilik_A.sql` + `_B.sql`):** A, İzmir deposundaki iPhone stoğunun
tamamını sipariş edip kilidi 15 sn tuttu. B aynı ürünü istedi:

| | Sonuç |
|---|---|
| B'nin bekleme süresi | **13.510 ms** (A'nın commit'ini bekledi) |
| B'nin aldığı hata | `50101 Stok yetersiz (Depo: IZM-01) ... mevcut: 0` |
| Son stok | **0** (eksiye düşmedi) |

> Not: Deadlock (1205) durumunda yeniden deneme, uygulama katmanının sorumluluğundadır
> (ör. .NET tarafında retry politikası). Sabit kilit sırası bu olasılığı en aza indirir.

## 4. Trigger'lar (`04_triggers.sql`)

Tüm trigger'lar **ifade başına bir kez** çalışır ve `inserted`/`deleted` tablolarını set-based işler.

**`trg_Urunler_FiyatDegisim`**
- Yalnızca fiyatı **gerçekten değişen** satırlar loglanır (`i.BirimFiyat <> d.BirimFiyat`).
  `UPDATE(BirimFiyat)` tek başına yetmez; kolon SET listesindeyse değer aynı olsa da true döner.
- `UrunID` IDENTITY olduğu için güncellenemez; `inserted`/`deleted` eşleştirmesi güvenlidir.
- **Kullanıcı:** önce `SESSION_CONTEXT('Kullanici')`, yoksa `ORIGINAL_LOGIN()`. Uygulama tek servis
  login'iyle bağlanıyorsa gerçek kullanıcıyı şöyle iletir:
  `EXEC sp_set_session_context @key = N'Kullanici', @value = N'ayse.koc';`

**`trg_Iadeler_StokIade`**
1. İlgili sipariş satırları `UPDLOCK` ile kilitlenir: aynı satıra eşzamanlı iki iade sıraya girer,
   RCSI altında birbirini görmeden kontrolü geçemez.
2. İptal edilmiş siparişe iade engellenir (`50202`).
3. **Kümülatif kontrol:** önceki + yeni iadelerin toplamı satılanı aşarsa `50201`. Aynı `INSERT`
   içinde aynı satıra birden çok iade de yakalanır.
4. Stok artışı önce `(DepoID, UrunID)` bazında **toplanır**. `UPDATE ... FROM` ifadesinde aynı hedef
   satıra birden çok kaynak eşleşirse yalnızca biri uygulanır; toplamadan yapılırsa çok satırlı
   iadede stok eksik artar.
5. Her iade için `IADE_GIRIS` hareketi (`IadeID` referanslı). Depo = siparişin çıktığı depo;
   hareket tarihi = stoğa giriş anı (iş tarihi `Iadeler.IadeTarihi`'ndedir).

**`trg_Iadeler_Degistirilemez`** ve **`trg_Iadeler_SilmeEngeli`** *(ek)*: İade, stoğu etkilemiş bir
defter kaydıdır. `Miktar` / `SiparisDetayID` değişikliği (AFTER UPDATE) ve silme (INSTEAD OF DELETE)
engellenir (`50203`); açıklama gibi alanlar güncellenebilir.

> **Neden silme için INSTEAD OF?** SQL Server constraint'leri (FK dahil) AFTER trigger'dan **önce**
> denetler. Her iadenin `StokHareketleri`'nde FK ile bağlı bir hareketi olduğundan, AFTER DELETE
> trigger'ı hiç çalışmadan DELETE FK hatasıyla (547) reddedilir ve kullanıcı teknik bir mesaj görür.
> Bu, test sırasında yakalandı. INSTEAD OF trigger constraint'lerden önce çalıştığı için anlamlı
> hata (`50203`) kullanıcıya ulaşır.

## 5. Raporlama (`05_query.sql`)

**Sorgu 1 — tek sorgu:** son 12 ay, ana kategori × şehir × ay.

| Tanım | Karar |
|---|---|
| Son 12 ay | İçinde bulunulan ay dahil 12 takvim ayı |
| Şehir | Siparişin **teslimat adresinin** şehri |
| Brüt ciro | Müşteri indirimi sonrası satış tutarı (`SatirTutari`) |
| İade tutarı | İade adedi × satırın indirimli birim tutarı; **satışın yapıldığı aydan** düşülür |
| Net ciro | Brüt ciro − iade tutarı |
| Ortalama sepet | Hücredeki brüt ciro / hücredeki sipariş sayısı |
| Ödemesi tamamlanmamış | `TAMAMLANDI` ödemeler toplamı < `NetTutar` |
| Kargoya verilmemiş | Kargo kaydı yok veya `KargoyaVerilisTarihi` NULL |
| En çok satan ürün | Her ana kategoride 12 ay boyunca **net adet** (iadeler düşülmüş); `ROW_NUMBER`, eşitlikte net ciro, sonra `UrunID` |
| İptal edilen siparişler | Hariç |

**Teknik noktalar**
- **Recursive CTE:** hiyerarşi kök kategorilerden başlatılır. Döngü hiçbir köke bağlanamayacağı için
  recursion döngüye giremez.
- **LAG ve boş aylar:** bir kombinasyonda satış olmayan ay varsa doğrudan `LAG` iki ay öncesini
  "önceki ay" sanır. Bu yüzden önce tam ay ızgarası (kombinasyon × 13 ay) kurulur, `LAG` ızgara
  üzerinde çalışır. Izgara rapor penceresinin bir ay öncesini de içerir; ilk ayın değişimi de
  hesaplanır. Satışın sıfıra düştüğü ay `-100,00` olarak görünür; önceki ay 0 ise yüzde `NULL`.
- **Sipariş seviyesine indirgeme:** bir sipariş aynı hücrede birden çok satıra sahip olabilir;
  ödeme/kargo bayrakları önce sipariş seviyesinde tekilleştirilir. Böylece `COUNT(DISTINCT CASE ...)`
  kullanmaya gerek kalmaz ve "Null value is eliminated" uyarısı oluşmaz.
- `Donem` kolonu `DATE` döner (ayın 1'i); biçimlendirme istemcinin işidir.

**Sorgu 2:** her departmanda net satışa göre ilk 3 çalışan ve yöneticileri. Ana rapordan farklı bir
kırılım olduğu için ayrı sorgudur. `RANK` kullanılır: eşit satışta kimse haksız yere dışarıda kalmaz
(3. sırada eşitlik varsa 3'ten fazla satır dönebilir).

> "En çok satan" ciroya göre istenirse `EnCokSatan` CTE'sindeki `ORDER BY`'da `NetCiro`'yu öne almak yeterli.

## 6. Bonus: indeks önerileri ve execution plan (`06_bonus_indeksler.sql`)

Öneriler tahmine değil, `05_query.sql`'in **gerçek execution plan'ına** dayanır
(`plans/` klasöründeki iki plan SSMS'te açılarak karşılaştırılabilir).

**Mevcut planın güçlü yanları:** siparişler tarih aralığıyla `IX_Siparisler_SiparisTarihi`
üzerinden seek ediliyor (7 okuma); sipariş satırlarına kapsayıcı `IX_SiparisDetaylari_UrunID` ile
ulaşılıyor (lookup yok). Bellek ayrımı ihtiyaca uygun ("Accurate Grant"); seri plan.

**Uygulanan öneriler ve ölçüm**

| | Önce | Sonra |
|---|---|---|
| **Öneri 1:** `Kargolar (SiparisID) INCLUDE (KargoyaVerilisTarihi, Durum)` | Key Lookup: 743 çalıştırma, 1.486 okuma | Lookup yok |
| **Öneri 2:** `SiparisDetaylari (SiparisID, UrunID) INCLUDE (Miktar, BirimFiyat, IndirimOrani, SatirTutari)` | Key Lookup: 691 çalıştırma, 1.382 okuma | Lookup yok |
| Sorgu 1 toplam logical reads | 14.432 | **12.946 (−%10)** |
| Sorgu 1 CPU | 62 ms | 53 ms |
| Sorgu 2 toplam logical reads | 2.035 | **655 (−%68)** |
| Sorgu 2 CPU | 11 ms | 5 ms |

Her iki öneri de unique constraint'i aynı anahtarda `INCLUDE`'lu unique index'e çevirir; tekillik
kuralı aynen korunur, bu constraint'lere bağlı FK yoktur.

**Değerlendirilip uygulanmayanlar**
- **Denendi, ölçüldü, faydasız:** `Siparisler`'e PERSISTED `SiparisAyi` kolonu + istatistik. Amaç
  düşük satır tahminini (36 tahmin / 348 gerçek) düzeltmekti; tahmin yalnızca 38'e çıktı. Sapmanın asıl
  nedeni kategori, şehir ve ayın üç ayrı tablodan gelmesi; tablolar arası korelasyonu optimizer bilemez.
  Fayda göstermeyen şema değişikliği teslimata eklenmedi.
- **CTE'nin tekrar çalışması:** plan, `SatisSatir` CTE gövdesinin 3 kez çalıştığını gösteriyor
  (SQL Server CTE'leri materialize etmez). Kalan okumanın büyük kısmı satır başına yapılan seek'lerden
  geliyor ve bunların bir kısmı bu tekrar yüzünden katlanıyor (`MusteriAdresleri` 3 kez, `Iadeler` 2 kez
  okunuyor). Çözüm ara sonucu `#temp` tabloya almak olurdu; ödev "tek sorgu" istediği için uygulanmadı. Üretimde gece
  doldurulan aylık özet tablo önerilir.
- **Teslimat şehrinin siparişe kopyalanması** (`Siparisler.TeslimatSehirID`): `MusteriAdresleri`
  join'ini kaldırır ve iş açısından da daha doğrudur (müşteri adresini sonradan değiştirse geçmiş
  raporlar değişmez). Şema değişikliği olduğu için öneri olarak bırakıldı.

---

## Hata kodları

| Kod | Kaynak | Anlamı |
|---|---|---|
| 50100 | SP | Parametre / ürün listesi / JSON hatası |
| 50101 | SP | Stok yetersiz (eksik ürünlerin tamamı mesajda) |
| 50102 | SP | Ürün bulunamadı veya pasif |
| 50103 | SP | Müşteri bulunamadı veya pasif |
| 50104 | SP | Adres bu müşteriye ait değil veya pasif |
| 50105 | SP | Depo bulunamadı veya pasif |
| 50106 | SP | Çalışan bulunamadı veya pasif |
| 50201 | Trigger | İade miktarı satılan miktarı aşıyor |
| 50202 | Trigger | İptal edilmiş siparişe iade |
| 50203 | Trigger | İade kaydı değiştirilemez / silinemez |

## Varsayımlar ve kapsam dışı

- KDV modellenmedi; fiyatlar tek tutar olarak tutulur.
- Sipariş başına tek gönderi (`Kargolar.SiparisID` tekil).
- Sipariş iptali akışı (stok iadesi) kapsam dışı; `IPTAL` durumu raporlardan ve sadakat sayımından hariç tutulur.
- İade, siparişin çıktığı depoya döner.
