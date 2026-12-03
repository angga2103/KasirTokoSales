import 'package:flutter/foundation.dart';

import '../database/sales_local_db.dart';
import '../models/sales_models.dart';
import '../services/relay_sync_service.dart';

/// State utama aplikasi KasirToko Sales Lapangan dengan jaminan serialisasi
/// mutasi lokal, audit stok, pembukuan keuangan, dan sync single-flight.
class SalesProvider extends ChangeNotifier {
  final SalesLocalDb _db;
  final RelaySyncService _syncService;

  SalesProvider({
    SalesLocalDb? db,
    RelaySyncService? syncService,
  }) : _db = db ?? SalesLocalDb.instance,
       _syncService = syncService ?? RelaySyncService(db: db);

  bool _isLoading = false;
  bool _isSyncing = false;
  bool _isMutating = false;
  String? _lastError;

  RelayConfig _config = const RelayConfig();
  List<SalesLoadItem> _loadItems = const [];
  List<SalesCustomer> _customers = const [];
  List<SalesVisitTransaction> _transactions = const [];
  List<SalesDebtCollection> _collections = const [];
  List<SalesReturnEntry> _returns = const [];
  List<StockMovementEntry> _stockMovements = const [];
  List<FinancialLedgerEntry> _financialLedger = const [];
  StockAuditReport _stockAudit = const StockAuditReport(isBalanced: true);
  DailyBookkeepingSummary _bookkeeping = const DailyBookkeepingSummary();
  int _pendingOutboxCount = 0;
  Future<RelaySyncResult>? _activeSyncFuture;

  bool get isLoading => _isLoading;
  bool get isSyncing => _isSyncing;
  bool get isMutating => _isMutating;
  String? get lastError => _lastError;
  RelayConfig get config => _config;
  List<SalesLoadItem> get loadItems => _loadItems;
  List<SalesCustomer> get customers => _customers;
  List<SalesVisitTransaction> get transactions => _transactions;
  List<SalesDebtCollection> get collections => _collections;
  List<SalesReturnEntry> get returns => _returns;
  List<StockMovementEntry> get stockMovements => _stockMovements;
  List<FinancialLedgerEntry> get financialLedger => _financialLedger;
  StockAuditReport get stockAudit => _stockAudit;
  DailyBookkeepingSummary get bookkeeping => _bookkeeping;
  int get pendingOutboxCount => _pendingOutboxCount;

  double get totalCashCollectedToday => _bookkeeping.netCashToDeposit;

  double get totalTransferToday => _bookkeeping.totalTransferIn;

  double get totalNewDebtToday => _bookkeeping.newDebtAdded;

  double get totalCustomerDebt =>
      _customers.fold<double>(0, (sum, c) => roundRupiah(sum + c.totalDebt));

  int get totalRemainingUnits =>
      _loadItems.fold<int>(0, (sum, item) => sum + item.remainingQty);

  int get totalSoldUnits =>
      _loadItems.fold<int>(0, (sum, item) => sum + item.soldQty);

  int get totalReturnedGoodUnits =>
      _loadItems.fold<int>(0, (sum, item) => sum + item.returnedGoodQty);

  int get totalReturnedDamagedUnits =>
      _loadItems.fold<int>(0, (sum, item) => sum + item.returnedDamagedQty);

  Future<void> initialize({bool seedDemoIfEmpty = true}) async {
    _isLoading = true;
    _lastError = null;
    notifyListeners();
    try {
      if (seedDemoIfEmpty) {
        await _db.seedDemoWorkspaceIfEmpty();
      }
      await _loadAllFromDb();
    } catch (error) {
      _lastError = error.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> reload() async {
    await _loadAllFromDb();
    notifyListeners();
  }

  Future<void> updateRelayConfig(RelayConfig next) async {
    await _db.saveRelayConfig(next);
    await reload();
  }

  Future<SalesCustomer> saveCustomerWithLocation({
    String? customerId,
    required String name,
    String phone = '',
    String address = '',
    double? latitude,
    double? longitude,
    String locationNotes = '',
    double initialDebt = 0,
  }) {
    return _runMutation(() async {
      final created = await _db.saveCustomerWithLocation(
        customerId: customerId,
        name: name,
        phone: phone,
        address: address,
        latitude: latitude,
        longitude: longitude,
        locationNotes: locationNotes,
        initialDebt: initialDebt,
      );
      await reload();
      return created;
    });
  }

  Future<SalesVisitTransaction> createSaleTransaction({
    required String customerId,
    required List<SaleCartLineInput> lines,
    required double paidAmount,
    PaymentChannel paymentChannel = PaymentChannel.tunai,
    String notes = '',
    double? latitude,
    double? longitude,
    String? clientRequestId,
  }) {
    return _runMutation(() async {
      final tx = await _db.createSaleTransaction(
        customerId: customerId,
        lines: lines,
        paidAmount: paidAmount,
        paymentChannel: paymentChannel,
        notes: notes,
        latitude: latitude,
        longitude: longitude,
        clientRequestId: clientRequestId,
      );
      await reload();
      return tx;
    });
  }

  Future<SalesDebtCollection> recordDebtCollection({
    required String customerId,
    required double amountPaid,
    String paymentMethod = 'Tunai',
    String notes = '',
    String? clientRequestId,
  }) {
    return _runMutation(() async {
      final collection = await _db.recordDebtCollection(
        customerId: customerId,
        amountPaid: amountPaid,
        paymentMethod: paymentMethod,
        notes: notes,
        clientRequestId: clientRequestId,
      );
      await reload();
      return collection;
    });
  }

  Future<SalesReturnEntry> recordFieldReturn({
    required String customerId,
    required String productId,
    required int qty,
    required ReturnCondition condition,
    ReturnSettlementMode? settlementMode,
    String reason = '',
    bool deductCustomerDebt = true,
    String? clientRequestId,
  }) {
    return _runMutation(() async {
      final entry = await _db.recordFieldReturn(
        customerId: customerId,
        productId: productId,
        qty: qty,
        condition: condition,
        settlementMode: settlementMode,
        reason: reason,
        deductCustomerDebt: deductCustomerDebt,
        clientRequestId: clientRequestId,
      );
      await reload();
      return entry;
    });
  }

  Future<RelaySyncResult> syncNow() {
    final active = _activeSyncFuture;
    if (active != null) return active;

    final future = _executeSyncNow().whenComplete(() {
      _activeSyncFuture = null;
    });
    _activeSyncFuture = future;
    return future;
  }

  Future<RelaySyncResult> _executeSyncNow() async {
    _isSyncing = true;
    _lastError = null;
    notifyListeners();
    try {
      final latestConfig = await _db.getRelayConfig();
      final result = await _syncService.syncNow(latestConfig);
      await _loadAllFromDb();
      return result;
    } catch (error) {
      _lastError = error.toString();
      await _loadAllFromDb();
      rethrow;
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<T> _runMutation<T>(Future<T> Function() action) async {
    if (_isMutating) {
      throw StateError('Penyimpanan sebelumnya masih diproses, tunggu sebentar.');
    }
    _isMutating = true;
    try {
      return await action();
    } finally {
      _isMutating = false;
    }
  }

  Future<void> _loadAllFromDb() async {
    _config = await _db.getRelayConfig();
    _loadItems = await _db.getLoadItems();
    _customers = await _db.getCustomers();
    _transactions = await _db.getTransactions();
    _collections = await _db.getDebtCollections();
    _returns = await _db.getReturns();
    _stockMovements = await _db.getStockMovements();
    _financialLedger = await _db.getFinancialLedger();
    _stockAudit = await _db.auditStockAccountability();
    _bookkeeping = await _db.getDailyBookkeepingSummary();
    _pendingOutboxCount = await _db.getPendingOutboxCount();
  }
}
