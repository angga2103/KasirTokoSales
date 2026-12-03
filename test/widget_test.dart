import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saleskasirtoko/database/sales_local_db.dart';
import 'package:saleskasirtoko/main.dart';
import 'package:saleskasirtoko/providers/sales_provider.dart';
import 'package:saleskasirtoko/utils/app_info.dart';
import 'package:saleskasirtoko/utils/date_format.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final db = SalesLocalDb.instance;

  setUpAll(() async {
    await DateHelper.ensureInitialized();
  });

  Future<SalesProvider> prepareTestProvider(WidgetTester tester) async {
    late SalesProvider provider;
    await tester.runAsync(() async {
      await db.openTestDatabase(factory: databaseFactoryFfiNoIsolate);
      await db.seedDemoWorkspaceIfEmpty();
      provider = SalesProvider(db: db);
      await provider.initialize(seedDemoIfEmpty: false);
    });
    addTearDown(() async {
      await tester.runAsync(() => db.closeDatabase());
    });
    return provider;
  }

  Future<void> pumpResponsiveApp(
    WidgetTester tester, {
    required Size size,
    required double textScale,
    required SalesProvider provider,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
        ),
        child: KasirTokoSalesApp(
          providerOverride: provider,
          seedDemoIfEmpty: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Customers tab & Pelanggan Baru modal render cleanly at 320x640 @ 1.5x',
    (tester) async {
      final provider = await prepareTestProvider(tester);
      await pumpResponsiveApp(
        tester,
        size: const Size(320, 640),
        textScale: 1.5,
        provider: provider,
      );

      expect(find.text(AppInfo.appName), findsOneWidget);
      expect(find.text('Warung Sumber Berkah'), findsOneWidget);

      final addCustomerBtn = find.text('Pelanggan Baru + Maps');
      await tester.ensureVisible(addCustomerBtn);
      await tester.tap(addCustomerBtn);
      await tester.pumpAndSettle();
      expect(find.text('Pelanggan Baru + Pin Maps'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Deliveries tab & Kirim/Jual modal render cleanly at 320x640 @ 1.5x',
    (tester) async {
      final provider = await prepareTestProvider(tester);
      await pumpResponsiveApp(
        tester,
        size: const Size(320, 640),
        textScale: 1.5,
        provider: provider,
      );

      await tester.tap(find.text('Kirim'));
      await tester.pumpAndSettle();
      final newSaleBtn = find.text('Kirim / Jual Baru');
      await tester.ensureVisible(newSaleBtn);
      await tester.tap(newSaleBtn);
      await tester.pumpAndSettle();
      expect(find.text('Kirim / Penjualan Lapangan'), findsOneWidget);
      expect(find.text('Kanal Uang Masuk'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Tagih/Retur, Retur modal, Muatan Audit & AboutPrivacyScreen render cleanly at 320x640 @ 1.5x',
    (tester) async {
      final provider = await prepareTestProvider(tester);
      await pumpResponsiveApp(
        tester,
        size: const Size(320, 640),
        textScale: 1.5,
        provider: provider,
      );

      await tester.tap(find.text('Tagih/Retur'));
      await tester.pumpAndSettle();
      expect(find.text('Daftar Kasbon Aktif'), findsOneWidget);

      final collectBtn = find.text('Tagih Kasbon');
      await tester.ensureVisible(collectBtn);
      await tester.tap(collectBtn);
      await tester.pumpAndSettle();
      expect(find.text('Tagih Kasbon Pelanggan'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      final returnBtn = find.text('Ambil Retur');
      await tester.ensureVisible(returnBtn);
      await tester.tap(returnBtn);
      await tester.pumpAndSettle();
      expect(find.text('Ambil Retur dari Pelanggan'), findsOneWidget);
      expect(find.text('Penyelesaian Pembukuan Retur'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Muatan'));
      await tester.pumpAndSettle();
      expect(find.text('Tunai Wajib Setor'), findsOneWidget);

      final auditBtn = find.text('Kartu Stok & Jurnal');
      await tester.scrollUntilVisible(
        auditBtn,
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(auditBtn);
      await tester.pumpAndSettle();
      await tester.tap(auditBtn);
      await tester.pumpAndSettle();
      expect(find.text('Audit Kartu Stok & Jurnal Keuangan'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Rincian Muatan & Setoran Barang'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Rincian Muatan & Setoran Barang'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.info_outline));
      await tester.pumpAndSettle();
      expect(find.text(AppInfo.developerName), findsOneWidget);
      expect(
        find.text('WhatsApp Dukungan: ${AppInfo.whatsappDisplay}'),
        findsOneWidget,
      );
      expect(find.text('Versi ${AppInfo.fullVersion}'), findsOneWidget);
    },
  );

  testWidgets(
    'Home renders cleanly on standard Android phone viewport 360x740',
    (tester) async {
      final provider = await prepareTestProvider(tester);
      await pumpResponsiveApp(
        tester,
        size: const Size(360, 740),
        textScale: 1.0,
        provider: provider,
      );

      expect(find.text(AppInfo.appName), findsOneWidget);
      expect(find.text('Warung Sumber Berkah'), findsOneWidget);
      expect(find.text('Buka Maps'), findsWidgets);
    },
  );
}
