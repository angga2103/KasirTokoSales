import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/sales_models.dart';
import '../providers/sales_provider.dart';
import '../utils/app_info.dart';
import '../utils/app_theme.dart';
import '../utils/currency_format.dart';
import '../utils/date_format.dart';
import '../utils/external_launcher.dart';
import '../widgets/sales_modals.dart';
import 'about_privacy_screen.dart';

/// Beranda utama aplikasi KasirToko Sales Lapangan dengan 4 alur inti:
/// Pelanggan & Maps, Kirim / Jual, Tagih & Retur, dan Muatan & Setoran.
class HomeSalesScreen extends StatefulWidget {
  const HomeSalesScreen({super.key});

  @override
  State<HomeSalesScreen> createState() => _HomeSalesScreenState();
}

class _HomeSalesScreenState extends State<HomeSalesScreen> {
  int _selectedIndex = 0;
  String _customerQuery = '';

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<SalesProvider>();

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              AppInfo.appName,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            Text(
              '${provider.config.storeId} • ${provider.config.salespersonName}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w400,
                color: Colors.white70,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Pengaturan Relay & Perangkat',
            onPressed: () => showRelaySettingsModal(context, provider),
            icon: const Icon(Icons.cloud_sync_outlined),
          ),
          IconButton(
            tooltip: 'Info Aplikasi & Privasi',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const AboutPrivacyScreen(),
              ),
            ),
            icon: const Icon(Icons.info_outline),
          ),
        ],
      ),
      body: Column(
        children: [
          _SyncStatusBanner(
            provider: provider,
            onSyncPressed: () => _handleSyncNow(provider),
            onConfigurePressed: () => showRelaySettingsModal(context, provider),
          ),
          Expanded(
            child: provider.isLoading
                ? const Center(child: CircularProgressIndicator())
                : _buildActiveTab(provider),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) => setState(() => _selectedIndex = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.storefront_outlined),
            selectedIcon: Icon(Icons.storefront),
            label: 'Pelanggan',
          ),
          NavigationDestination(
            icon: Icon(Icons.local_shipping_outlined),
            selectedIcon: Icon(Icons.local_shipping),
            label: 'Kirim',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Tagih/Retur',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.inventory_2),
            label: 'Muatan',
          ),
        ],
      ),
    );
  }

  Widget _buildActiveTab(SalesProvider provider) {
    switch (_selectedIndex) {
      case 0:
        return _CustomersTab(
          provider: provider,
          query: _customerQuery,
          onQueryChanged: (q) => setState(() => _customerQuery = q),
        );
      case 1:
        return _DeliveriesTab(provider: provider);
      case 2:
        return _CollectionsReturnsTab(provider: provider);
      case 3:
      default:
        return _LoadReconciliationTab(provider: provider);
    }
  }

  Future<void> _handleSyncNow(SalesProvider provider) async {
    try {
      final result = await provider.syncNow();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.message)),
      );
    } catch (error) {
      if (!mounted) return;
      final message = error.toString().replaceFirst('Bad state: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          action: !provider.config.isRelayConfigured
              ? SnackBarAction(
                  label: 'Atur',
                  onPressed: () => showRelaySettingsModal(context, provider),
                )
              : null,
        ),
      );
    }
  }
}

class _SyncStatusBanner extends StatelessWidget {
  final SalesProvider provider;
  final VoidCallback onSyncPressed;
  final VoidCallback onConfigurePressed;

  const _SyncStatusBanner({
    required this.provider,
    required this.onSyncPressed,
    required this.onConfigurePressed,
  });

  @override
  Widget build(BuildContext context) {
    final pending = provider.pendingOutboxCount;
    final hasPending = pending > 0;
    final relayReady = provider.config.isRelayConfigured;

    final statusTitle = hasPending
        ? 'Antrean $pending belum terkirim'
        : 'Semua data lapangan tersinkron';

    final statusSubtitle = relayReady
        ? (provider.config.lastSyncedAt != null
              ? 'Terakhir sync ${DateHelper.formatDateTime(provider.config.lastSyncedAt!)}'
              : 'Relay siap (${provider.config.storeId})')
        : 'Mode Offline Aktif — Admin toko tidak wajib menyala';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: hasPending
            ? const Color(0xFFFEF3C7)
            : AppTheme.primaryLight.withValues(alpha: 0.55),
        border: const Border(
          bottom: BorderSide(color: AppTheme.border),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                hasPending ? Icons.cloud_upload_outlined : Icons.cloud_done_outlined,
                size: 18,
                color: hasPending ? AppTheme.warning : AppTheme.primaryDark,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      statusTitle,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: hasPending
                            ? AppTheme.warning
                            : AppTheme.primaryDark,
                      ),
                    ),
                    Text(
                      statusSubtitle,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilledButton.tonalIcon(
                onPressed: provider.isSyncing ? null : onSyncPressed,
                icon: provider.isSyncing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync, size: 16),
                label: Text(
                  provider.isSyncing ? 'Menyinkron...' : 'Sinkronkan',
                ),
              ),
              OutlinedButton.icon(
                onPressed: onConfigurePressed,
                icon: const Icon(Icons.tune, size: 16),
                label: Text(relayReady ? 'Relay' : 'Atur Relay'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CustomersTab extends StatelessWidget {
  final SalesProvider provider;
  final String query;
  final ValueChanged<String> onQueryChanged;

  const _CustomersTab({
    required this.provider,
    required this.query,
    required this.onQueryChanged,
  });

  @override
  Widget build(BuildContext context) {
    final normalizedQuery = query.trim().toLowerCase();
    final filtered = provider.customers.where((c) {
      if (normalizedQuery.isEmpty) return true;
      return c.name.toLowerCase().contains(normalizedQuery) ||
          c.phone.toLowerCase().contains(normalizedQuery) ||
          c.address.toLowerCase().contains(normalizedQuery);
    }).toList();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= AppBreakpoints.tabletWidth;
            final searchField = TextField(
              onChanged: onQueryChanged,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Cari pelanggan, HP, atau alamat',
              ),
            );
            final addButton = FilledButton.icon(
              onPressed: () => showCustomerFormModal(context, provider),
              icon: const Icon(Icons.person_add_alt_1, size: 18),
              label: const Text('Pelanggan Baru + Maps'),
            );

            if (wide) {
              return Row(
                children: [
                  Expanded(child: searchField),
                  const SizedBox(width: 10),
                  addButton,
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                searchField,
                const SizedBox(height: 8),
                addButton,
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        if (filtered.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Belum ada pelanggan yang cocok. Tambahkan pelanggan baru secara offline.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          ...filtered.map(
            (customer) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _CustomerCard(customer: customer, provider: provider),
            ),
          ),
      ],
    );
  }
}

class _CustomerCard extends StatelessWidget {
  final SalesCustomer customer;
  final SalesProvider provider;

  const _CustomerCard({
    required this.customer,
    required this.provider,
  });

  @override
  Widget build(BuildContext context) {
    final hasDebt = customer.totalDebt > 0;
    final mapsUri = customer.googleMapsLaunchUri;
    final waUri = customer.whatsappUri;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Text(
                  customer.name,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                _StatusChip(
                  label: hasDebt
                      ? 'Kasbon ${CurrencyHelper.formatCompact(customer.totalDebt)}'
                      : 'Lunas',
                  background: hasDebt
                      ? const Color(0xFFFEE2E2)
                      : const Color(0xFFDCFCE7),
                  foreground: hasDebt ? AppTheme.danger : AppTheme.success,
                ),
              ],
            ),
            if (customer.phone.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                customer.phone,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
            if (customer.address.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                customer.address,
                style: const TextStyle(fontSize: 13, color: AppTheme.textPrimary),
              ),
            ],
            if (customer.locationNotes.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                'Patokan: ${customer.locationNotes}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _StatusChip(
                  label: customer.hasCoordinates
                      ? 'Pin GPS: ${customer.latitude!.toStringAsFixed(4)}, ${customer.longitude!.toStringAsFixed(4)}'
                      : 'Belum ada pin GPS',
                  background: customer.hasCoordinates
                      ? AppTheme.primaryLight
                      : const Color(0xFFF1F5F9),
                  foreground: customer.hasCoordinates
                      ? AppTheme.primaryDark
                      : AppTheme.textSecondary,
                ),
                if (!customer.synced)
                  const _StatusChip(
                    label: 'Antrean Sync',
                    background: Color(0xFFFEF3C7),
                    foreground: AppTheme.warning,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (mapsUri != null)
                  OutlinedButton.icon(
                    onPressed: () => launchExternalUri(
                      context,
                      mapsUri,
                      failureMessage: 'Tidak dapat membuka Google Maps.',
                    ),
                    icon: const Icon(Icons.map_outlined, size: 17),
                    label: const Text('Buka Maps'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => showCustomerFormModal(
                    context,
                    provider,
                    existing: customer,
                  ),
                  icon: const Icon(Icons.edit_location_alt_outlined, size: 17),
                  label: const Text('Edit Pin'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => showSaleVisitModal(
                    context,
                    provider,
                    preselectedCustomer: customer,
                  ),
                  icon: const Icon(Icons.local_shipping_outlined, size: 17),
                  label: const Text('Kirim Barang'),
                ),
                if (hasDebt)
                  FilledButton.icon(
                    onPressed: () => showDebtCollectionModal(
                      context,
                      provider,
                      preselectedCustomer: customer,
                    ),
                    icon: const Icon(Icons.payments_outlined, size: 17),
                    label: const Text('Tagih'),
                  ),
                if (waUri != null)
                  OutlinedButton.icon(
                    onPressed: () => launchExternalUri(
                      context,
                      waUri,
                      failureMessage: 'Tidak dapat membuka WhatsApp pelanggan.',
                    ),
                    icon: const Icon(Icons.chat_outlined, size: 17),
                    label: const Text('WA'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DeliveriesTab extends StatelessWidget {
  final SalesProvider provider;

  const _DeliveriesTab({required this.provider});

  @override
  Widget build(BuildContext context) {
    final txs = provider.transactions;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () => showSaleVisitModal(context, provider),
              icon: const Icon(Icons.add_shopping_cart, size: 18),
              label: const Text('Kirim / Jual Baru'),
            ),
            OutlinedButton.icon(
              onPressed: () => showCustomerFormModal(context, provider),
              icon: const Icon(Icons.person_add_alt_1, size: 18),
              label: const Text('Pelanggan Baru'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (txs.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Belum ada transaksi kiriman hari ini. Ketuk "Kirim / Jual Baru" '
                'untuk melayani penjualan tunai, DP sebagian, atau kasbon baru.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          ...txs.map(
            (tx) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Text(
                            tx.customerName,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                          _StatusChip(
                            label: tx.paymentMode.label,
                            background: tx.debtAdded > 0
                                ? const Color(0xFFFEF3C7)
                                : const Color(0xFFDCFCE7),
                            foreground: tx.debtAdded > 0
                                ? AppTheme.warning
                                : AppTheme.success,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${tx.invoiceNumber} • ${DateHelper.formatDateTime(tx.createdAt)}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        tx.items
                            .map((i) => '${i.productName} x${i.qty}')
                            .join(', '),
                        style: const TextStyle(fontSize: 13),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Total: ${CurrencyHelper.format(tx.totalAmount)}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            'Bayar (${tx.paymentChannel.label}): ${CurrencyHelper.format(tx.paidAmount)}',
                            style: const TextStyle(color: AppTheme.success),
                          ),
                          if (tx.debtAdded > 0)
                            Text(
                              'Kasbon: ${CurrencyHelper.format(tx.debtAdded)}',
                              style: const TextStyle(
                                color: AppTheme.danger,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      _StatusChip(
                        label: tx.synced ? 'Terkirim ke Relay' : 'Antrean Offline',
                        background: tx.synced
                            ? const Color(0xFFDCFCE7)
                            : const Color(0xFFFEF3C7),
                        foreground:
                            tx.synced ? AppTheme.success : AppTheme.warning,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _CollectionsReturnsTab extends StatelessWidget {
  final SalesProvider provider;

  const _CollectionsReturnsTab({required this.provider});

  @override
  Widget build(BuildContext context) {
    final debtors = provider.customers.where((c) => c.totalDebt > 0).toList();
    final collections = provider.collections;
    final returns = provider.returns;

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () => showDebtCollectionModal(context, provider),
              icon: const Icon(Icons.payments_outlined, size: 18),
              label: const Text('Tagih Kasbon'),
            ),
            OutlinedButton.icon(
              onPressed: () => showFieldReturnModal(context, provider),
              icon: const Icon(Icons.assignment_return_outlined, size: 18),
              label: const Text('Ambil Retur'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const Text(
          'Daftar Kasbon Aktif',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        if (debtors.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Tidak ada piutang pelanggan aktif.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          ...debtors.map(
            (c) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            c.name,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            CurrencyHelper.format(c.totalDebt),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: AppTheme.danger,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: () => showDebtCollectionModal(
                              context,
                              provider,
                              preselectedCustomer: c,
                            ),
                            icon: const Icon(Icons.payments_outlined, size: 16),
                            label: const Text('Tagih'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => showFieldReturnModal(
                              context,
                              provider,
                              preselectedCustomer: c,
                            ),
                            icon: const Icon(
                              Icons.assignment_return_outlined,
                              size: 16,
                            ),
                            label: const Text('Retur'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: 14),
        const Text(
          'Riwayat Penagihan',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        if (collections.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Belum ada penagihan dicatat.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          ...collections.map(
            (col) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            col.customerName,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            CurrencyHelper.format(col.amountPaid),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: AppTheme.success,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${col.receiptNumber} • ${col.paymentMethod} • ${DateHelper.formatDateTime(col.collectedAt)}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: 14),
        const Text(
          'Riwayat Retur Barang',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        if (returns.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Belum ada pengambilan retur pelanggan.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          ...returns.map(
            (ret) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Text(
                            '${ret.productName} x${ret.qty}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          _StatusChip(
                            label: ret.condition.label,
                            background: ret.condition == ReturnCondition.rusak
                                ? const Color(0xFFFEE2E2)
                                : AppTheme.primaryLight,
                            foreground: ret.condition == ReturnCondition.rusak
                                ? AppTheme.danger
                                : AppTheme.primaryDark,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${ret.customerName} • ${ret.returnNumber}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      if (ret.creditAmount > 0 || ret.cashRefundAmount > 0) ...[
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 10,
                          runSpacing: 2,
                          children: [
                            if (ret.creditAmount > 0)
                              Text(
                                'Potong kasbon: ${CurrencyHelper.format(ret.creditAmount)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.primaryDark,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if (ret.cashRefundAmount > 0)
                              Text(
                                'Refund tunai: ${CurrencyHelper.format(ret.cashRefundAmount)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.danger,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _LoadReconciliationTab extends StatelessWidget {
  final SalesProvider provider;

  const _LoadReconciliationTab({required this.provider});

  @override
  Widget build(BuildContext context) {
    final loads = provider.loadItems;
    final bookkeeping = provider.bookkeeping;
    final audit = provider.stockAudit;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final twoColumns =
                constraints.maxWidth >= AppBreakpoints.compactWidth;
            final cardWidth = twoColumns
                ? (constraints.maxWidth - 10) / 2
                : constraints.maxWidth;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                SizedBox(
                  width: cardWidth,
                  child: _MetricCard(
                    label: 'Tunai Wajib Setor',
                    value: CurrencyHelper.formatCompact(
                      bookkeeping.netCashToDeposit,
                    ),
                    accent: AppTheme.success,
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _MetricCard(
                    label: 'Transfer Masuk',
                    value: CurrencyHelper.formatCompact(
                      bookkeeping.totalTransferIn,
                    ),
                    accent: AppTheme.secondary,
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _MetricCard(
                    label: 'Kasbon Baru Hari Ini',
                    value: CurrencyHelper.formatCompact(
                      provider.totalNewDebtToday,
                    ),
                    accent: AppTheme.warning,
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _MetricCard(
                    label: 'Sisa Muatan / Terjual',
                    value:
                        '${provider.totalRemainingUnits} / ${provider.totalSoldUnits}',
                    accent: AppTheme.primaryDark,
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _MetricCard(
                    label: 'Retur Baik / Rusak',
                    value:
                        '${provider.totalReturnedGoodUnits} / ${provider.totalReturnedDamagedUnits}',
                    accent: AppTheme.danger,
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _MetricCard(
                    label: 'Total Piutang Pelanggan',
                    value: CurrencyHelper.formatCompact(
                      provider.totalCustomerDebt,
                    ),
                    accent: AppTheme.textPrimary,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _StatusChip(
                      label: audit.isBalanced
                          ? 'Audit Stok & Piutang: Cocok 100%'
                          : 'Audit Stok: Perlu Cek (${audit.discrepancies.length})',
                      background: audit.isBalanced
                          ? const Color(0xFFDCFCE7)
                          : const Color(0xFFFEE2E2),
                      foreground:
                          audit.isBalanced ? AppTheme.success : AppTheme.danger,
                    ),
                    OutlinedButton.icon(
                      onPressed: () => showAuditJournalModal(context, provider),
                      icon: const Icon(Icons.fact_check_outlined, size: 17),
                      label: const Text('Kartu Stok & Jurnal'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Rincian Muatan & Setoran Barang',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        if (loads.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Belum ada daftar muatan sales.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          ...loads.map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            item.productName,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            CurrencyHelper.format(item.price),
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: AppTheme.primaryDark,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'SKU: ${item.sku} • Satuan: ${item.unit}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _StatusChip(
                            label: 'Bawa: ${item.loadedQty}',
                            background: const Color(0xFFF1F5F9),
                            foreground: AppTheme.textPrimary,
                          ),
                          _StatusChip(
                            label: 'Terjual: ${item.soldQty}',
                            background: const Color(0xFFDCFCE7),
                            foreground: AppTheme.success,
                          ),
                          _StatusChip(
                            label: 'Sisa: ${item.remainingQty}',
                            background: AppTheme.primaryLight,
                            foreground: AppTheme.primaryDark,
                          ),
                          if (item.returnedGoodQty > 0)
                            _StatusChip(
                              label: 'Retur Baik: ${item.returnedGoodQty}',
                              background: const Color(0xFFE0E7FF),
                              foreground: AppTheme.secondary,
                            ),
                          if (item.returnedDamagedQty > 0)
                            _StatusChip(
                              label: 'Retur Rusak: ${item.returnedDamagedQty}',
                              background: const Color(0xFFFEE2E2),
                              foreground: AppTheme.danger,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  final String label;
  final String value;
  final Color accent;

  const _MetricCard({
    required this.label,
    required this.value,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;

  const _StatusChip({
    required this.label,
    required this.background,
    required this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: foreground,
        ),
      ),
    );
  }
}
