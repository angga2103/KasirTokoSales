# KasirToko Sales (`com.kasirtoko.app.saleskasirtoko`)

Aplikasi Android khusus **Sales Lapangan / Kanvas** dalam ekosistem **KasirToko**, dirancang bekerja **100% offline-first** meski HP Admin toko sedang mati, lalu bersinkronisasi secara asinkron lewat **Cloudflare Worker + D1 Relay (Store & Forward)** atau relay lokal.

## Fitur Utama
- **Kirim & Jual Barang di Lapangan:** Tunai penuh, bayar sebagian (DP), atau **kasbon baru**, otomatis memotong muatan kanvas sales (`sales_load_items`).
- **Pelanggan Baru & Pin Google Maps:** Cari pelanggan, tambah pelanggan/warung baru di jalan, simpan koordinat `latitude`/`longitude` & patokan lokasi, lalu buka navigasi Google Maps langsung.
- **Penagihan Kasbon & Pengambilan Retur:** Catat cicilan/pelunasan piutang serta retur barang (`Layak Jual` vs `Rusak`) dengan opsi pemotongan otomatis terhadap saldo kasbon pelanggan.
- **Outbox Offline-First:** Setiap aksi lapangan masuk ke `sync_outbox` SQLite terlebih dahulu agar tidak pernah hilang saat sinyal buruk atau HP Admin toko padam.
- **Cloudflare Worker + D1 Relay (`cloudflare-worker/`):** Relay *Store & Forward* ringan bebas dependensi Node dengan dukungan notifikasi Telegram opsional untuk pemilik toko.

## Informasi Pengembang & Rilis
- **Nama Aplikasi:** KasirToko Sales
- **Versi:** `1.0.0+1`
- **ID Paket:** `com.kasirtoko.app.saleskasirtoko`
- **Pengembang:** Ansor.studio
- **WhatsApp:** `081775700114`
- **Kebijakan Privasi Play Store:** [`docs/PRIVACY_POLICY.md`](docs/PRIVACY_POLICY.md)

## Menjalankan Lokal & Pengujian
```bash
flutter pub get
flutter analyze --no-pub --no-fatal-infos
flutter test --no-pub -r expanded -j 1
```

## Deploy Cloudflare Worker Relay
Lihat [`cloudflare-worker/wrangler.toml`](cloudflare-worker/wrangler.toml) dan [`cloudflare-worker/schema.sql`](cloudflare-worker/schema.sql).
