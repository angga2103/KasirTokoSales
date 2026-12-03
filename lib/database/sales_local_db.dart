import 'dart:convert';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/sales_models.dart';

/// Input baris item saat sales membuat transaksi pengiriman/penjualan lapangan.
class SaleCartLineInput {
  final String productId;
  final int qty;

  const SaleCartLineInput({
    required this.productId,
    required this.qty,
  });
}

/// Database SQLite lokal (Offline-First + Ledger Stok/Keuangan + Outbox Queue)
/// untuk menjamin pertanggungjawaban stok, pembukuan kas/piutang/retur yang
/// benar, serta nol kehilangan & nol duplikasi transaksi offline.
class SalesLocalDb {
  SalesLocalDb._();

  static final SalesLocalDb instance = SalesLocalDb._();
  static const Uuid _uuid = Uuid();
  static const int _schemaVersion = 2;

  Database? _database;

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) {
      return _database!;
    }
    _database = await _openAppDatabase();
    return _database!;
  }

  /// Membuka database terisolasi (in-memory atau path sementara) untuk pengujian.
  Future<void> openTestDatabase({DatabaseFactory? factory}) async {
    await closeDatabase();
    final dbFactory = factory ?? databaseFactory;
    _database = await dbFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: _schemaVersion,
        onConfigure: _configureConnection,
        onCreate: _createSchema,
        onUpgrade: _upgradeSchema,
      ),
    );
  }

  /// Menutup koneksi database aktif (penting untuk teardown test).
  Future<void> closeDatabase() async {
    final db = _database;
    _database = null;
    if (db != null && db.isOpen) {
      await db.close();
    }
  }

  Future<Database> _openAppDatabase() async {
    final docsDir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(docsDir.path, 'kasirtoko_sales_v1.db');
    return openDatabase(
      dbPath,
      version: _schemaVersion,
      onConfigure: _configureConnection,
      onCreate: _createSchema,
      onUpgrade: _upgradeSchema,
    );
  }

  Future<void> _configureConnection(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    await db.execute('PRAGMA busy_timeout = 5000');
    try {
      await db.execute('PRAGMA journal_mode = WAL');
    } catch (_) {
      // Abaikan jika environment in-memory SQLite tidak mendukung WAL.
    }
  }

  Future<void> _createSchema(Database db, int version) async {
    await db.execute('''
      CREATE TABLE relay_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE sales_load_items (
        product_id TEXT PRIMARY KEY,
        sku TEXT NOT NULL,
        product_name TEXT NOT NULL,
        unit TEXT NOT NULL,
        price REAL NOT NULL CHECK(price >= 0),
        loaded_qty INTEGER NOT NULL CHECK(loaded_qty >= 0),
        remaining_qty INTEGER NOT NULL CHECK(remaining_qty >= 0 AND remaining_qty <= loaded_qty),
        returned_good_qty INTEGER NOT NULL DEFAULT 0 CHECK(returned_good_qty >= 0),
        returned_damaged_qty INTEGER NOT NULL DEFAULT 0 CHECK(returned_damaged_qty >= 0),
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE sales_customers (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        phone TEXT NOT NULL DEFAULT '',
        phone_normalized TEXT NOT NULL DEFAULT '',
        address TEXT NOT NULL DEFAULT '',
        latitude REAL,
        longitude REAL,
        location_notes TEXT NOT NULL DEFAULT '',
        total_debt REAL NOT NULL DEFAULT 0 CHECK(total_debt >= 0),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE sales_transactions (
        id TEXT PRIMARY KEY,
        client_request_id TEXT NOT NULL UNIQUE,
        invoice_number TEXT NOT NULL UNIQUE,
        customer_id TEXT NOT NULL,
        customer_name TEXT NOT NULL,
        salesperson_name TEXT NOT NULL,
        total_amount REAL NOT NULL CHECK(total_amount >= 0),
        paid_amount REAL NOT NULL CHECK(paid_amount >= 0),
        debt_added REAL NOT NULL CHECK(debt_added >= 0),
        payment_mode TEXT NOT NULL,
        payment_channel TEXT NOT NULL DEFAULT 'Tunai',
        notes TEXT NOT NULL DEFAULT '',
        latitude REAL,
        longitude REAL,
        created_at TEXT NOT NULL,
        synced INTEGER NOT NULL DEFAULT 0,
        CHECK(ABS((paid_amount + debt_added) - total_amount) < 0.01),
        FOREIGN KEY (customer_id) REFERENCES sales_customers(id)
      )
    ''');

    await db.execute('''
      CREATE TABLE sales_transaction_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        transaction_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        product_name TEXT NOT NULL,
        unit TEXT NOT NULL,
        qty INTEGER NOT NULL CHECK(qty > 0),
        unit_price REAL NOT NULL CHECK(unit_price >= 0),
        subtotal REAL NOT NULL CHECK(subtotal >= 0),
        FOREIGN KEY (transaction_id) REFERENCES sales_transactions(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE sales_debt_collections (
        id TEXT PRIMARY KEY,
        client_request_id TEXT NOT NULL UNIQUE,
        receipt_number TEXT NOT NULL UNIQUE,
        customer_id TEXT NOT NULL,
        customer_name TEXT NOT NULL,
        salesperson_name TEXT NOT NULL,
        amount_paid REAL NOT NULL CHECK(amount_paid > 0),
        payment_method TEXT NOT NULL,
        notes TEXT NOT NULL DEFAULT '',
        collected_at TEXT NOT NULL,
        synced INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (customer_id) REFERENCES sales_customers(id)
      )
    ''');

    await db.execute('''
      CREATE TABLE sales_returns (
        id TEXT PRIMARY KEY,
        client_request_id TEXT NOT NULL UNIQUE,
        return_number TEXT NOT NULL UNIQUE,
        customer_id TEXT NOT NULL,
        customer_name TEXT NOT NULL,
        product_id TEXT NOT NULL,
        product_name TEXT NOT NULL,
        qty INTEGER NOT NULL CHECK(qty > 0),
        unit_price REAL NOT NULL CHECK(unit_price >= 0),
        credit_amount REAL NOT NULL CHECK(credit_amount >= 0),
        cash_refund_amount REAL NOT NULL DEFAULT 0 CHECK(cash_refund_amount >= 0),
        settlement_mode TEXT NOT NULL DEFAULT 'potong_kasbon',
        condition TEXT NOT NULL,
        reason TEXT NOT NULL DEFAULT '',
        returned_at TEXT NOT NULL,
        synced INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (customer_id) REFERENCES sales_customers(id)
      )
    ''');

    await _createLedgerAndOutboxTables(db);
  }

  Future<void> _createLedgerAndOutboxTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS stock_movements (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        product_id TEXT NOT NULL,
        product_name TEXT NOT NULL,
        bucket TEXT NOT NULL,
        movement_type TEXT NOT NULL,
        qty_delta INTEGER NOT NULL,
        balance_after INTEGER NOT NULL CHECK(balance_after >= 0),
        ref_type TEXT NOT NULL,
        ref_id TEXT NOT NULL,
        ref_number TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS financial_ledger (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entry_type TEXT NOT NULL,
        payment_channel TEXT NOT NULL,
        cash_delta REAL NOT NULL,
        transfer_delta REAL NOT NULL,
        debt_delta REAL NOT NULL,
        gross_amount REAL NOT NULL,
        customer_id TEXT NOT NULL DEFAULT '',
        customer_name TEXT NOT NULL DEFAULT '',
        ref_type TEXT NOT NULL,
        ref_id TEXT NOT NULL,
        ref_number TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS debt_ledger (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id TEXT NOT NULL,
        customer_name TEXT NOT NULL,
        entry_type TEXT NOT NULL,
        delta_amount REAL NOT NULL,
        balance_after REAL NOT NULL CHECK(balance_after >= 0),
        ref_type TEXT NOT NULL,
        ref_id TEXT NOT NULL,
        ref_number TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        FOREIGN KEY (customer_id) REFERENCES sales_customers(id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_outbox (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        event_id TEXT NOT NULL UNIQUE,
        store_id TEXT NOT NULL,
        device_id TEXT NOT NULL,
        salesperson_name TEXT NOT NULL,
        event_type TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        acked_by_admin INTEGER NOT NULL DEFAULT 0,
        retry_count INTEGER NOT NULL DEFAULT 0,
        last_error TEXT,
        created_at TEXT NOT NULL,
        sent_at TEXT
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_outbox_status ON sync_outbox (status, id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_customers_phone ON sales_customers (phone_normalized)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_stock_movements_prod ON stock_movements (product_id, bucket, id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_debt_ledger_cust ON debt_ledger (customer_id, id)',
    );
  }

  Future<void> _upgradeSchema(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await _addColumnIfMissing(
        db,
        table: 'sales_transactions',
        column: 'client_request_id',
        definition: "TEXT NOT NULL DEFAULT ''",
      );
      await _addColumnIfMissing(
        db,
        table: 'sales_transactions',
        column: 'payment_channel',
        definition: "TEXT NOT NULL DEFAULT 'Tunai'",
      );
      await _addColumnIfMissing(
        db,
        table: 'sales_debt_collections',
        column: 'client_request_id',
        definition: "TEXT NOT NULL DEFAULT ''",
      );
      await _addColumnIfMissing(
        db,
        table: 'sales_returns',
        column: 'client_request_id',
        definition: "TEXT NOT NULL DEFAULT ''",
      );
      await _addColumnIfMissing(
        db,
        table: 'sales_returns',
        column: 'cash_refund_amount',
        definition: 'REAL NOT NULL DEFAULT 0',
      );
      await _addColumnIfMissing(
        db,
        table: 'sales_returns',
        column: 'settlement_mode',
        definition: "TEXT NOT NULL DEFAULT 'potong_kasbon'",
      );
      await _addColumnIfMissing(
        db,
        table: 'sync_outbox',
        column: 'acked_by_admin',
        definition: 'INTEGER NOT NULL DEFAULT 0',
      );
      await _createLedgerAndOutboxTables(db);
    }
  }

  Future<void> _addColumnIfMissing(
    Database db, {
    required String table,
    required String column,
    required String definition,
  }) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    final exists = columns.any((row) => row['name'] == column);
    if (!exists) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
    }
  }

  Future<RelayConfig> getRelayConfig() async {
    final db = await database;
    final rows = await db.query('relay_settings');
    final map = <String, String>{
      for (final row in rows) row['key'] as String: row['value'] as String,
    };

    return RelayConfig(
      storeId: map['store_id'] ?? 'TOKO-UTAMA',
      storeName: map['store_name'] ?? 'Toko Utama',
      salespersonName: map['salesperson_name'] ?? 'Sales Lapangan',
      deviceId: map['device_id'] ?? 'sales-hp-1',
      relayUrl: map['relay_url'] ?? '',
      relayToken: map['relay_token'] ?? '',
      lastSyncedAt: map['last_synced_at'] != null
          ? DateTime.tryParse(map['last_synced_at']!)
          : null,
      snapshotVersion: int.tryParse(map['snapshot_version'] ?? '') ?? 0,
    );
  }

  Future<void> saveRelayConfig(RelayConfig config) async {
    final db = await database;
    final entries = <String, String>{
      'store_id': config.storeId.trim().isEmpty
          ? 'TOKO-UTAMA'
          : config.storeId.trim(),
      'store_name': config.storeName.trim().isEmpty
          ? 'Toko Utama'
          : config.storeName.trim(),
      'salesperson_name': config.salespersonName.trim().isEmpty
          ? 'Sales Lapangan'
          : config.salespersonName.trim(),
      'device_id': config.deviceId.trim().isEmpty
          ? 'sales-hp-1'
          : config.deviceId.trim(),
      'relay_url': config.relayUrl.trim(),
      'relay_token': config.relayToken.trim(),
      'snapshot_version': config.snapshotVersion.toString(),
      if (config.lastSyncedAt != null)
        'last_synced_at': config.lastSyncedAt!.toIso8601String(),
    };

    await db.transaction((txn) async {
      for (final entry in entries.entries) {
        await txn.insert(
          'relay_settings',
          {'key': entry.key, 'value': entry.value},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<List<SalesLoadItem>> getLoadItems() async {
    final db = await database;
    final rows = await db.query(
      'sales_load_items',
      orderBy: 'product_name ASC',
    );
    return rows.map(SalesLoadItem.fromMap).toList();
  }

  Future<List<SalesCustomer>> getCustomers({String query = ''}) async {
    final db = await database;
    final trimmed = query.trim();
    final rows = trimmed.isEmpty
        ? await db.query(
            'sales_customers',
            orderBy: 'total_debt DESC, name ASC',
          )
        : await db.query(
            'sales_customers',
            where:
                'LOWER(name) LIKE ? OR phone LIKE ? OR LOWER(address) LIKE ?',
            whereArgs: [
              '%${trimmed.toLowerCase()}%',
              '%$trimmed%',
              '%${trimmed.toLowerCase()}%',
            ],
            orderBy: 'total_debt DESC, name ASC',
          );
    return rows.map(SalesCustomer.fromMap).toList();
  }

  Future<List<SalesVisitTransaction>> getTransactions() async {
    final db = await database;
    final txRows = await db.query(
      'sales_transactions',
      orderBy: 'created_at DESC',
    );
    final itemRows = await db.query(
      'sales_transaction_items',
      orderBy: 'id ASC',
    );

    final itemsByTx = <String, List<SalesVisitItem>>{};
    for (final row in itemRows) {
      final txId = row['transaction_id'] as String;
      itemsByTx.putIfAbsent(txId, () => []).add(SalesVisitItem.fromMap(row));
    }

    return txRows
        .map(
          (row) => SalesVisitTransaction.fromMap(
            row,
            items: itemsByTx[row['id'] as String] ?? const [],
          ),
        )
        .toList();
  }

  Future<List<SalesDebtCollection>> getDebtCollections() async {
    final db = await database;
    final rows = await db.query(
      'sales_debt_collections',
      orderBy: 'collected_at DESC',
    );
    return rows.map(SalesDebtCollection.fromMap).toList();
  }

  Future<List<SalesReturnEntry>> getReturns() async {
    final db = await database;
    final rows = await db.query(
      'sales_returns',
      orderBy: 'returned_at DESC',
    );
    return rows.map(SalesReturnEntry.fromMap).toList();
  }

  Future<List<StockMovementEntry>> getStockMovements({int limit = 100}) async {
    final db = await database;
    final rows = await db.query(
      'stock_movements',
      orderBy: 'id DESC',
      limit: limit,
    );
    return rows.map(StockMovementEntry.fromMap).toList();
  }

  Future<List<FinancialLedgerEntry>> getFinancialLedger({
    int limit = 100,
  }) async {
    final db = await database;
    final rows = await db.query(
      'financial_ledger',
      orderBy: 'id DESC',
      limit: limit,
    );
    return rows.map(FinancialLedgerEntry.fromMap).toList();
  }

  Future<List<SyncOutboxItem>> getPendingOutboxItems() async {
    final db = await database;
    final rows = await db.query(
      'sync_outbox',
      where: 'status != ?',
      whereArgs: ['sent'],
      orderBy: 'id ASC',
    );
    return rows.map(SyncOutboxItem.fromMap).toList();
  }

  Future<int> getPendingOutboxCount() async {
    final db = await database;
    final result = await db.rawQuery(
      "SELECT COUNT(*) AS cnt FROM sync_outbox WHERE status != 'sent'",
    );
    return (result.first['cnt'] as num?)?.toInt() ?? 0;
  }

  /// Ringkasan pembukuan keuangan hari ini dari `financial_ledger` (Tunai wajib
  /// setor terpisah dari Transfer, piutang baru, dan potongan/refund retur).
  Future<DailyBookkeepingSummary> getDailyBookkeepingSummary({
    DateTime? date,
  }) async {
    final db = await database;
    final target = date ?? DateTime.now();
    final dayStart = DateTime(target.year, target.month, target.day);
    final dayEnd = dayStart.add(const Duration(days: 1));

    final rows = await db.query(
      'financial_ledger',
      where: 'created_at >= ? AND created_at < ?',
      whereArgs: [dayStart.toIso8601String(), dayEnd.toIso8601String()],
    );

    var grossSalesTotal = 0.0;
    var salesCashIn = 0.0;
    var salesTransferIn = 0.0;
    var newDebtAdded = 0.0;
    var collectionCashIn = 0.0;
    var collectionTransferIn = 0.0;
    var returnDebtCredit = 0.0;
    var returnCashRefund = 0.0;

    for (final row in rows) {
      final entryType = row['entry_type'] as String;
      final cashDelta = (row['cash_delta'] as num).toDouble();
      final transferDelta = (row['transfer_delta'] as num).toDouble();
      final debtDelta = (row['debt_delta'] as num).toDouble();
      final grossAmount = (row['gross_amount'] as num).toDouble();

      switch (entryType) {
        case 'sale_visit':
          grossSalesTotal += grossAmount;
          salesCashIn += cashDelta;
          salesTransferIn += transferDelta;
          newDebtAdded += debtDelta;
        case 'debt_collection':
          collectionCashIn += cashDelta;
          collectionTransferIn += transferDelta;
        case 'field_return':
          returnDebtCredit += -debtDelta;
          returnCashRefund += -cashDelta;
      }
    }

    return DailyBookkeepingSummary(
      grossSalesTotal: roundRupiah(grossSalesTotal),
      salesCashIn: roundRupiah(salesCashIn),
      salesTransferIn: roundRupiah(salesTransferIn),
      newDebtAdded: roundRupiah(newDebtAdded),
      collectionCashIn: roundRupiah(collectionCashIn),
      collectionTransferIn: roundRupiah(collectionTransferIn),
      returnDebtCredit: roundRupiah(returnDebtCredit),
      returnCashRefund: roundRupiah(returnCashRefund),
    );
  }

  /// Memverifikasi kecocokan penuh antara stok berjalan vs `stock_movements`
  /// dan piutang pelanggan vs `debt_ledger`.
  Future<StockAuditReport> auditStockAccountability() async {
    final db = await database;
    final discrepancies = <String>[];

    final loads = await db.query('sales_load_items');
    for (final load in loads) {
      final productId = load['product_id'] as String;
      final name = load['product_name'] as String;
      final remaining = (load['remaining_qty'] as num).toInt();
      final returnedGood = (load['returned_good_qty'] as num).toInt();
      final returnedDamaged = (load['returned_damaged_qty'] as num).toInt();

      final sumRows = await db.rawQuery(
        '''
        SELECT bucket, COALESCE(SUM(qty_delta), 0) AS total_delta
        FROM stock_movements
        WHERE product_id = ?
        GROUP BY bucket
        ''',
        [productId],
      );
      final byBucket = <String, int>{
        for (final row in sumRows)
          row['bucket'] as String: (row['total_delta'] as num).toInt(),
      };

      final canvasSum = byBucket['canvas'] ?? 0;
      final goodSum = byBucket['return_good'] ?? 0;
      final damagedSum = byBucket['return_damaged'] ?? 0;

      if (canvasSum != remaining) {
        discrepancies.add(
          '$name: sisa kanvas $remaining != mutasi kartu stok $canvasSum.',
        );
      }
      if (goodSum != returnedGood) {
        discrepancies.add(
          '$name: retur layak jual $returnedGood != mutasi $goodSum.',
        );
      }
      if (damagedSum != returnedDamaged) {
        discrepancies.add(
          '$name: retur rusak $returnedDamaged != mutasi $damagedSum.',
        );
      }
    }

    final customers = await db.query('sales_customers');
    for (final c in customers) {
      final id = c['id'] as String;
      final name = c['name'] as String;
      final totalDebt = roundRupiah((c['total_debt'] as num).toDouble());
      final ledgerRows = await db.rawQuery(
        'SELECT COALESCE(SUM(delta_amount), 0) AS total_delta FROM debt_ledger WHERE customer_id = ?',
        [id],
      );
      final ledgerSum = roundRupiah(
        (ledgerRows.first['total_delta'] as num).toDouble(),
      );
      if ((totalDebt - ledgerSum).abs() >= 1.0) {
        discrepancies.add(
          '$name: kasbon $totalDebt != buku piutang $ledgerSum.',
        );
      }
    }

    return StockAuditReport(
      isBalanced: discrepancies.isEmpty,
      discrepancies: discrepancies,
    );
  }

  /// Menyimpan pelanggan baru atau memperbarui alamat/koordinat Google Maps
  /// pelanggan lama sambil memasukkan event ke outbox lokal.
  Future<SalesCustomer> saveCustomerWithLocation({
    String? customerId,
    required String name,
    String phone = '',
    String address = '',
    double? latitude,
    double? longitude,
    String locationNotes = '',
    double initialDebt = 0,
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw ArgumentError('Nama pelanggan tidak boleh kosong.');
    }
    if ((latitude == null) != (longitude == null)) {
      throw ArgumentError('Latitude dan longitude harus diisi berpasangan.');
    }
    if (latitude != null && (latitude < -90 || latitude > 90)) {
      throw ArgumentError('Latitude harus di antara -90 dan 90.');
    }
    if (longitude != null && (longitude < -180 || longitude > 180)) {
      throw ArgumentError('Longitude harus di antara -180 dan 180.');
    }
    final cleanInitialDebt = roundRupiah(initialDebt);
    if (cleanInitialDebt < 0) {
      throw ArgumentError('Saldo awal kasbon tidak boleh negatif.');
    }

    final db = await database;
    final config = await getRelayConfig();
    final normalizedPhone = normalizePhoneDigits(phone);
    final now = DateTime.now();

    return db.transaction((txn) async {
      if (normalizedPhone.isNotEmpty) {
        final dupes = await txn.query(
          'sales_customers',
          where: customerId == null
              ? 'phone_normalized = ?'
              : 'phone_normalized = ? AND id != ?',
          whereArgs: customerId == null
              ? [normalizedPhone]
              : [normalizedPhone, customerId],
          limit: 1,
        );
        if (dupes.isNotEmpty) {
          throw StateError(
            'Nomor HP sudah terdaftar atas nama ${dupes.first['name']}.',
          );
        }
      }

      SalesCustomer? existing;
      if (customerId != null) {
        final rows = await txn.query(
          'sales_customers',
          where: 'id = ?',
          whereArgs: [customerId],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          existing = SalesCustomer.fromMap(rows.first);
        }
      }

      final customer = SalesCustomer(
        id: existing?.id ?? (customerId ?? _uuid.v4()),
        name: trimmedName,
        phone: phone.trim(),
        address: address.trim(),
        latitude: latitude,
        longitude: longitude,
        locationNotes: locationNotes.trim(),
        totalDebt: existing?.totalDebt ?? cleanInitialDebt,
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,
        synced: false,
      );

      await txn.insert(
        'sales_customers',
        customer.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      if (existing == null && cleanInitialDebt > 0) {
        await txn.insert('debt_ledger', {
          'customer_id': customer.id,
          'customer_name': customer.name,
          'entry_type': 'opening_snapshot',
          'delta_amount': cleanInitialDebt,
          'balance_after': cleanInitialDebt,
          'ref_type': 'customer_create',
          'ref_id': customer.id,
          'ref_number': customer.id,
          'note': 'Saldo awal pelanggan baru',
          'created_at': now.toIso8601String(),
        });
      }

      await _enqueueOutboxTxn(
        txn: txn,
        config: config,
        eventType: 'customer_upsert',
        payload: customer.toPayloadJson(),
        createdAt: now,
      );

      return customer;
    });
  }

  /// Mencatat pengiriman/penjualan lapangan (Tunai, DP Sebagian, atau Kasbon)
  /// secara atomik dengan idempotensi `clientRequestId`, mutasi `stock_movements`,
  /// `financial_ledger`, `debt_ledger`, dan `sync_outbox`.
  Future<SalesVisitTransaction> createSaleTransaction({
    required String customerId,
    required List<SaleCartLineInput> lines,
    required double paidAmount,
    PaymentChannel paymentChannel = PaymentChannel.tunai,
    String notes = '',
    double? latitude,
    double? longitude,
    String? clientRequestId,
  }) async {
    if (lines.isEmpty) {
      throw ArgumentError('Pilih minimal 1 barang muatan sebelum simpan.');
    }
    if (paidAmount < 0) {
      throw ArgumentError('Nominal bayar tidak boleh negatif.');
    }

    final db = await database;
    final config = await getRelayConfig();
    final now = DateTime.now();
    final requestKey = (clientRequestId?.trim().isNotEmpty ?? false)
        ? clientRequestId!.trim()
        : _uuid.v4();

    return db.transaction((txn) async {
      final existingTx = await _findExistingSaleByRequestId(txn, requestKey);
      if (existingTx != null) {
        return existingTx;
      }

      final customerRows = await txn.query(
        'sales_customers',
        where: 'id = ?',
        whereArgs: [customerId],
        limit: 1,
      );
      if (customerRows.isEmpty) {
        throw StateError('Pelanggan tidak ditemukan.');
      }
      final customer = SalesCustomer.fromMap(customerRows.first);

      final groupedQty = <String, int>{};
      for (final line in lines) {
        if (line.qty <= 0) {
          throw ArgumentError('Jumlah barang harus lebih dari 0.');
        }
        groupedQty[line.productId] =
            (groupedQty[line.productId] ?? 0) + line.qty;
      }

      final txId = _uuid.v4();
      final invoiceNumber = _generateDocNumber('SLS', now);
      final visitItems = <SalesVisitItem>[];
      var totalAmount = 0.0;

      for (final entry in groupedQty.entries) {
        final loadRows = await txn.query(
          'sales_load_items',
          where: 'product_id = ?',
          whereArgs: [entry.key],
          limit: 1,
        );
        if (loadRows.isEmpty) {
          throw StateError('Barang tidak ada dalam daftar muatan sales.');
        }
        final item = SalesLoadItem.fromMap(loadRows.first);
        if (entry.value > item.remainingQty) {
          throw StateError(
            'Sisa muatan ${item.productName} hanya ${item.remainingQty} ${item.unit}.',
          );
        }

        final visitItem = SalesVisitItem(
          productId: item.productId,
          productName: item.productName,
          unit: item.unit,
          qty: entry.value,
          unitPrice: item.price,
        );
        visitItems.add(visitItem);
        totalAmount = roundRupiah(totalAmount + visitItem.subtotal);

        final nextRemaining = item.remainingQty - entry.value;
        await txn.update(
          'sales_load_items',
          {
            'remaining_qty': nextRemaining,
            'updated_at': now.toIso8601String(),
          },
          where: 'product_id = ?',
          whereArgs: [item.productId],
        );

        await txn.insert('stock_movements', {
          'product_id': item.productId,
          'product_name': item.productName,
          'bucket': 'canvas',
          'movement_type': 'sale_out',
          'qty_delta': -entry.value,
          'balance_after': nextRemaining,
          'ref_type': 'sale_visit',
          'ref_id': txId,
          'ref_number': invoiceNumber,
          'note': 'Kirim ke ${customer.name}',
          'created_at': now.toIso8601String(),
        });
      }

      final cleanPaid = roundRupiah(paidAmount);
      final clampedPaid = cleanPaid >= totalAmount ? totalAmount : cleanPaid;
      final debtAdded = roundRupiah(totalAmount - clampedPaid);
      final paymentMode = debtAdded <= 0
          ? SalePaymentMode.cash
          : (clampedPaid <= 0
              ? SalePaymentMode.kasbon
              : SalePaymentMode.partial);
      final effectiveChannel = clampedPaid <= 0
          ? PaymentChannel.tunai
          : paymentChannel;

      await txn.insert('sales_transactions', {
        'id': txId,
        'client_request_id': requestKey,
        'invoice_number': invoiceNumber,
        'customer_id': customer.id,
        'customer_name': customer.name,
        'salesperson_name': config.salespersonName,
        'total_amount': totalAmount,
        'paid_amount': clampedPaid,
        'debt_added': debtAdded,
        'payment_mode': paymentMode.code,
        'payment_channel': effectiveChannel.code,
        'notes': notes.trim(),
        'latitude': latitude,
        'longitude': longitude,
        'created_at': now.toIso8601String(),
        'synced': 0,
      });

      for (final item in visitItems) {
        await txn.insert('sales_transaction_items', {
          'transaction_id': txId,
          'product_id': item.productId,
          'product_name': item.productName,
          'unit': item.unit,
          'qty': item.qty,
          'unit_price': item.unitPrice,
          'subtotal': item.subtotal,
        });
      }

      final cashDelta =
          effectiveChannel == PaymentChannel.tunai ? clampedPaid : 0.0;
      final transferDelta =
          effectiveChannel == PaymentChannel.transfer ? clampedPaid : 0.0;

      await txn.insert('financial_ledger', {
        'entry_type': 'sale_visit',
        'payment_channel':
            clampedPaid <= 0 ? 'Kasbon' : effectiveChannel.code,
        'cash_delta': cashDelta,
        'transfer_delta': transferDelta,
        'debt_delta': debtAdded,
        'gross_amount': totalAmount,
        'customer_id': customer.id,
        'customer_name': customer.name,
        'ref_type': 'sale_visit',
        'ref_id': txId,
        'ref_number': invoiceNumber,
        'note': notes.trim(),
        'created_at': now.toIso8601String(),
      });

      if (debtAdded > 0) {
        final nextDebt = roundRupiah(customer.totalDebt + debtAdded);
        await txn.update(
          'sales_customers',
          {
            'total_debt': nextDebt,
            'updated_at': now.toIso8601String(),
            'synced': 0,
          },
          where: 'id = ?',
          whereArgs: [customer.id],
        );

        await txn.insert('debt_ledger', {
          'customer_id': customer.id,
          'customer_name': customer.name,
          'entry_type': 'sale_kasbon',
          'delta_amount': debtAdded,
          'balance_after': nextDebt,
          'ref_type': 'sale_visit',
          'ref_id': txId,
          'ref_number': invoiceNumber,
          'note': paymentMode.label,
          'created_at': now.toIso8601String(),
        });
      }

      final createdTx = SalesVisitTransaction(
        id: txId,
        clientRequestId: requestKey,
        invoiceNumber: invoiceNumber,
        customerId: customer.id,
        customerName: customer.name,
        salespersonName: config.salespersonName,
        totalAmount: totalAmount,
        paidAmount: clampedPaid,
        debtAdded: debtAdded,
        paymentMode: paymentMode,
        paymentChannel: effectiveChannel,
        notes: notes.trim(),
        latitude: latitude,
        longitude: longitude,
        createdAt: now,
        synced: false,
        items: visitItems,
      );

      await _enqueueOutboxTxn(
        txn: txn,
        config: config,
        eventType: 'sale_visit',
        payload: {
          'transactionId': txId,
          'clientRequestId': requestKey,
          'invoiceNumber': invoiceNumber,
          'customerId': customer.id,
          'customerName': customer.name,
          'paymentMode': paymentMode.code,
          'paymentChannel': effectiveChannel.code,
          'totalAmount': totalAmount,
          'paidAmount': clampedPaid,
          'debtAdded': debtAdded,
          'notes': notes.trim(),
          'latitude': latitude,
          'longitude': longitude,
          'items': visitItems.map((e) => e.toPayloadJson()).toList(),
          'createdAt': now.toIso8601String(),
        },
        createdAt: now,
      );

      return createdTx;
    });
  }

  /// Mencatat penagihan hutang/kasbon di lapangan secara atomik dengan
  /// idempotensi `clientRequestId` serta pemisahan kanal Tunai / Transfer.
  Future<SalesDebtCollection> recordDebtCollection({
    required String customerId,
    required double amountPaid,
    String paymentMethod = 'Tunai',
    String notes = '',
    String? clientRequestId,
  }) async {
    final cleanAmount = roundRupiah(amountPaid);
    if (cleanAmount <= 0) {
      throw ArgumentError('Nominal tagihan harus lebih dari 0.');
    }

    final db = await database;
    final config = await getRelayConfig();
    final now = DateTime.now();
    final requestKey = (clientRequestId?.trim().isNotEmpty ?? false)
        ? clientRequestId!.trim()
        : _uuid.v4();
    final channel = PaymentChannel.fromCode(paymentMethod);

    return db.transaction((txn) async {
      final existingRows = await txn.query(
        'sales_debt_collections',
        where: 'client_request_id = ?',
        whereArgs: [requestKey],
        limit: 1,
      );
      if (existingRows.isNotEmpty) {
        return SalesDebtCollection.fromMap(existingRows.first);
      }

      final rows = await txn.query(
        'sales_customers',
        where: 'id = ?',
        whereArgs: [customerId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Pelanggan tidak ditemukan.');
      }
      final customer = SalesCustomer.fromMap(rows.first);
      final currentDebt = roundRupiah(customer.totalDebt);
      if (currentDebt <= 0) {
        throw StateError('Pelanggan ini tidak memiliki tunggakan kasbon.');
      }
      if (cleanAmount > currentDebt) {
        throw StateError(
          'Nominal bayar melebihi sisa kasbon (${currentDebt.toStringAsFixed(0)}).',
        );
      }

      final collectionId = _uuid.v4();
      final receiptNumber = _generateDocNumber('TGH', now);
      final remainingDebt = roundRupiah(max(0.0, currentDebt - cleanAmount));

      await txn.update(
        'sales_customers',
        {
          'total_debt': remainingDebt,
          'updated_at': now.toIso8601String(),
          'synced': 0,
        },
        where: 'id = ?',
        whereArgs: [customer.id],
      );

      final collection = SalesDebtCollection(
        id: collectionId,
        clientRequestId: requestKey,
        receiptNumber: receiptNumber,
        customerId: customer.id,
        customerName: customer.name,
        salespersonName: config.salespersonName,
        amountPaid: cleanAmount,
        paymentMethod: channel.code,
        notes: notes.trim(),
        collectedAt: now,
        synced: false,
      );

      await txn.insert('sales_debt_collections', {
        'id': collection.id,
        'client_request_id': requestKey,
        'receipt_number': collection.receiptNumber,
        'customer_id': collection.customerId,
        'customer_name': collection.customerName,
        'salesperson_name': collection.salespersonName,
        'amount_paid': collection.amountPaid,
        'payment_method': collection.paymentMethod,
        'notes': collection.notes,
        'collected_at': collection.collectedAt.toIso8601String(),
        'synced': 0,
      });

      await txn.insert('financial_ledger', {
        'entry_type': 'debt_collection',
        'payment_channel': channel.code,
        'cash_delta': channel == PaymentChannel.tunai ? cleanAmount : 0.0,
        'transfer_delta':
            channel == PaymentChannel.transfer ? cleanAmount : 0.0,
        'debt_delta': -cleanAmount,
        'gross_amount': cleanAmount,
        'customer_id': customer.id,
        'customer_name': customer.name,
        'ref_type': 'debt_collection',
        'ref_id': collection.id,
        'ref_number': collection.receiptNumber,
        'note': collection.notes,
        'created_at': now.toIso8601String(),
      });

      await txn.insert('debt_ledger', {
        'customer_id': customer.id,
        'customer_name': customer.name,
        'entry_type': 'debt_collection',
        'delta_amount': -cleanAmount,
        'balance_after': remainingDebt,
        'ref_type': 'debt_collection',
        'ref_id': collection.id,
        'ref_number': collection.receiptNumber,
        'note': 'Tagihan ${channel.code}',
        'created_at': now.toIso8601String(),
      });

      await _enqueueOutboxTxn(
        txn: txn,
        config: config,
        eventType: 'debt_collection',
        payload: {
          'collectionId': collection.id,
          'clientRequestId': requestKey,
          'receiptNumber': collection.receiptNumber,
          'customerId': customer.id,
          'customerName': customer.name,
          'amountPaid': cleanAmount,
          'remainingDebt': remainingDebt,
          'paymentMethod': collection.paymentMethod,
          'notes': collection.notes,
          'collectedAt': now.toIso8601String(),
        },
        createdAt: now,
      );

      return collection;
    });
  }

  /// Mencatat pengambilan barang retur dari pelanggan beserta penyelesaian
  /// akuntansi yang jelas (potong kasbon, refund tunai, gabungan, atau tukar
  /// barang) serta mutasi `stock_movements` dan `financial_ledger`.
  Future<SalesReturnEntry> recordFieldReturn({
    required String customerId,
    required String productId,
    required int qty,
    required ReturnCondition condition,
    ReturnSettlementMode? settlementMode,
    String reason = '',
    bool deductCustomerDebt = true,
    String? clientRequestId,
  }) async {
    if (qty <= 0) {
      throw ArgumentError('Jumlah barang retur harus lebih dari 0.');
    }

    final db = await database;
    final config = await getRelayConfig();
    final now = DateTime.now();
    final requestKey = (clientRequestId?.trim().isNotEmpty ?? false)
        ? clientRequestId!.trim()
        : _uuid.v4();
    final resolvedMode = settlementMode ??
        (deductCustomerDebt
            ? ReturnSettlementMode.potongKasbon
            : ReturnSettlementMode.tukarBarang);

    return db.transaction((txn) async {
      final existingRows = await txn.query(
        'sales_returns',
        where: 'client_request_id = ?',
        whereArgs: [requestKey],
        limit: 1,
      );
      if (existingRows.isNotEmpty) {
        return SalesReturnEntry.fromMap(existingRows.first);
      }

      final customerRows = await txn.query(
        'sales_customers',
        where: 'id = ?',
        whereArgs: [customerId],
        limit: 1,
      );
      if (customerRows.isEmpty) {
        throw StateError('Pelanggan tidak ditemukan.');
      }
      final customer = SalesCustomer.fromMap(customerRows.first);
      final currentDebt = roundRupiah(customer.totalDebt);

      final loadRows = await txn.query(
        'sales_load_items',
        where: 'product_id = ?',
        whereArgs: [productId],
        limit: 1,
      );
      if (loadRows.isEmpty) {
        throw StateError('Produk retur tidak ditemukan di daftar barang.');
      }
      final loadItem = SalesLoadItem.fromMap(loadRows.first);

      final returnValue = roundRupiah(qty * loadItem.price);
      late final double creditAmount;
      late final double cashRefundAmount;

      switch (resolvedMode) {
        case ReturnSettlementMode.potongKasbon:
          if (currentDebt <= 0) {
            throw StateError(
              'Pelanggan tidak memiliki kasbon aktif. Pilih Refund Tunai atau Tukar Barang.',
            );
          }
          if (returnValue > currentDebt) {
            throw StateError(
              'Nilai retur (${returnValue.toStringAsFixed(0)}) melebihi sisa kasbon '
              '(${currentDebt.toStringAsFixed(0)}). Pilih "Potong Kasbon + Refund Sisa" '
              'atau "Refund Tunai".',
            );
          }
          creditAmount = returnValue;
          cashRefundAmount = 0;
        case ReturnSettlementMode.potongDanRefund:
          creditAmount = min(returnValue, currentDebt);
          cashRefundAmount = roundRupiah(returnValue - creditAmount);
        case ReturnSettlementMode.refundTunai:
          creditAmount = 0;
          cashRefundAmount = returnValue;
        case ReturnSettlementMode.tukarBarang:
          creditAmount = 0;
          cashRefundAmount = 0;
      }

      final returnId = _uuid.v4();
      final returnNumber = _generateDocNumber('RTR', now);

      if (condition == ReturnCondition.layakJual) {
        final nextGood = loadItem.returnedGoodQty + qty;
        await txn.update(
          'sales_load_items',
          {
            'returned_good_qty': nextGood,
            'updated_at': now.toIso8601String(),
          },
          where: 'product_id = ?',
          whereArgs: [loadItem.productId],
        );
        await txn.insert('stock_movements', {
          'product_id': loadItem.productId,
          'product_name': loadItem.productName,
          'bucket': 'return_good',
          'movement_type': 'return_in_good',
          'qty_delta': qty,
          'balance_after': nextGood,
          'ref_type': 'field_return',
          'ref_id': returnId,
          'ref_number': returnNumber,
          'note': 'Retur layak jual dari ${customer.name}',
          'created_at': now.toIso8601String(),
        });
      } else {
        final nextDamaged = loadItem.returnedDamagedQty + qty;
        await txn.update(
          'sales_load_items',
          {
            'returned_damaged_qty': nextDamaged,
            'updated_at': now.toIso8601String(),
          },
          where: 'product_id = ?',
          whereArgs: [loadItem.productId],
        );
        await txn.insert('stock_movements', {
          'product_id': loadItem.productId,
          'product_name': loadItem.productName,
          'bucket': 'return_damaged',
          'movement_type': 'return_in_damaged',
          'qty_delta': qty,
          'balance_after': nextDamaged,
          'ref_type': 'field_return',
          'ref_id': returnId,
          'ref_number': returnNumber,
          'note': 'Retur rusak dari ${customer.name}',
          'created_at': now.toIso8601String(),
        });
      }

      if (creditAmount > 0) {
        final nextDebt = roundRupiah(max(0.0, currentDebt - creditAmount));
        await txn.update(
          'sales_customers',
          {
            'total_debt': nextDebt,
            'updated_at': now.toIso8601String(),
            'synced': 0,
          },
          where: 'id = ?',
          whereArgs: [customer.id],
        );
        await txn.insert('debt_ledger', {
          'customer_id': customer.id,
          'customer_name': customer.name,
          'entry_type': 'return_credit',
          'delta_amount': -creditAmount,
          'balance_after': nextDebt,
          'ref_type': 'field_return',
          'ref_id': returnId,
          'ref_number': returnNumber,
          'note': 'Potong kasbon dari retur ${loadItem.productName}',
          'created_at': now.toIso8601String(),
        });
      }

      if (creditAmount > 0 || cashRefundAmount > 0) {
        await txn.insert('financial_ledger', {
          'entry_type': 'field_return',
          'payment_channel':
              cashRefundAmount > 0 ? 'Tunai' : 'Potong Kasbon',
          'cash_delta': -cashRefundAmount,
          'transfer_delta': 0.0,
          'debt_delta': -creditAmount,
          'gross_amount': returnValue,
          'customer_id': customer.id,
          'customer_name': customer.name,
          'ref_type': 'field_return',
          'ref_id': returnId,
          'ref_number': returnNumber,
          'note': '${resolvedMode.label}: ${reason.trim()}',
          'created_at': now.toIso8601String(),
        });
      }

      final entry = SalesReturnEntry(
        id: returnId,
        clientRequestId: requestKey,
        returnNumber: returnNumber,
        customerId: customer.id,
        customerName: customer.name,
        productId: loadItem.productId,
        productName: loadItem.productName,
        qty: qty,
        unitPrice: loadItem.price,
        creditAmount: creditAmount,
        cashRefundAmount: cashRefundAmount,
        settlementMode: resolvedMode,
        condition: condition,
        reason: reason.trim(),
        returnedAt: now,
        synced: false,
      );

      await txn.insert('sales_returns', {
        'id': entry.id,
        'client_request_id': requestKey,
        'return_number': entry.returnNumber,
        'customer_id': entry.customerId,
        'customer_name': entry.customerName,
        'product_id': entry.productId,
        'product_name': entry.productName,
        'qty': entry.qty,
        'unit_price': entry.unitPrice,
        'credit_amount': entry.creditAmount,
        'cash_refund_amount': entry.cashRefundAmount,
        'settlement_mode': entry.settlementMode.code,
        'condition': entry.condition.code,
        'reason': entry.reason,
        'returned_at': entry.returnedAt.toIso8601String(),
        'synced': 0,
      });

      await _enqueueOutboxTxn(
        txn: txn,
        config: config,
        eventType: 'field_return',
        payload: {
          'returnId': entry.id,
          'clientRequestId': requestKey,
          'returnNumber': entry.returnNumber,
          'customerId': customer.id,
          'customerName': customer.name,
          'productId': loadItem.productId,
          'productName': loadItem.productName,
          'qty': qty,
          'unitPrice': loadItem.price,
          'totalReturnValue': returnValue,
          'creditAmount': creditAmount,
          'cashRefundAmount': cashRefundAmount,
          'settlementMode': resolvedMode.code,
          'condition': condition.code,
          'reason': entry.reason,
          'returnedAt': now.toIso8601String(),
        },
        createdAt: now,
      );

      return entry;
    });
  }

  /// Menandai batch event outbox yang sudah diterima Cloudflare Worker + D1
  /// sekaligus memperbarui status `synced` pada tabel entitas terkait.
  Future<void> markOutboxEventsSent(List<String> eventIds) async {
    if (eventIds.isEmpty) return;
    final db = await database;
    final now = DateTime.now().toIso8601String();
    final placeholders = List.filled(eventIds.length, '?').join(', ');

    await db.transaction((txn) async {
      final rows = await txn.query(
        'sync_outbox',
        columns: ['event_type', 'payload_json'],
        where: 'event_id IN ($placeholders)',
        whereArgs: eventIds,
      );

      for (final row in rows) {
        final type = row['event_type'] as String;
        final payload =
            jsonDecode(row['payload_json'] as String) as Map<String, dynamic>;
        await _markSourceRecordSyncedTxn(txn, type, payload);
      }

      await txn.rawUpdate(
        '''
        UPDATE sync_outbox
        SET status = 'sent', sent_at = ?, last_error = NULL
        WHERE event_id IN ($placeholders)
        ''',
        [now, ...eventIds],
      );
    });
  }

  Future<void> _markSourceRecordSyncedTxn(
    Transaction txn,
    String eventType,
    Map<String, dynamic> payload,
  ) async {
    switch (eventType) {
      case 'customer_upsert':
        final id = payload['id']?.toString();
        if (id != null && id.isNotEmpty) {
          await txn.update(
            'sales_customers',
            {'synced': 1},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      case 'sale_visit':
        final id = payload['transactionId']?.toString();
        if (id != null && id.isNotEmpty) {
          await txn.update(
            'sales_transactions',
            {'synced': 1},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      case 'debt_collection':
        final id = payload['collectionId']?.toString();
        if (id != null && id.isNotEmpty) {
          await txn.update(
            'sales_debt_collections',
            {'synced': 1},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      case 'field_return':
        final id = payload['returnId']?.toString();
        if (id != null && id.isNotEmpty) {
          await txn.update(
            'sales_returns',
            {'synced': 1},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
    }
  }

  /// Mencatat kegagalan sementara pada outbox tanpa menghapus data transaksi
  /// maupun menurunkan status event yang sudah `'sent'`.
  Future<void> markOutboxBatchFailed(
    List<String> eventIds,
    String errorMessage,
  ) async {
    if (eventIds.isEmpty) return;
    final db = await database;
    final placeholders = List.filled(eventIds.length, '?').join(', ');
    await db.rawUpdate(
      '''
      UPDATE sync_outbox
      SET status = 'failed', retry_count = retry_count + 1, last_error = ?
      WHERE event_id IN ($placeholders) AND status != 'sent'
      ''',
      [errorMessage, ...eventIds],
    );
  }

  /// Menerapkan snapshot muatan barang & daftar pelanggan dari Admin Relay
  /// dengan perlindungan ketat terhadap transaksi offline:
  /// 1. Tidak pernah menimpa `sales_load_items` saat masih ada outbox lokal
  ///    yang belum terkirim (`pending`/`failed`), atau saat `snapshotVersion`
  ///    tidak meningkat.
  /// 2. Tidak pernah menurunkan/mengembalikan saldo piutang pelanggan jika ada
  ///    mutasi lokal yang belum di-ack oleh Admin.
  /// 3. Selalu mencatat penyesuaian ke `stock_movements` & `debt_ledger` agar
  ///    audit saldo buku tetap 100% cocok.
  Future<void> applySnapshot({
    required List<SalesLoadItem> loadItems,
    required List<SalesCustomer> customers,
    required int snapshotVersion,
    List<String>? ackedEventIds,
    bool forceOverwriteLoad = false,
  }) async {
    final db = await database;
    final currentConfig = await getRelayConfig();
    final now = DateTime.now();

    await db.transaction((txn) async {
      if (ackedEventIds != null && ackedEventIds.isNotEmpty) {
        final placeholders =
            List.filled(ackedEventIds.length, '?').join(', ');
        await txn.rawUpdate(
          '''
          UPDATE sync_outbox
          SET acked_by_admin = 1
          WHERE event_id IN ($placeholders)
          ''',
          ackedEventIds,
        );
      }

      final unsentOutboxRows = await txn.rawQuery(
        "SELECT COUNT(*) AS cnt FROM sync_outbox WHERE status != 'sent'",
      );
      final hasUnsentOutbox =
          ((unsentOutboxRows.first['cnt'] as num?)?.toInt() ?? 0) > 0;

      var hasUnackedStockMutation = hasUnsentOutbox;
      if (!hasUnackedStockMutation && ackedEventIds != null) {
        final unackedStockRows = await txn.rawQuery(
          "SELECT COUNT(*) AS cnt FROM sync_outbox WHERE acked_by_admin = 0 AND event_type IN ('sale_visit', 'field_return')",
        );
        hasUnackedStockMutation =
            ((unackedStockRows.first['cnt'] as num?)?.toInt() ?? 0) > 0;
      }

      final isNewerVersion = snapshotVersion > currentConfig.snapshotVersion;
      final shouldApplyLoad =
          !hasUnackedStockMutation && (forceOverwriteLoad || isNewerVersion);

      if (shouldApplyLoad) {
        for (final item in loadItems) {
          final prevRows = await txn.query(
            'sales_load_items',
            where: 'product_id = ?',
            whereArgs: [item.productId],
            limit: 1,
          );
          final prevRemaining = prevRows.isNotEmpty
              ? (prevRows.first['remaining_qty'] as num).toInt()
              : 0;
          final prevGood = prevRows.isNotEmpty
              ? (prevRows.first['returned_good_qty'] as num).toInt()
              : 0;
          final prevDamaged = prevRows.isNotEmpty
              ? (prevRows.first['returned_damaged_qty'] as num).toInt()
              : 0;

          await txn.insert(
            'sales_load_items',
            item.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );

          final canvasDelta = item.remainingQty - prevRemaining;
          if (canvasDelta != 0) {
            await txn.insert('stock_movements', {
              'product_id': item.productId,
              'product_name': item.productName,
              'bucket': 'canvas',
              'movement_type': 'snapshot_load',
              'qty_delta': canvasDelta,
              'balance_after': item.remainingQty,
              'ref_type': 'snapshot',
              'ref_id': 'v$snapshotVersion',
              'ref_number': 'LOAD-V$snapshotVersion',
              'note': 'Pembaruan muatan dari snapshot Admin v$snapshotVersion',
              'created_at': now.toIso8601String(),
            });
          }
          if (prevGood != 0) {
            await txn.insert('stock_movements', {
              'product_id': item.productId,
              'product_name': item.productName,
              'bucket': 'return_good',
              'movement_type': 'snapshot_settle',
              'qty_delta': -prevGood,
              'balance_after': 0,
              'ref_type': 'snapshot',
              'ref_id': 'v$snapshotVersion',
              'ref_number': 'LOAD-V$snapshotVersion',
              'note': 'Setoran retur layak jual selesai pada snapshot v$snapshotVersion',
              'created_at': now.toIso8601String(),
            });
          }
          if (prevDamaged != 0) {
            await txn.insert('stock_movements', {
              'product_id': item.productId,
              'product_name': item.productName,
              'bucket': 'return_damaged',
              'movement_type': 'snapshot_settle',
              'qty_delta': -prevDamaged,
              'balance_after': 0,
              'ref_type': 'snapshot',
              'ref_id': 'v$snapshotVersion',
              'ref_number': 'LOAD-V$snapshotVersion',
              'note': 'Setoran retur rusak selesai pada snapshot v$snapshotVersion',
              'created_at': now.toIso8601String(),
            });
          }
        }
      }

      if (isNewerVersion) {
        final unackedCustomerIds = <String>{};
        if (ackedEventIds != null) {
          final unackedRows = await txn.query(
            'sync_outbox',
            columns: ['event_type', 'payload_json'],
            where: 'acked_by_admin = 0',
          );
          for (final row in unackedRows) {
            final payload =
                jsonDecode(row['payload_json'] as String)
                    as Map<String, dynamic>;
            final cid =
                (payload['customerId'] ?? payload['id'])?.toString() ?? '';
            if (cid.isNotEmpty) {
              unackedCustomerIds.add(cid);
            }
          }
        }

        for (final customer in customers) {
          final existingRows = await txn.query(
            'sales_customers',
            where: 'id = ?',
            whereArgs: [customer.id],
            limit: 1,
          );
          final hasUnsyncedLocalEdit =
              existingRows.isNotEmpty &&
              ((existingRows.first['synced'] as num?)?.toInt() ?? 0) == 0;
          if (hasUnsyncedLocalEdit ||
              unackedCustomerIds.contains(customer.id)) {
            continue;
          }

          final prevDebt = existingRows.isNotEmpty
              ? roundRupiah(
                  (existingRows.first['total_debt'] as num).toDouble(),
                )
              : 0.0;
          final nextDebt = roundRupiah(customer.totalDebt);
          final debtDiff = roundRupiah(nextDebt - prevDebt);

          await txn.insert(
            'sales_customers',
            customer.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );

          if (debtDiff != 0) {
            await txn.insert('debt_ledger', {
              'customer_id': customer.id,
              'customer_name': customer.name,
              'entry_type': existingRows.isEmpty
                  ? 'opening_snapshot'
                  : 'snapshot_reconciled',
              'delta_amount': debtDiff,
              'balance_after': nextDebt,
              'ref_type': 'snapshot',
              'ref_id': 'v$snapshotVersion',
              'ref_number': 'SNAP-V$snapshotVersion',
              'note': 'Sinkron saldo piutang snapshot v$snapshotVersion',
              'created_at': now.toIso8601String(),
            });
          }
        }
      }

      final nextVersion = isNewerVersion
          ? snapshotVersion
          : currentConfig.snapshotVersion;
      await txn.insert(
        'relay_settings',
        {'key': 'snapshot_version', 'value': nextVersion.toString()},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert(
        'relay_settings',
        {'key': 'last_synced_at', 'value': now.toIso8601String()},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  /// Mengisi contoh data rute kanvas agar pengguna baru atau mode demo bisa
  /// langsung menguji seluruh alur lapangan secara offline lengkap dengan
  /// saldo awal `stock_movements` dan `debt_ledger`.
  Future<void> seedDemoWorkspaceIfEmpty() async {
    final db = await database;
    final existingLoads = await db.query('sales_load_items', limit: 1);
    if (existingLoads.isNotEmpty) return;

    final now = DateTime.now();
    final demoLoad = [
      SalesLoadItem(
        productId: 'PRD-BERAS-5KG',
        sku: 'BRS-005',
        productName: 'Beras Pandan Wangi 5kg',
        unit: 'sak',
        price: 72000,
        loadedQty: 20,
        remainingQty: 20,
        updatedAt: now,
      ),
      SalesLoadItem(
        productId: 'PRD-MINYAK-2L',
        sku: 'MYK-002',
        productName: 'Minyak Goreng 2L',
        unit: 'pouch',
        price: 36000,
        loadedQty: 30,
        remainingQty: 30,
        updatedAt: now,
      ),
      SalesLoadItem(
        productId: 'PRD-GULA-1KG',
        sku: 'GUL-001',
        productName: 'Gula Pasir Premium 1kg',
        unit: 'pcs',
        price: 17500,
        loadedQty: 40,
        remainingQty: 40,
        updatedAt: now,
      ),
      SalesLoadItem(
        productId: 'PRD-KOPI-RENCENG',
        sku: 'KPI-010',
        productName: 'Kopi Tubruk 1 Renceng',
        unit: 'rcg',
        price: 14000,
        loadedQty: 50,
        remainingQty: 50,
        updatedAt: now,
      ),
    ];

    final demoCustomers = [
      SalesCustomer(
        id: 'CUST-BERKAH',
        name: 'Warung Sumber Berkah',
        phone: '081234567801',
        address: 'Jl. Pasar Baru No. 14',
        latitude: -6.914744,
        longitude: 107.609810,
        locationNotes: 'Sebelah toko bangunan cat biru',
        totalDebt: 350000,
        createdAt: now,
        updatedAt: now,
        synced: true,
      ),
      SalesCustomer(
        id: 'CUST-MAJU',
        name: 'Toko Maju Jaya',
        phone: '081234567802',
        address: 'Jl. Raya Cempaka Blok B3',
        latitude: -6.921857,
        longitude: 107.619122,
        locationNotes: 'Gerbang hijau dekat pertigaan',
        totalDebt: 180000,
        createdAt: now,
        updatedAt: now,
        synced: true,
      ),
      SalesCustomer(
        id: 'CUST-HARAPAN',
        name: 'Kios Harapan Ibu',
        phone: '081234567803',
        address: 'Komplek Griya Asri Ruko 2',
        totalDebt: 0,
        createdAt: now,
        updatedAt: now,
        synced: true,
      ),
    ];

    await db.transaction((txn) async {
      for (final item in demoLoad) {
        await txn.insert(
          'sales_load_items',
          item.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await txn.insert('stock_movements', {
          'product_id': item.productId,
          'product_name': item.productName,
          'bucket': 'canvas',
          'movement_type': 'snapshot_load',
          'qty_delta': item.loadedQty,
          'balance_after': item.remainingQty,
          'ref_type': 'seed',
          'ref_id': 'DEMO-LOAD',
          'ref_number': 'LOAD-AWAL',
          'note': 'Muatan awal kanvas lapangan',
          'created_at': now.toIso8601String(),
        });
      }
      for (final customer in demoCustomers) {
        await txn.insert(
          'sales_customers',
          customer.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        if (customer.totalDebt > 0) {
          await txn.insert('debt_ledger', {
            'customer_id': customer.id,
            'customer_name': customer.name,
            'entry_type': 'opening_snapshot',
            'delta_amount': customer.totalDebt,
            'balance_after': customer.totalDebt,
            'ref_type': 'seed',
            'ref_id': 'DEMO-DEBT',
            'ref_number': 'SALDO-AWAL',
            'note': 'Piutang awal pelanggan',
            'created_at': now.toIso8601String(),
          });
        }
      }
    });
  }

  Future<SalesVisitTransaction?> _findExistingSaleByRequestId(
    Transaction txn,
    String requestId,
  ) async {
    final rows = await txn.query(
      'sales_transactions',
      where: 'client_request_id = ?',
      whereArgs: [requestId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final txRow = rows.first;
    final itemRows = await txn.query(
      'sales_transaction_items',
      where: 'transaction_id = ?',
      whereArgs: [txRow['id']],
      orderBy: 'id ASC',
    );
    return SalesVisitTransaction.fromMap(
      txRow,
      items: itemRows.map(SalesVisitItem.fromMap).toList(),
    );
  }

  Future<void> _enqueueOutboxTxn({
    required Transaction txn,
    required RelayConfig config,
    required String eventType,
    required Map<String, dynamic> payload,
    required DateTime createdAt,
  }) async {
    await txn.insert('sync_outbox', {
      'event_id': _uuid.v4(),
      'store_id': config.storeId,
      'device_id': config.deviceId,
      'salesperson_name': config.salespersonName,
      'event_type': eventType,
      'payload_json': jsonEncode(payload),
      'status': 'pending',
      'acked_by_admin': 0,
      'retry_count': 0,
      'created_at': createdAt.toIso8601String(),
    });
  }

  String _generateDocNumber(String prefix, DateTime now) {
    final stamp =
        '${now.year % 100}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    final randSuffix = (1000 + Random().nextInt(9000)).toString();
    return '$prefix-$stamp-$randSuffix';
  }
}
