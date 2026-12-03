import 'dart:convert';
import 'dart:io';

import '../database/sales_local_db.dart';
import '../models/sales_models.dart';

/// Respons HTTP sederhana untuk komunikasi dengan Server Relay.
class RelayHttpResponse {
  final int statusCode;
  final String body;

  const RelayHttpResponse({
    required this.statusCode,
    required this.body,
  });

  bool get isSuccess => statusCode >= 200 && statusCode < 300;
}

/// Kontrak transport HTTP agar layanan sync mudah diuji dengan fake transport.
abstract class RelayHttpTransport {
  Future<RelayHttpResponse> get(
    Uri uri, {
    Map<String, String> headers = const {},
  });

  Future<RelayHttpResponse> postJson(
    Uri uri,
    Map<String, dynamic> body, {
    Map<String, String> headers = const {},
  });
}

/// Implementasi default menggunakan `dart:io` `HttpClient` tanpa paket tambahan.
class IoRelayHttpTransport implements RelayHttpTransport {
  final Duration timeout;

  const IoRelayHttpTransport({
    this.timeout = const Duration(seconds: 15),
  });

  @override
  Future<RelayHttpResponse> get(
    Uri uri, {
    Map<String, String> headers = const {},
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(timeout);
      final body = await utf8.decoder.bind(response).join().timeout(timeout);
      return RelayHttpResponse(statusCode: response.statusCode, body: body);
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<RelayHttpResponse> postJson(
    Uri uri,
    Map<String, dynamic> body, {
    Map<String, String> headers = const {},
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.postUrl(uri).timeout(timeout);
      request.headers.contentType = ContentType.json;
      headers.forEach(request.headers.set);
      request.write(jsonEncode(body));
      final response = await request.close().timeout(timeout);
      final responseBody =
          await utf8.decoder.bind(response).join().timeout(timeout);
      return RelayHttpResponse(
        statusCode: response.statusCode,
        body: responseBody,
      );
    } finally {
      client.close(force: true);
    }
  }
}

/// Ringkasan hasil tarik snapshot muatan & pelanggan dari Relay.
class RelaySnapshotResult {
  final int snapshotVersion;
  final int loadCount;
  final int customerCount;

  const RelaySnapshotResult({
    required this.snapshotVersion,
    required this.loadCount,
    required this.customerCount,
  });
}

/// Ringkasan hasil sinkronisasi penuh (Push Outbox -> Pull Snapshot).
class RelaySyncResult {
  final int pushedCount;
  final int snapshotVersion;
  final int pulledLoadCount;
  final int pulledCustomerCount;
  final String message;

  const RelaySyncResult({
    required this.pushedCount,
    required this.snapshotVersion,
    required this.pulledLoadCount,
    required this.pulledCustomerCount,
    required this.message,
  });
}

/// Layanan Store & Forward Sync ke Cloudflare Worker + D1 atau Relay Lokal
/// dengan eksekusi single-flight dan pengiriman batch bertahap agar transaksi
/// offline tidak pernah hilang maupun terkirim ganda secara paralel.
class RelaySyncService {
  static const int _batchSize = 50;

  final SalesLocalDb _db;
  final RelayHttpTransport _transport;
  Future<RelaySyncResult>? _inFlightSync;

  RelaySyncService({
    SalesLocalDb? db,
    RelayHttpTransport? transport,
  }) : _db = db ?? SalesLocalDb.instance,
       _transport = transport ?? const IoRelayHttpTransport();

  Uri _buildEndpoint(String baseUrl, String path, [Map<String, String>? query]) {
    final normalized = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final parsed = Uri.parse(normalized);
    final joinedPath = parsed.path.endsWith('/')
        ? '${parsed.path}${path.replaceFirst(RegExp(r'^/+'), '')}'
        : '${parsed.path}$path';
    return parsed.replace(path: joinedPath, queryParameters: query);
  }

  Map<String, String> _authHeaders(RelayConfig config) {
    final token = config.relayToken.trim();
    return {
      'x-relay-token': token,
      'authorization': 'Bearer $token',
      'accept': 'application/json',
    };
  }

  /// Mengirim seluruh event outbox lokal yang belum terkirim ke Server Relay
  /// secara bertahap (chunk 50 event) agar tahan koneksi lambat.
  Future<int> pushPendingOutbox(RelayConfig config) async {
    final pending = await _db.getPendingOutboxItems();
    if (pending.isEmpty) return 0;

    if (!config.isRelayConfigured) {
      throw StateError(
        'Konfigurasi Relay belum lengkap (isi URL Server Relay dan Token).',
      );
    }

    final uri = _buildEndpoint(config.relayUrl, '/api/v1/relay/outbox');
    var totalAccepted = 0;

    for (var start = 0; start < pending.length; start += _batchSize) {
      final end = (start + _batchSize < pending.length)
          ? start + _batchSize
          : pending.length;
      final chunk = pending.sublist(start, end);
      final chunkEventIds = chunk.map((e) => e.eventId).toList();

      try {
        final response = await _transport.postJson(
          uri,
          {
            'storeId': config.storeId,
            'deviceId': config.deviceId,
            'salespersonName': config.salespersonName,
            'events': chunk.map((e) => e.toRelayEventJson()).toList(),
          },
          headers: _authHeaders(config),
        );

        final parsed = _tryDecodeMap(response.body);
        if (!response.isSuccess) {
          final serverError =
              parsed?['error']?.toString() ?? 'HTTP ${response.statusCode}';
          throw StateError('Gagal kirim antrean: $serverError');
        }

        final acceptedRaw = parsed?['acceptedEventIds'];
        final acceptedIds = acceptedRaw is List && acceptedRaw.isNotEmpty
            ? acceptedRaw.map((e) => e.toString()).toList()
            : chunkEventIds;

        await _db.markOutboxEventsSent(acceptedIds);
        totalAccepted += acceptedIds.length;
      } catch (error) {
        await _db.markOutboxBatchFailed(chunkEventIds, error.toString());
        rethrow;
      }
    }

    return totalAccepted;
  }

  /// Mengambil snapshot muatan barang & daftar pelanggan terbaru dari Server
  /// Relay.
  Future<RelaySnapshotResult?> pullSnapshot(RelayConfig config) async {
    if (!config.isRelayConfigured) {
      throw StateError(
        'Konfigurasi Relay belum lengkap (isi URL Server Relay dan Token).',
      );
    }

    final uri = _buildEndpoint(
      config.relayUrl,
      '/api/v1/relay/snapshot',
      {'storeId': config.storeId},
    );

    final response = await _transport.get(uri, headers: _authHeaders(config));
    if (response.statusCode == 404) {
      return null;
    }

    final parsed = _tryDecodeMap(response.body);
    if (!response.isSuccess || parsed == null) {
      final serverError =
          parsed?['error']?.toString() ?? 'HTTP ${response.statusCode}';
      throw StateError('Gagal tarik snapshot: $serverError');
    }

    final snapshot =
        (parsed['snapshot'] as Map<String, dynamic>?) ?? const {};
    final snapshotVersion =
        (parsed['snapshotVersion'] as num?)?.toInt() ??
        (config.snapshotVersion + 1);
    final rawAcked = parsed['ackedEventIds'];
    final ackedEventIds = rawAcked is List
        ? rawAcked.map((e) => e.toString()).toList()
        : null;

    final rawLoads =
        (snapshot['loadItems'] ?? snapshot['salesLoad'] ?? const []) as List;
    final rawCustomers = (snapshot['customers'] ?? const []) as List;

    final loadItems = rawLoads
        .whereType<Map<String, dynamic>>()
        .map(SalesLoadItem.fromSnapshotJson)
        .toList();
    final customers = rawCustomers
        .whereType<Map<String, dynamic>>()
        .map(SalesCustomer.fromSnapshotJson)
        .toList();

    await _db.applySnapshot(
      loadItems: loadItems,
      customers: customers,
      snapshotVersion: snapshotVersion,
      ackedEventIds: ackedEventIds,
    );

    return RelaySnapshotResult(
      snapshotVersion: snapshotVersion,
      loadCount: loadItems.length,
      customerCount: customers.length,
    );
  }

  /// Menjalankan sinkronisasi dua arah dengan proteksi single-flight sehingga
  /// ketukan ganda tidak memicu dua sinkronisasi bersamaan.
  Future<RelaySyncResult> syncNow(RelayConfig config) {
    final active = _inFlightSync;
    if (active != null) return active;

    final future = _runSyncCycle(config).whenComplete(() {
      _inFlightSync = null;
    });
    _inFlightSync = future;
    return future;
  }

  Future<RelaySyncResult> _runSyncCycle(RelayConfig config) async {
    if (!config.isRelayConfigured) {
      throw StateError(
        'Atur URL Server Relay & Token Toko di menu Pengaturan Relay terlebih dahulu.',
      );
    }

    final pushedCount = await pushPendingOutbox(config);
    final snapshotResult = await pullSnapshot(config);

    if (snapshotResult == null) {
      return RelaySyncResult(
        pushedCount: pushedCount,
        snapshotVersion: config.snapshotVersion,
        pulledLoadCount: 0,
        pulledCustomerCount: 0,
        message: pushedCount > 0
            ? '$pushedCount data lapangan terkirim ke Relay. Snapshot Admin belum tersedia.'
            : 'Relay aktif, namun Admin toko belum mengunggah snapshot muatan.',
      );
    }

    return RelaySyncResult(
      pushedCount: pushedCount,
      snapshotVersion: snapshotResult.snapshotVersion,
      pulledLoadCount: snapshotResult.loadCount,
      pulledCustomerCount: snapshotResult.customerCount,
      message:
          'Sinkronisasi berhasil: $pushedCount data dikirim, '
          '${snapshotResult.customerCount} pelanggan & '
          '${snapshotResult.loadCount} item muatan diperbarui.',
    );
  }

  Map<String, dynamic>? _tryDecodeMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}
