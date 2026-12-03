# Test Sonuçları — Ekran Görüntüleri

> Ana sayfa: [README.md](../README.md) · Ayrıntılı doküman: [README_DETAYLI.md](../README_DETAYLI.md)

Tüm dosyalar boş bir veritabanı üzerinde sırayla (01 → 06) çalıştırılmış ve testler koşulmuştur.
Ortam: SQL Server 2022 Developer Edition, veritabanı uyumluluk seviyesi 150 (SQL Server 2019), SSMS.

## 1. Şema — `01_schema.sql`

20 tablonun her birindeki FK, CHECK, DEFAULT ve indeks sayıları. Her tabloda en az bir CHECK kısıtı vardır.

![01_schema.sql sonucu](ekran-goruntuleri/01_schema.png)

## 2. Örnek veri — `02_data.sql`

Tablo başına kayıt sayıları (320 sipariş, 831 sipariş satırı) ve sipariş durumlarının dağılımı.
Script sonunda stok mutabakatı, ≥200 sipariş ve iade ≤ satılan kontrolleri yapılır.

![02_data.sql sonucu](ekran-goruntuleri/02_data.png)

## 3. sp_SiparisOlustur testleri — `tests/test_03_sp.sql`

Başarılı sipariş, stok yetersizliği (eksik ürünlerin tamamı tek hatada), başka müşterinin adresi,
boş liste, olmayan ürün, JSON ile sipariş ve hatalı JSON senaryoları: **9 / 9 BASARILI**.

![test_03_sp.sql sonucu](ekran-goruntuleri/test_03_sp.png)

## 4. Trigger testleri — `tests/test_04_triggers.sql`

Çok satırlı fiyat güncellemesi, değişmeyen fiyatın loglanmaması, çok satırlı iade, kümülatif ve
aynı INSERT içindeki aşım, iptal edilmiş siparişe iade, iade kaydının değiştirilememesi: **8 / 8 BASARILI**.

![test_04_triggers.sql sonucu](ekran-goruntuleri/test_04_triggers.png)

## 5. Eşzamanlılık testi — `tests/test_eszamanlilik_A.sql` + `_B.sql`

İki ayrı oturum. **A**, İzmir deposundaki iPhone 15 stoğunun tamamını sipariş eder ve kilidi 15 saniye tutar;
**B** aynı ürünü ister.

**A** — siparişi commit eder, stok 0 olur:

![Eşzamanlılık testi - pencere A](ekran-goruntuleri/eszamanlilik_A.png)

**B** — A'nın commit'ini **13.510 ms** bekler, ardından güncel stoğu görür ve `50101 Stok yetersiz` alır.
Son stok **0**; eksiye düşmez:

![Eşzamanlılık testi - pencere B](ekran-goruntuleri/eszamanlilik_B.png)

## 6. Raporlama — `05_query.sql`

Üstte ana kategori × şehir × ay raporu (son 12 ay), altta departman bazında net satışa göre ilk 3 çalışan ve yöneticileri.

![05_query.sql sonucu](ekran-goruntuleri/05_query.png)

## 7. Bonus indeksler — `06_bonus_indeksler.sql`

Execution plan'daki Key Lookup'ları kaldıran iki kapsayıcı unique index (`INCLUDE` kolonlarıyla).

![06_bonus_indeksler.sql sonucu](ekran-goruntuleri/06_bonus.png)
