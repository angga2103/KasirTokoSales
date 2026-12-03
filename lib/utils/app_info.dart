/// Informasi aplikasi, versi, pengembang, dan ringkasan Kebijakan Privasi
/// untuk kebutuhan distribusi Google Play Store.
class AppInfo {
  AppInfo._();

  static const String appName = 'KasirToko Sales';
  static const String appTagline =
      'Aplikasi Sales Kanvas & Penagihan Lapangan Offline-First';
  static const String applicationId = 'com.kasirtoko.app.saleskasirtoko';
  static const String versionName = '1.0.0';
  static const int buildNumber = 1;
  static const String fullVersion = '$versionName+$buildNumber';

  static const String developerName = 'Ansor.studio';
  static const String whatsappDisplay = '081775700114';
  static const String whatsappInternational = '6281775700114';
  static const String supportHours = 'Senin - Sabtu, 08.00 - 17.00 WIB';
  static const String policyUpdatedAt = 'Desember 2026';

  static Uri get whatsappUri {
    final encoded = Uri.encodeComponent(
      'Halo $developerName, saya ingin konsultasi terkait $appName v$fullVersion.',
    );
    return Uri.parse('https://wa.me/$whatsappInternational?text=$encoded');
  }

  static const List<PrivacyPolicySection> privacyPolicySections = [
    PrivacyPolicySection(
      title: '1. Penyimpanan Lokal (Offline-First)',
      body:
          '$appName menyimpan data muatan barang sales, pelanggan, transaksi '
          'tunai/DP/kasbon, penagihan hutang, retur barang, dan antrean '
          'sinkronisasi secara lokal di database SQLite pada perangkat Android. '
          'Aplikasi dapat digunakan penuh tanpa koneksi internet dan saat HP '
          'Admin toko sedang mati.',
    ),
    PrivacyPolicySection(
      title: '2. Sinkronisasi Relay Terkontrol Toko',
      body:
          'Data lapangan hanya dikirim saat pengguna menekan Sinkronkan atau '
          'terhubung ke URL Server Relay (Cloudflare Worker + D1 atau server '
          'lokal toko) yang dikonfigurasi sendiri oleh pemilik toko menggunakan '
          'ID Toko dan Token Relay.',
    ),
    PrivacyPolicySection(
      title: '3. Lokasi Pelanggan (GPS Latar Depan / Foreground)',
      body:
          'Koordinat latitude dan longitude hanya dicatat ketika pengguna secara '
          'sadar menekan tombol simpan pin lokasi toko/pelanggan untuk keperluan '
          'navigasi Google Maps saat kunjungan lapangan. Aplikasi tidak '
          'melacak lokasi pengguna di latar belakang (background tracking).',
    ),
    PrivacyPolicySection(
      title: '4. Kamera, Bluetooth & Tidak Ada Iklan',
      body:
          'Izin kamera digunakan hanya untuk pemindaian barcode produk (opsional), '
          'dan izin Bluetooth digunakan hanya untuk koneksi printer struk '
          'thermal lapangan. Aplikasi tidak memuat iklan, tidak menjual data ke '
          'pihak ketiga, dan tidak mengumpulkan data analitik tersembunyi.',
    ),
    PrivacyPolicySection(
      title: '5. Hak Pengguna & Kontak Pengembang',
      body:
          'Pemilik data dapat mengedit atau menghapus data langsung dari '
          'aplikasi maupun server relay milik toko masing-masing. Untuk dukungan '
          'teknis atau penghapusan data bantuan, hubungi $developerName melalui '
          'WhatsApp $whatsappDisplay.',
    ),
  ];

  static String buildPlainTextPrivacyPolicy() {
    final buffer = StringBuffer()
      ..writeln('KEBIJAKAN PRIVASI - $appName')
      ..writeln('Pengembang: $developerName (WhatsApp: $whatsappDisplay)')
      ..writeln('Package ID: $applicationId | Versi: $fullVersion')
      ..writeln('Pembaruan: $policyUpdatedAt')
      ..writeln();

    for (final section in privacyPolicySections) {
      buffer
        ..writeln(section.title)
        ..writeln(section.body)
        ..writeln();
    }
    return buffer.toString().trim();
  }
}

/// Bagian terstruktur dalam dokumen Kebijakan Privasi.
class PrivacyPolicySection {
  final String title;
  final String body;

  const PrivacyPolicySection({
    required this.title,
    required this.body,
  });
}
