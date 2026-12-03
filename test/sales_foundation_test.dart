import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saleskasirtoko/database/sales_local_db.dart';
import 'package:saleskasirtoko/models/sales_models.dart';
import 'package:saleskasirtoko/services/relay_sync_service.dart';
import 'package:saleskasirtoko/utils/app_info.dart';
import 'package:saleskasirtoko/utils/date_format.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeRelayTransport implements RelayHttpTransport {
  final List<Map<String, dynamic>> postedBatches = [];
  Map<String, dynamic>? snapshotPayload;
  List<String>? ackedEventIds;
  int snapshotVersion = 3;
  int failPostRemaining = 0;
  Duration postDelay = Duration.zero;

  @override
  Future<RelayHttpResponse> get(
    Uri uri, {
    Map<String, String> headers = const {},
  }) async {
    if (snapshotPayload == null) {
      return const RelayHttpResponse(
        statusCode: 404,
        body: '{"ok":false,"error":"Snapshot belum tersedia"}',
      );
    }
    return RelayHttpResponse(
      statusCode: 200,
      body: jsonEncode({
        'ok': true,
        'snapshotVersion': snapshotVersion,
        if (ackedEventIds != null) 'ackedEventIds': ackedEventIds,
        'snapshot': snapshotPayload,
      }),
    );
  }

  @override
  Future<RelayHttpResponse> postJson(
    Uri uri,
    Map<String, dynamic> body, {
    Map<String, String> headers = const {},
  }) async {
    if (postDelay > Duration.zero) {
      await Future<void>.delayed(postDelay);
    }
    if (failPostRemaining > 0) {
      failPostRemaining -= 1;
      return const RelayHttpResponse(
        statusCode: 503,
        body: '{"ok":false,"error":"Relay sedang sibuk"}',
      );
    }
    postedBatches.add(body);
    final events = (body['events'] as List)
        .map((e) => (e as Map<String, dynamic>)['eventId'].toString())
        .toList();
    return RelayHttpResponse(
      statusCode: 200,
      body: jsonEncode({'ok': true, 'acceptedEventIds': events}),
    );
  }
}

void main() {
  sqfliteFfiInit();
  final db = SalesLocalDb.instance;

  setUpAll(() async {
    await DateHelper.ensureInitialized();
  });

  setUp(() async {
    await db.openTestDatabase(factory: databaseFactoryFfi);
    await db.seedDemoWorkspaceIfEmpty();
  });

  tearDown(() async {
    await db.closeDatabase();
  });

  test('AppInfo version & Play Store developer info match pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final versionLine = pubspec
        .split('\n')
        .firstWhere((line) => line.trim().startsWith('version:'));
    final pubspecVersion = versionLine.split(':').last.trim();

    expect(AppInfo.fullVersion, equals(pubspecVersion));
    expect(AppInfo.developerName, equals('Ansor.studio'));
    expect(AppInfo.whatsappDisplay, equals('081775700114'));
    expect(AppInfo.applicationId, equals('com.kasirtoko.app.saleskasirtoko'));
    expect(AppInfo.buildPlainTextPrivacyPolicy(), contains('Ansor.studio'));
    expect(AppInfo.buildPlainTextPrivacyPolicy(), contains('081775700114'));
  });

  test('Save customer with GPS coordinates builds Google Maps URI & blocks duplicate phone', () async {
    final customer = await db.saveCustomerWithLocation(
      name: 'Warung Baru Pinggir Jalan',
      phone: '081900001111',
      address: 'Jl. Merdeka No. 99',
      latitude: -6.917464,
      longitude: 107.619123,
      locationNotes: 'Seberang SPBU',
    );

    expect(customer.hasCoordinates, isTrue);
    expect(
      customer.googleMapsPinUri.toString(),
      equals('https://www.google.com/maps/search/?api=1&query=-6.917464%2C107.619123'),
    );
    expect(await db.getPendingOutboxCount(), equals(1));

    expect(
      () => db.saveCustomerWithLocation(
        name: 'Duplikat Nomor Beda Format',
        phone: '+62 819-0000-1111',
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('Stock movements & sale/return ledgers stay 100% balanced', () async {
    final partialTx = await db.createSaleTransaction(
      customerId: 'CUST-HARAPAN',
      lines: const [SaleCartLineInput(productId: 'PRD-BERAS-5KG', qty: 2)],
      paidAmount: 50000,
      paymentChannel: PaymentChannel.tunai,
      notes: 'Titip DP tunai',
    );

    expect(partialTx.paymentMode, equals(SalePaymentMode.partial));
    expect(partialTx.totalAmount, equals(144000));
    expect(partialTx.paidAmount, equals(50000));
    expect(partialTx.debtAdded, equals(94000));

    final transferCashTx = await db.createSaleTransaction(
      customerId: 'CUST-HARAPAN',
      lines: const [SaleCartLineInput(productId: 'PRD-MINYAK-2L', qty: 1)],
      paidAmount: 36000,
      paymentChannel: PaymentChannel.transfer,
      notes: 'Lunas via transfer',
    );
    expect(transferCashTx.paymentMode, equals(SalePaymentMode.cash));
    expect(transferCashTx.paymentChannel, equals(PaymentChannel.transfer));

    final beras = (await db.getLoadItems()).firstWhere(
      (i) => i.productId == 'PRD-BERAS-5KG',
    );
    expect(beras.remainingQty, equals(18));
    expect(beras.soldQty, equals(2));

    expect(
      () => db.createSaleTransaction(
        customerId: 'CUST-HARAPAN',
        lines: const [SaleCartLineInput(productId: 'PRD-BERAS-5KG', qty: 99)],
        paidAmount: 0,
      ),
      throwsA(isA<StateError>()),
    );

    final audit = await db.auditStockAccountability();
    expect(audit.isBalanced, isTrue, reason: audit.discrepancies.join('\n'));
    final movements = await db.getStockMovements();
    expect(movements.length, greaterThanOrEqualTo(6));
  });

  test('Cash, transfer, AR debt ledger & return settlements book accurately', () async {
    // CUST-MAJU start debt: 180.000
    // 1. Tagih Tunai Rp 80.000 -> sisa 100.000
    await db.recordDebtCollection(
      customerId: 'CUST-MAJU',
      amountPaid: 80000,
      paymentMethod: 'Tunai',
    );
    // 2. Tagih Transfer Rp 80.000 -> sisa 20.000
    await db.recordDebtCollection(
      customerId: 'CUST-MAJU',
      amountPaid: 80000,
      paymentMethod: 'Transfer',
    );

    var maju = (await db.getCustomers()).firstWhere((c) => c.id == 'CUST-MAJU');
    expect(maju.totalDebt, equals(20000));

    // Guard overpayment
    expect(
      () => db.recordDebtCollection(
        customerId: 'CUST-MAJU',
        amountPaid: 50000,
      ),
      throwsA(isA<StateError>()),
    );

    // Guard potongKasbon when return value (36.000) > debt (20.000)
    expect(
      () => db.recordFieldReturn(
        customerId: 'CUST-MAJU',
        productId: 'PRD-MINYAK-2L',
        qty: 1,
        condition: ReturnCondition.rusak,
        settlementMode: ReturnSettlementMode.potongKasbon,
      ),
      throwsA(isA<StateError>()),
    );

    // 3. potongDanRefund: return Rp 36.000 clears Rp 20.000 debt + refunds Rp 16.000 cash
    final splitReturn = await db.recordFieldReturn(
      customerId: 'CUST-MAJU',
      productId: 'PRD-MINYAK-2L',
      qty: 1,
      condition: ReturnCondition.rusak,
      settlementMode: ReturnSettlementMode.potongDanRefund,
      reason: 'Kemasan bocor',
    );
    expect(splitReturn.creditAmount, equals(20000));
    expect(splitReturn.cashRefundAmount, equals(16000));

    maju = (await db.getCustomers()).firstWhere((c) => c.id == 'CUST-MAJU');
    expect(maju.totalDebt, equals(0));

    // 4. Tambah transaksi tunai Rp 17.500 (Gula 1pcs)
    await db.createSaleTransaction(
      customerId: 'CUST-HARAPAN',
      lines: const [SaleCartLineInput(productId: 'PRD-GULA-1KG', qty: 1)],
      paidAmount: 17500,
      paymentChannel: PaymentChannel.tunai,
    );

    final summary = await db.getDailyBookkeepingSummary();
    expect(summary.salesCashIn, equals(17500));
    expect(summary.collectionCashIn, equals(80000));
    expect(summary.collectionTransferIn, equals(80000));
    expect(summary.returnDebtCredit, equals(20000));
    expect(summary.returnCashRefund, equals(16000));
    // Tunai Wajib Setor = 17.500 + 80.000 - 16.000 = 81.500
    expect(summary.netCashToDeposit, equals(81500));
    expect(summary.totalTransferIn, equals(80000));

    final audit = await db.auditStockAccountability();
    expect(audit.isBalanced, isTrue, reason: audit.discrepancies.join('\n'));
  });

  test('Duplicate clientRequestId prevents double stock/debt/outbox recording', () async {
    const reqKey = 'submit-sale-once-001';
    final first = await db.createSaleTransaction(
      customerId: 'CUST-HARAPAN',
      lines: const [SaleCartLineInput(productId: 'PRD-BERAS-5KG', qty: 3)],
      paidAmount: 100000,
      clientRequestId: reqKey,
    );
    final second = await db.createSaleTransaction(
      customerId: 'CUST-HARAPAN',
      lines: const [SaleCartLineInput(productId: 'PRD-BERAS-5KG', qty: 3)],
      paidAmount: 100000,
      clientRequestId: reqKey,
    );

    expect(second.id, equals(first.id));
    expect(second.invoiceNumber, equals(first.invoiceNumber));
    expect((await db.getTransactions()).length, equals(1));
    expect(await db.getPendingOutboxCount(), equals(1));

    final beras = (await db.getLoadItems()).firstWhere(
      (i) => i.productId == 'PRD-BERAS-5KG',
    );
    expect(beras.remainingQty, equals(17));

    // Sama untuk tagih kasbon & retur
    const colKey = 'collect-once-001';
    final c1 = await db.recordDebtCollection(
      customerId: 'CUST-MAJU',
      amountPaid: 50000,
      clientRequestId: colKey,
    );
    final c2 = await db.recordDebtCollection(
      customerId: 'CUST-MAJU',
      amountPaid: 50000,
      clientRequestId: colKey,
    );
    expect(c2.id, equals(c1.id));
    expect((await db.getCustomers()).firstWhere((c) => c.id == 'CUST-MAJU').totalDebt, equals(130000));

    const retKey = 'return-once-001';
    final r1 = await db.recordFieldReturn(
      customerId: 'CUST-MAJU',
      productId: 'PRD-GULA-1KG',
      qty: 2,
      condition: ReturnCondition.layakJual,
      settlementMode: ReturnSettlementMode.potongKasbon,
      clientRequestId: retKey,
    );
    final r2 = await db.recordFieldReturn(
      customerId: 'CUST-MAJU',
      productId: 'PRD-GULA-1KG',
      qty: 2,
      condition: ReturnCondition.layakJual,
      settlementMode: ReturnSettlementMode.potongKasbon,
      clientRequestId: retKey,
    );
    expect(r2.id, equals(r1.id));
    final gula = (await db.getLoadItems()).firstWhere(
      (i) => i.productId == 'PRD-GULA-1KG',
    );
    expect(gula.returnedGoodQty, equals(2));
  });

  test('RelaySyncService runs single-flight, retries transient failures, and guards unacked local debt/stock', () async {
    final transport = _FakeRelayTransport();
    final syncService = RelaySyncService(db: db, transport: transport);

    await db.saveRelayConfig(
      const RelayConfig(
        storeId: 'TOKO-TEST',
        storeName: 'Toko Uji Coba',
        salespersonName: 'Budi Sales',
        deviceId: 'hp-budi-01',
        relayUrl: 'https://relay.example.workers.dev',
        relayToken: 'secret-token-123',
      ),
    );

    final col = await db.recordDebtCollection(
      customerId: 'CUST-BERKAH',
      amountPaid: 50000,
    );
    expect(await db.getPendingOutboxCount(), equals(1));

    // Simulasi network gagal sekali -> outbox tidak hilang & retry_count naik
    transport.failPostRemaining = 1;
    await expectLater(syncService.syncNow(await db.getRelayConfig()), throwsStateError);
    final pendingAfterFail = await db.getPendingOutboxItems();
    expect(pendingAfterFail.length, equals(1));
    expect(pendingAfterFail.first.status, equals('failed'));
    expect(pendingAfterFail.first.retryCount, equals(1));

    // Snapshot v2 dari Admin yang belum ack transaksi col (ackedEventIds kosong!)
    transport.snapshotVersion = 2;
    transport.ackedEventIds = const [];
    transport.snapshotPayload = {
      'loadItems': [
        {
          'productId': 'PRD-BERAS-5KG',
          'sku': 'BRS-005',
          'productName': 'Beras Pandan Wangi 5kg',
          'unit': 'sak',
          'price': 72000,
          'loadedQty': 25,
          'remainingQty': 25,
        },
      ],
      'customers': [
        {
          'id': 'CUST-BERKAH',
          'name': 'Warung Sumber Berkah',
          'phone': '081234567801',
          'totalDebt': 350000, // Stale snapshot debt sebelum pelunasan 50rb
        },
      ],
    };

    // Ketukan ganda paralel hanya memicu 1 sync cycle
    transport.postDelay = const Duration(milliseconds: 30);
    final cfg = await db.getRelayConfig();
    final results = await Future.wait([
      syncService.syncNow(cfg),
      syncService.syncNow(cfg),
    ]);

    expect(results[0].pushedCount, equals(1));
    expect(results[1].pushedCount, equals(1));
    expect(transport.postedBatches.length, equals(1));
    expect(await db.getPendingOutboxCount(), equals(0));

    // Karena ackedEventIds belum mencantumkan event pelunasan col,
    // saldo piutang CUST-BERKAH tetap 300.000 (tidak kembali ke 350.000!)
    final berkahAfterUnackedPull = (await db.getCustomers()).firstWhere(
      (c) => c.id == 'CUST-BERKAH',
    );
    expect(berkahAfterUnackedPull.totalDebt, equals(300000));

    // Sekarang Admin ack event tersebut dan terbitkan snapshot v3
    final sentEvents = (transport.postedBatches.first['events'] as List)
        .map((e) => (e as Map<String, dynamic>)['eventId'].toString())
        .toList();
    transport.ackedEventIds = sentEvents;
    transport.snapshotVersion = 3;
    transport.snapshotPayload = {
      'loadItems': [
        {
          'productId': 'PRD-BERAS-5KG',
          'sku': 'BRS-005',
          'productName': 'Beras Pandan Wangi 5kg',
          'unit': 'sak',
          'price': 72000,
          'loadedQty': 25,
          'remainingQty': 25,
        },
      ],
      'customers': [
        {
          'id': 'CUST-BERKAH',
          'name': 'Warung Sumber Berkah',
          'phone': '081234567801',
          'totalDebt': 300000,
        },
      ],
    };

    await syncService.syncNow(await db.getRelayConfig());
    final berasUpdated = (await db.getLoadItems()).firstWhere(
      (i) => i.productId == 'PRD-BERAS-5KG',
    );
    expect(berasUpdated.remainingQty, equals(25));
    expect((await db.auditStockAccountability()).isBalanced, isTrue);
    expect(col.amountPaid, equals(50000));
  });
}
