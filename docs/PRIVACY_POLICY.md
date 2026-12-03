# Kebijakan Privasi - KasirToko Sales

**Pembaruan Terakhir:** Desember 2026  
**Pengembang:** Ansor.studio  
**Kontak WhatsApp:** 081775700114  
**ID Paket Android:** `com.kasirtoko.app.saleskasirtoko`

---

## 1. Ruang Lingkup & Penyimpanan Lokal (Offline-First)
**KasirToko Sales** adalah aplikasi pendamping operasional sales lapangan (kanvas, pengantaran barang, penagihan kasbon, dan retur pelanggan) yang bekerja penuh secara *offline-first* menggunakan database SQLite di perangkat pengguna. Seluruh catatan muatan, pelanggan, penjualan tunai/DP/kasbon, penagihan, dan retur disimpan secara lokal terlebih dahulu agar operasional lapangan tetap berjalan meskipun ponsel Admin toko sedang mati atau berada di area tanpa sinyal.

## 2. Sinkronisasi Server Relay Milik Toko
Apabila pengguna mengonfigurasi server relay (Cloudflare Worker + D1 atau server lokal toko menggunakan ID Toko dan Token Relay), aplikasi mengirim data antrean transaksi ke server milik toko tersebut dan mengunduh pembaruan muatan barang serta daftar pelanggan. Pengembang (`Ansor.studio`) tidak mengoperasikan server pusat untuk menampung atau menjual data penjualan toko Anda.

## 3. Penggunaan Lokasi (GPS Latar Depan / Foreground)
- Aplikasi dapat menyimpan koordinat **latitude** dan **longitude** toko/pelanggan ketika pengguna menekan tombol pencatatan lokasi atau mengisi pin alamat.
- Tautan koordinat dibuka ke aplikasi Google Maps untuk membantu sales menemukan rute menuju toko pelanggan.
- Aplikasi **tidak** melakukan pelacakan lokasi secara terus-menerus di latar belakang (*background location tracking*).

## 4. Izin Perangkat Lainnya
- **Kamera (`CAMERA`):** opsional untuk pemindaian barcode produk lapangan.
- **Bluetooth (`BLUETOOTH_CONNECT` / `BLUETOOTH_SCAN` dengan `neverForLocation`):** opsional untuk mencetak nota/struk melalui printer thermal Bluetooth.
- Aplikasi tidak menampilkan iklan pihak ketiga dan tidak menyertakan SDK pelacakan periklanan.

## 5. Penghapusan Data & Kontak Dukungan
Pemilik toko berhak mengekspor, mengubah, atau menghapus data pelanggan dan transaksi kapan saja dari perangkat sales maupun database relay Cloudflare D1/Admin milik toko sendiri.

Untuk bantuan teknis, laporan bug, atau pertanyaan kebijakan privasi:
- **Pengembang:** Ansor.studio
- **WhatsApp:** `081775700114`
