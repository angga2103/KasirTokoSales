import 'dart:convert';

/// Pembulatan nominal Rupiah agar aritmetika `double` bebas selisih presisi
/// floating-point (`paid + debt == total`).
double roundRupiah(double value) => value.roundToDouble();

/// Normalisasi nomor telepon Indonesia agar perbandingan duplikat dan tautan
/// WhatsApp konsisten (`08...` / `+628...` -> `628...`).
String normalizePhoneDigits(String raw) {
  final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) return '';
  if (digits.startsWith('0')) {
    return '62${digits.substring(1)}';
  }
  return digits;
}

/// Kanal pembayaran uang masuk agar pembukuan Tunai di tangan sales tidak
/// tercampur dengan Transfer rekening toko.
enum PaymentChannel {
  tunai('Tunai', 'Tunai'),
  transfer('Transfer', 'Transfer');

  final String code;
  final String label;

  const PaymentChannel(this.code, this.label);

  static PaymentChannel fromCode(String? code) {
    if (code != null && code.toLowerCase() == 'transfer') {
      return PaymentChannel.transfer;
    }
    return PaymentChannel.tunai;
  }
}

/// Metode penyelesaian akuntansi ketika sales mengambil barang retur.
enum ReturnSettlementMode {
  potongKasbon('potong_kasbon', 'Potong Kasbon'),
  potongDanRefund('potong_dan_refund', 'Potong Kasbon + Refund Sisa'),
  refundTunai('refund_tunai', 'Refund Tunai'),
  tukarBarang('tukar_barang', 'Tukar Barang / Nota Retur');

  final String code;
  final String label;

  const ReturnSettlementMode(this.code, this.label);

  static ReturnSettlementMode fromCode(String? code) {
    return ReturnSettlementMode.values.firstWhere(
      (mode) => mode.code == code,
      orElse: () => ReturnSettlementMode.potongKasbon,
    );
  }
}

/// Konfigurasi server relay (Cloudflare Worker + D1 / LAN) dan identitas
/// perangkat sales lapangan.
class RelayConfig {
  final String storeId;
  final String storeName;
  final String salespersonName;
  final String deviceId;
  final String relayUrl;
  final String relayToken;
  final DateTime? lastSyncedAt;
  final int snapshotVersion;

  const RelayConfig({
    this.storeId = 'TOKO-UTAMA',
    this.storeName = 'Toko Utama',
    this.salespersonName = 'Sales Lapangan',
    this.deviceId = 'sales-hp-1',
    this.relayUrl = '',
    this.relayToken = '',
    this.lastSyncedAt,
    this.snapshotVersion = 0,
  });

  bool get isRelayConfigured =>
      storeId.trim().isNotEmpty &&
      relayUrl.trim().isNotEmpty &&
      relayToken.trim().isNotEmpty;

  RelayConfig copyWith({
    String? storeId,
    String? storeName,
    String? salespersonName,
    String? deviceId,
    String? relayUrl,
    String? relayToken,
    DateTime? lastSyncedAt,
    int? snapshotVersion,
  }) {
    return RelayConfig(
      storeId: storeId ?? this.storeId,
      storeName: storeName ?? this.storeName,
      salespersonName: salespersonName ?? this.salespersonName,
      deviceId: deviceId ?? this.deviceId,
      relayUrl: relayUrl ?? this.relayUrl,
      relayToken: relayToken ?? this.relayToken,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      snapshotVersion: snapshotVersion ?? this.snapshotVersion,
    );
  }
}

/// Stok muatan barang di kendaraan/tas sales (terpisah dari stok rak toko).
class SalesLoadItem {
  final String productId;
  final String sku;
  final String productName;
  final String unit;
  final double price;
  final int loadedQty;
  final int remainingQty;
  final int returnedGoodQty;
  final int returnedDamagedQty;
  final DateTime updatedAt;

  const SalesLoadItem({
    required this.productId,
    required this.sku,
    required this.productName,
    required this.unit,
    required this.price,
    required this.loadedQty,
    required this.remainingQty,
    this.returnedGoodQty = 0,
    this.returnedDamagedQty = 0,
    required this.updatedAt,
  });

  int get soldQty => loadedQty - remainingQty;

  factory SalesLoadItem.fromMap(Map<String, dynamic> map) {
    return SalesLoadItem(
      productId: map['product_id'] as String,
      sku: (map['sku'] as String?) ?? '',
      productName: map['product_name'] as String,
      unit: (map['unit'] as String?) ?? 'pcs',
      price: (map['price'] as num).toDouble(),
      loadedQty: (map['loaded_qty'] as num).toInt(),
      remainingQty: (map['remaining_qty'] as num).toInt(),
      returnedGoodQty: (map['returned_good_qty'] as num?)?.toInt() ?? 0,
      returnedDamagedQty: (map['returned_damaged_qty'] as num?)?.toInt() ?? 0,
      updatedAt: DateTime.parse(map['updated_at'] as String),
    );
  }

  factory SalesLoadItem.fromSnapshotJson(Map<String, dynamic> json) {
    final loaded = (json['loadedQty'] ?? json['loaded_qty'] ?? 0) as num;
    final remaining =
        (json['remainingQty'] ?? json['remaining_qty'] ?? loaded) as num;
    return SalesLoadItem(
      productId: (json['productId'] ?? json['product_id'] ?? '').toString(),
      sku: (json['sku'] ?? '').toString(),
      productName: (json['productName'] ?? json['product_name'] ?? '').toString(),
      unit: (json['unit'] ?? 'pcs').toString(),
      price: ((json['price'] ?? 0) as num).toDouble(),
      loadedQty: loaded.toInt(),
      remainingQty: remaining.toInt(),
      updatedAt: DateTime.now(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'product_id': productId,
      'sku': sku,
      'product_name': productName,
      'unit': unit,
      'price': price,
      'loaded_qty': loadedQty,
      'remaining_qty': remainingQty,
      'returned_good_qty': returnedGoodQty,
      'returned_damaged_qty': returnedDamagedQty,
      'updated_at': updatedAt.toIso8601String(),
    };
  }
}

/// Data pelanggan/warung lapangan beserta piutang (kasbon) dan pin koordinat
/// Google Maps.
class SalesCustomer {
  final String id;
  final String name;
  final String phone;
  final String address;
  final double? latitude;
  final double? longitude;
  final String locationNotes;
  final double totalDebt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool synced;

  const SalesCustomer({
    required this.id,
    required this.name,
    this.phone = '',
    this.address = '',
    this.latitude,
    this.longitude,
    this.locationNotes = '',
    this.totalDebt = 0,
    required this.createdAt,
    required this.updatedAt,
    this.synced = false,
  });

  bool get hasCoordinates => latitude != null && longitude != null;

  Uri? get googleMapsPinUri {
    if (!hasCoordinates) return null;
    return Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': '$latitude,$longitude',
    });
  }

  Uri? get googleMapsLaunchUri {
    if (hasCoordinates) return googleMapsPinUri;
    final query = [address.trim(), name.trim()]
        .where((part) => part.isNotEmpty)
        .join(', ');
    if (query.isEmpty) return null;
    return Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': query,
    });
  }

  Uri? get whatsappUri {
    final normalized = normalizePhoneDigits(phone);
    if (normalized.length < 8) return null;
    return Uri.parse('https://wa.me/$normalized');
  }

  factory SalesCustomer.fromMap(Map<String, dynamic> map) {
    return SalesCustomer(
      id: map['id'] as String,
      name: map['name'] as String,
      phone: (map['phone'] as String?) ?? '',
      address: (map['address'] as String?) ?? '',
      latitude: (map['latitude'] as num?)?.toDouble(),
      longitude: (map['longitude'] as num?)?.toDouble(),
      locationNotes: (map['location_notes'] as String?) ?? '',
      totalDebt: (map['total_debt'] as num?)?.toDouble() ?? 0,
      createdAt: DateTime.parse(map['created_at'] as String),
      updatedAt: DateTime.parse(map['updated_at'] as String),
      synced: ((map['synced'] as num?)?.toInt() ?? 0) == 1,
    );
  }

  factory SalesCustomer.fromSnapshotJson(Map<String, dynamic> json) {
    final now = DateTime.now();
    return SalesCustomer(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      phone: (json['phone'] ?? '').toString(),
      address: (json['address'] ?? '').toString(),
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      locationNotes:
          (json['locationNotes'] ?? json['location_notes'] ?? '').toString(),
      totalDebt: ((json['totalDebt'] ?? json['total_debt'] ?? 0) as num)
          .toDouble(),
      createdAt: now,
      updatedAt: now,
      synced: true,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'phone': phone,
      'phone_normalized': normalizePhoneDigits(phone),
      'address': address,
      'latitude': latitude,
      'longitude': longitude,
      'location_notes': locationNotes,
      'total_debt': totalDebt,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'synced': synced ? 1 : 0,
    };
  }

  Map<String, dynamic> toPayloadJson() {
    return {
      'id': id,
      'name': name,
      'phone': phone,
      'address': address,
      'latitude': latitude,
      'longitude': longitude,
      'locationNotes': locationNotes,
      'totalDebt': totalDebt,
      'updatedAt': updatedAt.toIso8601String(),
    };
  }
}

/// Rincian item dalam satu transaksi pengantaran/penjualan lapangan.
class SalesVisitItem {
  final String productId;
  final String productName;
  final String unit;
  final int qty;
  final double unitPrice;

  const SalesVisitItem({
    required this.productId,
    required this.productName,
    required this.unit,
    required this.qty,
    required this.unitPrice,
  });

  double get subtotal => roundRupiah(qty * unitPrice);

  factory SalesVisitItem.fromMap(Map<String, dynamic> map) {
    return SalesVisitItem(
      productId: map['product_id'] as String,
      productName: map['product_name'] as String,
      unit: (map['unit'] as String?) ?? 'pcs',
      qty: (map['qty'] as num).toInt(),
      unitPrice: (map['unit_price'] as num).toDouble(),
    );
  }

  Map<String, dynamic> toPayloadJson() {
    return {
      'productId': productId,
      'productName': productName,
      'unit': unit,
      'qty': qty,
      'unitPrice': unitPrice,
      'subtotal': subtotal,
    };
  }
}

/// Mode pembayaran penjualan lapangan.
enum SalePaymentMode {
  cash('cash', 'Tunai'),
  partial('partial', 'Bayar Sebagian (DP)'),
  kasbon('kasbon', 'Kasbon Penuh');

  final String code;
  final String label;

  const SalePaymentMode(this.code, this.label);

  static SalePaymentMode fromCode(String code) {
    return SalePaymentMode.values.firstWhere(
      (mode) => mode.code == code,
      orElse: () => SalePaymentMode.cash,
    );
  }
}

/// Transaksi pengiriman / drop barang ke pelanggan (Tunai, DP, atau Kasbon).
class SalesVisitTransaction {
  final String id;
  final String clientRequestId;
  final String invoiceNumber;
  final String customerId;
  final String customerName;
  final String salespersonName;
  final double totalAmount;
  final double paidAmount;
  final double debtAdded;
  final SalePaymentMode paymentMode;
  final PaymentChannel paymentChannel;
  final String notes;
  final double? latitude;
  final double? longitude;
  final DateTime createdAt;
  final bool synced;
  final List<SalesVisitItem> items;

  const SalesVisitTransaction({
    required this.id,
    this.clientRequestId = '',
    required this.invoiceNumber,
    required this.customerId,
    required this.customerName,
    required this.salespersonName,
    required this.totalAmount,
    required this.paidAmount,
    required this.debtAdded,
    required this.paymentMode,
    this.paymentChannel = PaymentChannel.tunai,
    this.notes = '',
    this.latitude,
    this.longitude,
    required this.createdAt,
    this.synced = false,
    this.items = const [],
  });

  factory SalesVisitTransaction.fromMap(
    Map<String, dynamic> map, {
    List<SalesVisitItem> items = const [],
  }) {
    return SalesVisitTransaction(
      id: map['id'] as String,
      clientRequestId: (map['client_request_id'] as String?) ?? '',
      invoiceNumber: map['invoice_number'] as String,
      customerId: map['customer_id'] as String,
      customerName: map['customer_name'] as String,
      salespersonName: map['salesperson_name'] as String,
      totalAmount: (map['total_amount'] as num).toDouble(),
      paidAmount: (map['paid_amount'] as num).toDouble(),
      debtAdded: (map['debt_added'] as num).toDouble(),
      paymentMode: SalePaymentMode.fromCode(map['payment_mode'] as String),
      paymentChannel: PaymentChannel.fromCode(
        map['payment_channel'] as String?,
      ),
      notes: (map['notes'] as String?) ?? '',
      latitude: (map['latitude'] as num?)?.toDouble(),
      longitude: (map['longitude'] as num?)?.toDouble(),
      createdAt: DateTime.parse(map['created_at'] as String),
      synced: ((map['synced'] as num?)?.toInt() ?? 0) == 1,
      items: items,
    );
  }
}

/// Catatan penagihan kasbon di lapangan.
class SalesDebtCollection {
  final String id;
  final String clientRequestId;
  final String receiptNumber;
  final String customerId;
  final String customerName;
  final String salespersonName;
  final double amountPaid;
  final String paymentMethod;
  final String notes;
  final DateTime collectedAt;
  final bool synced;

  const SalesDebtCollection({
    required this.id,
    this.clientRequestId = '',
    required this.receiptNumber,
    required this.customerId,
    required this.customerName,
    required this.salespersonName,
    required this.amountPaid,
    this.paymentMethod = 'Tunai',
    this.notes = '',
    required this.collectedAt,
    this.synced = false,
  });

  PaymentChannel get channel => PaymentChannel.fromCode(paymentMethod);

  factory SalesDebtCollection.fromMap(Map<String, dynamic> map) {
    return SalesDebtCollection(
      id: map['id'] as String,
      clientRequestId: (map['client_request_id'] as String?) ?? '',
      receiptNumber: map['receipt_number'] as String,
      customerId: map['customer_id'] as String,
      customerName: map['customer_name'] as String,
      salespersonName: map['salesperson_name'] as String,
      amountPaid: (map['amount_paid'] as num).toDouble(),
      paymentMethod: (map['payment_method'] as String?) ?? 'Tunai',
      notes: (map['notes'] as String?) ?? '',
      collectedAt: DateTime.parse(map['collected_at'] as String),
      synced: ((map['synced'] as num?)?.toInt() ?? 0) == 1,
    );
  }
}

/// Kondisi barang retur yang diambil sales dari pelanggan.
enum ReturnCondition {
  layakJual('layak_jual', 'Layak Jual'),
  rusak('rusak', 'Rusak / Kedaluwarsa');

  final String code;
  final String label;

  const ReturnCondition(this.code, this.label);

  static ReturnCondition fromCode(String code) {
    return ReturnCondition.values.firstWhere(
      (value) => value.code == code,
      orElse: () => ReturnCondition.layakJual,
    );
  }
}

/// Catatan pengambilan retur dari pelanggan di lapangan beserta pembukuan
/// nilai potong kasbon dan/atau refund tunai.
class SalesReturnEntry {
  final String id;
  final String clientRequestId;
  final String returnNumber;
  final String customerId;
  final String customerName;
  final String productId;
  final String productName;
  final int qty;
  final double unitPrice;
  final double creditAmount;
  final double cashRefundAmount;
  final ReturnSettlementMode settlementMode;
  final ReturnCondition condition;
  final String reason;
  final DateTime returnedAt;
  final bool synced;

  const SalesReturnEntry({
    required this.id,
    this.clientRequestId = '',
    required this.returnNumber,
    required this.customerId,
    required this.customerName,
    required this.productId,
    required this.productName,
    required this.qty,
    required this.unitPrice,
    required this.creditAmount,
    this.cashRefundAmount = 0,
    this.settlementMode = ReturnSettlementMode.potongKasbon,
    required this.condition,
    this.reason = '',
    required this.returnedAt,
    this.synced = false,
  });

  double get totalReturnValue => roundRupiah(qty * unitPrice);

  factory SalesReturnEntry.fromMap(Map<String, dynamic> map) {
    return SalesReturnEntry(
      id: map['id'] as String,
      clientRequestId: (map['client_request_id'] as String?) ?? '',
      returnNumber: map['return_number'] as String,
      customerId: map['customer_id'] as String,
      customerName: map['customer_name'] as String,
      productId: map['product_id'] as String,
      productName: map['product_name'] as String,
      qty: (map['qty'] as num).toInt(),
      unitPrice: (map['unit_price'] as num).toDouble(),
      creditAmount: (map['credit_amount'] as num).toDouble(),
      cashRefundAmount: (map['cash_refund_amount'] as num?)?.toDouble() ?? 0,
      settlementMode: ReturnSettlementMode.fromCode(
        map['settlement_mode'] as String?,
      ),
      condition: ReturnCondition.fromCode(map['condition'] as String),
      reason: (map['reason'] as String?) ?? '',
      returnedAt: DateTime.parse(map['returned_at'] as String),
      synced: ((map['synced'] as num?)?.toInt() ?? 0) == 1,
    );
  }
}

/// Mutasi kartu stok permanen untuk pertanggungjawaban setiap unit barang.
class StockMovementEntry {
  final int id;
  final String productId;
  final String productName;
  final String bucket;
  final String movementType;
  final int qtyDelta;
  final int balanceAfter;
  final String refType;
  final String refId;
  final String refNumber;
  final String note;
  final DateTime createdAt;

  const StockMovementEntry({
    required this.id,
    required this.productId,
    required this.productName,
    required this.bucket,
    required this.movementType,
    required this.qtyDelta,
    required this.balanceAfter,
    required this.refType,
    required this.refId,
    required this.refNumber,
    this.note = '',
    required this.createdAt,
  });

  factory StockMovementEntry.fromMap(Map<String, dynamic> map) {
    return StockMovementEntry(
      id: (map['id'] as num).toInt(),
      productId: map['product_id'] as String,
      productName: map['product_name'] as String,
      bucket: map['bucket'] as String,
      movementType: map['movement_type'] as String,
      qtyDelta: (map['qty_delta'] as num).toInt(),
      balanceAfter: (map['balance_after'] as num).toInt(),
      refType: map['ref_type'] as String,
      refId: map['ref_id'] as String,
      refNumber: map['ref_number'] as String,
      note: (map['note'] as String?) ?? '',
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }
}

/// Jurnal arus uang & piutang permanen.
class FinancialLedgerEntry {
  final int id;
  final String entryType;
  final String paymentChannel;
  final double cashDelta;
  final double transferDelta;
  final double debtDelta;
  final double grossAmount;
  final String customerId;
  final String customerName;
  final String refType;
  final String refId;
  final String refNumber;
  final String note;
  final DateTime createdAt;

  const FinancialLedgerEntry({
    required this.id,
    required this.entryType,
    required this.paymentChannel,
    required this.cashDelta,
    required this.transferDelta,
    required this.debtDelta,
    required this.grossAmount,
    required this.customerId,
    required this.customerName,
    required this.refType,
    required this.refId,
    required this.refNumber,
    this.note = '',
    required this.createdAt,
  });

  factory FinancialLedgerEntry.fromMap(Map<String, dynamic> map) {
    return FinancialLedgerEntry(
      id: (map['id'] as num).toInt(),
      entryType: map['entry_type'] as String,
      paymentChannel: map['payment_channel'] as String,
      cashDelta: (map['cash_delta'] as num).toDouble(),
      transferDelta: (map['transfer_delta'] as num).toDouble(),
      debtDelta: (map['debt_delta'] as num).toDouble(),
      grossAmount: (map['gross_amount'] as num).toDouble(),
      customerId: (map['customer_id'] as String?) ?? '',
      customerName: (map['customer_name'] as String?) ?? '',
      refType: map['ref_type'] as String,
      refId: map['ref_id'] as String,
      refNumber: map['ref_number'] as String,
      note: (map['note'] as String?) ?? '',
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }
}

/// Hasil rekonsiliasi saldo buku stok terhadap `stock_movements`.
class StockAuditReport {
  final bool isBalanced;
  final List<String> discrepancies;

  const StockAuditReport({
    required this.isBalanced,
    this.discrepancies = const [],
  });
}

/// Ringkasan pembukuan uang masuk, transfer, piutang, dan refund retur hari ini.
class DailyBookkeepingSummary {
  final double grossSalesTotal;
  final double salesCashIn;
  final double salesTransferIn;
  final double newDebtAdded;
  final double collectionCashIn;
  final double collectionTransferIn;
  final double returnDebtCredit;
  final double returnCashRefund;

  const DailyBookkeepingSummary({
    this.grossSalesTotal = 0,
    this.salesCashIn = 0,
    this.salesTransferIn = 0,
    this.newDebtAdded = 0,
    this.collectionCashIn = 0,
    this.collectionTransferIn = 0,
    this.returnDebtCredit = 0,
    this.returnCashRefund = 0,
  });

  double get netCashToDeposit =>
      roundRupiah(salesCashIn + collectionCashIn - returnCashRefund);

  double get totalTransferIn => roundRupiah(salesTransferIn + collectionTransferIn);

  double get totalCollectedAllChannels =>
      roundRupiah(netCashToDeposit + totalTransferIn);
}

/// Item antrean sinkronisasi lokal (SQLite Outbox) sebelum dikirim ke
/// Cloudflare Worker + D1 atau server lokal toko.
class SyncOutboxItem {
  final int id;
  final String eventId;
  final String storeId;
  final String deviceId;
  final String salespersonName;
  final String eventType;
  final Map<String, dynamic> payload;
  final String status;
  final int retryCount;
  final String? lastError;
  final DateTime createdAt;
  final DateTime? sentAt;

  const SyncOutboxItem({
    required this.id,
    required this.eventId,
    required this.storeId,
    required this.deviceId,
    required this.salespersonName,
    required this.eventType,
    required this.payload,
    required this.status,
    required this.retryCount,
    this.lastError,
    required this.createdAt,
    this.sentAt,
  });

  factory SyncOutboxItem.fromMap(Map<String, dynamic> map) {
    return SyncOutboxItem(
      id: (map['id'] as num).toInt(),
      eventId: map['event_id'] as String,
      storeId: map['store_id'] as String,
      deviceId: map['device_id'] as String,
      salespersonName: map['salesperson_name'] as String,
      eventType: map['event_type'] as String,
      payload:
          jsonDecode(map['payload_json'] as String) as Map<String, dynamic>,
      status: map['status'] as String,
      retryCount: (map['retry_count'] as num?)?.toInt() ?? 0,
      lastError: map['last_error'] as String?,
      createdAt: DateTime.parse(map['created_at'] as String),
      sentAt: map['sent_at'] != null
          ? DateTime.tryParse(map['sent_at'] as String)
          : null,
    );
  }

  Map<String, dynamic> toRelayEventJson() {
    return {
      'eventId': eventId,
      'storeId': storeId,
      'deviceId': deviceId,
      'salespersonName': salespersonName,
      'eventType': eventType,
      'payload': payload,
      'createdAt': createdAt.toIso8601String(),
    };
  }
}
