import 'dart:math';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../database/sales_local_db.dart';
import '../models/sales_models.dart';
import '../providers/sales_provider.dart';
import '../utils/app_theme.dart';
import '../utils/currency_format.dart';
import '../utils/date_format.dart';

const Uuid _modalUuid = Uuid();

/// Modal pengaturan Relay Server (Cloudflare Worker + D1 / Server Lokal).
Future<void> showRelaySettingsModal(
  BuildContext context,
  SalesProvider provider,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _RelaySettingsSheet(provider: provider),
  );
}

/// Modal tambah atau ubah data pelanggan beserta koordinat pin Google Maps.
Future<SalesCustomer?> showCustomerFormModal(
  BuildContext context,
  SalesProvider provider, {
  SalesCustomer? existing,
}) {
  return showModalBottomSheet<SalesCustomer>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _CustomerFormSheet(
      provider: provider,
      existing: existing,
    ),
  );
}

/// Modal pengiriman barang / transaksi lapangan (Tunai, DP, atau Kasbon).
Future<void> showSaleVisitModal(
  BuildContext context,
  SalesProvider provider, {
  SalesCustomer? preselectedCustomer,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _SaleVisitSheet(
      provider: provider,
      preselectedCustomer: preselectedCustomer,
    ),
  );
}

/// Modal penagihan hutang/kasbon pelanggan di lapangan.
Future<void> showDebtCollectionModal(
  BuildContext context,
  SalesProvider provider, {
  SalesCustomer? preselectedCustomer,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _DebtCollectionSheet(
      provider: provider,
      preselectedCustomer: preselectedCustomer,
    ),
  );
}

/// Modal pencatatan pengambilan retur barang dari pelanggan.
Future<void> showFieldReturnModal(
  BuildContext context,
  SalesProvider provider, {
  SalesCustomer? preselectedCustomer,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _FieldReturnSheet(
      provider: provider,
      preselectedCustomer: preselectedCustomer,
    ),
  );
}

/// Modal audit kartu stok & jurnal keuangan lapangan.
Future<void> showAuditJournalModal(
  BuildContext context,
  SalesProvider provider,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _AuditJournalSheet(provider: provider),
  );
}

/// Baris ringkasan angka akuntansi responsif yang membungkus rapi di layar sempit.
class _LedgerMetricRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;

  const _LedgerMetricRow({
    required this.label,
    required this.value,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 2,
      children: [
        Text(label, style: const TextStyle(fontSize: 13)),
        Text(
          value,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: valueColor ?? AppTheme.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _SheetFrame extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? errorText;
  final List<Widget> children;

  const _SheetFrame({
    required this.title,
    this.subtitle,
    this.errorText,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            if (errorText != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFCA5A5)),
                ),
                child: Text(
                  errorText!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _RelaySettingsSheet extends StatefulWidget {
  final SalesProvider provider;

  const _RelaySettingsSheet({required this.provider});

  @override
  State<_RelaySettingsSheet> createState() => _RelaySettingsSheetState();
}

class _RelaySettingsSheetState extends State<_RelaySettingsSheet> {
  late final TextEditingController _storeIdController;
  late final TextEditingController _storeNameController;
  late final TextEditingController _salesNameController;
  late final TextEditingController _deviceIdController;
  late final TextEditingController _relayUrlController;
  late final TextEditingController _relayTokenController;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final cfg = widget.provider.config;
    _storeIdController = TextEditingController(text: cfg.storeId);
    _storeNameController = TextEditingController(text: cfg.storeName);
    _salesNameController = TextEditingController(text: cfg.salespersonName);
    _deviceIdController = TextEditingController(text: cfg.deviceId);
    _relayUrlController = TextEditingController(text: cfg.relayUrl);
    _relayTokenController = TextEditingController(text: cfg.relayToken);
  }

  @override
  void dispose() {
    _storeIdController.dispose();
    _storeNameController.dispose();
    _salesNameController.dispose();
    _deviceIdController.dispose();
    _relayUrlController.dispose();
    _relayTokenController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetFrame(
      title: 'Pengaturan Relay & Perangkat Sales',
      subtitle:
          'Hubungkan ke Cloudflare Worker + D1 atau server lokal toko Anda.',
      errorText: _error,
      children: [
        TextField(
          controller: _storeIdController,
          decoration: const InputDecoration(
            labelText: 'ID Toko',
            hintText: 'TOKO-UTAMA',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _storeNameController,
          decoration: const InputDecoration(labelText: 'Nama Toko'),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _salesNameController,
          decoration: const InputDecoration(labelText: 'Nama Sales Lapangan'),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _deviceIdController,
          decoration: const InputDecoration(labelText: 'ID Perangkat Sales'),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _relayUrlController,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'URL Server Relay (Opsional saat offline)',
            hintText: 'https://kasirtoko-sales-relay.subdomain.workers.dev',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _relayTokenController,
          decoration: const InputDecoration(
            labelText: 'Token Relay Toko',
          ),
        ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Menyimpan...' : 'Simpan Pengaturan'),
        ),
      ],
    );
  }

  Future<void> _save() async {
    final relayUrl = _relayUrlController.text.trim();
    if (relayUrl.isNotEmpty) {
      final parsed = Uri.tryParse(relayUrl);
      if (parsed == null || !parsed.hasScheme || !parsed.hasAuthority) {
        setState(() {
          _error = 'Format URL Server Relay tidak valid.';
        });
        return;
      }
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await widget.provider.updateRelayConfig(
        widget.provider.config.copyWith(
          storeId: _storeIdController.text.trim(),
          storeName: _storeNameController.text.trim(),
          salespersonName: _salesNameController.text.trim(),
          deviceId: _deviceIdController.text.trim(),
          relayUrl: relayUrl,
          relayToken: _relayTokenController.text.trim(),
        ),
      );
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }
}

class _CustomerFormSheet extends StatefulWidget {
  final SalesProvider provider;
  final SalesCustomer? existing;

  const _CustomerFormSheet({
    required this.provider,
    this.existing,
  });

  @override
  State<_CustomerFormSheet> createState() => _CustomerFormSheetState();
}

class _CustomerFormSheetState extends State<_CustomerFormSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  late final TextEditingController _addressController;
  late final TextEditingController _latController;
  late final TextEditingController _lngController;
  late final TextEditingController _notesController;
  late final String _targetCustomerId;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final c = widget.existing;
    _targetCustomerId = c?.id ?? _modalUuid.v4();
    _nameController = TextEditingController(text: c?.name ?? '');
    _phoneController = TextEditingController(text: c?.phone ?? '');
    _addressController = TextEditingController(text: c?.address ?? '');
    _latController = TextEditingController(
      text: c?.latitude?.toStringAsFixed(6) ?? '',
    );
    _lngController = TextEditingController(
      text: c?.longitude?.toStringAsFixed(6) ?? '',
    );
    _notesController = TextEditingController(text: c?.locationNotes ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _addressController.dispose();
    _latController.dispose();
    _lngController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return _SheetFrame(
      title: isEdit ? 'Ubah Pelanggan & Pin Maps' : 'Pelanggan Baru + Pin Maps',
      subtitle:
          'Simpan pelanggan baru secara offline untuk langsung dikirim barang.',
      errorText: _error,
      children: [
        TextField(
          controller: _nameController,
          decoration: const InputDecoration(labelText: 'Nama Warung / Pelanggan'),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _phoneController,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'No. HP / WhatsApp',
            hintText: '0812xxxxxxxx',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _addressController,
          decoration: const InputDecoration(labelText: 'Alamat Lengkap'),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _latController,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Latitude Maps',
                  hintText: '-6.914744',
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _lngController,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Longitude Maps',
                  hintText: '107.609810',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _notesController,
          decoration: const InputDecoration(
            labelText: 'Patokan Lokasi (Opsional)',
            hintText: 'Contoh: Depan masjid / cat pagar biru',
          ),
        ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Menyimpan...' : 'Simpan Pelanggan'),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    final latText = _latController.text.trim();
    final lngText = _lngController.text.trim();
    double? lat;
    double? lng;

    if (latText.isNotEmpty || lngText.isNotEmpty) {
      lat = double.tryParse(latText.replaceAll(',', '.'));
      lng = double.tryParse(lngText.replaceAll(',', '.'));
      if (lat == null || lng == null) {
        setState(() {
          _error = 'Latitude dan Longitude harus berupa angka koordinat valid.';
        });
        return;
      }
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final saved = await widget.provider.saveCustomerWithLocation(
        customerId: _targetCustomerId,
        name: _nameController.text,
        phone: _phoneController.text,
        address: _addressController.text,
        latitude: lat,
        longitude: lng,
        locationNotes: _notesController.text,
      );
      if (mounted) {
        Navigator.of(context).pop(saved);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Bad state: ', '');
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }
}

class _SaleVisitSheet extends StatefulWidget {
  final SalesProvider provider;
  final SalesCustomer? preselectedCustomer;

  const _SaleVisitSheet({
    required this.provider,
    this.preselectedCustomer,
  });

  @override
  State<_SaleVisitSheet> createState() => _SaleVisitSheetState();
}

class _SaleVisitSheetState extends State<_SaleVisitSheet> {
  String? _selectedCustomerId;
  final Map<String, int> _qtyByProduct = {};
  SalePaymentMode _mode = SalePaymentMode.cash;
  PaymentChannel _channel = PaymentChannel.tunai;
  late final TextEditingController _paidController;
  late final TextEditingController _notesController;
  late final String _submissionKey;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _submissionKey = _modalUuid.v4();
    _selectedCustomerId =
        widget.preselectedCustomer?.id ??
        (widget.provider.customers.isNotEmpty
            ? widget.provider.customers.first.id
            : null);
    _paidController = TextEditingController();
    _notesController = TextEditingController();
  }

  @override
  void dispose() {
    _paidController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  double get _totalAmount {
    var total = 0.0;
    for (final item in widget.provider.loadItems) {
      final qty = _qtyByProduct[item.productId] ?? 0;
      total += qty * item.price;
    }
    return total;
  }

  double get _paidAmount {
    switch (_mode) {
      case SalePaymentMode.cash:
        return _totalAmount;
      case SalePaymentMode.kasbon:
        return 0;
      case SalePaymentMode.partial:
        return min(_totalAmount, CurrencyHelper.parse(_paidController.text));
    }
  }

  @override
  Widget build(BuildContext context) {
    final customers = widget.provider.customers;
    final loadItems =
        widget.provider.loadItems.where((i) => i.remainingQty > 0).toList();
    final remainingDebtAdded = max(0.0, _totalAmount - _paidAmount);

    return _SheetFrame(
      title: 'Kirim / Penjualan Lapangan',
      subtitle: 'Pilih barang dari muatan mobil/tas sales.',
      errorText: _error,
      children: [
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                key: ValueKey(_selectedCustomerId),
                initialValue: customers.any((c) => c.id == _selectedCustomerId)
                    ? _selectedCustomerId
                    : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Pelanggan'),
                items: customers
                    .map(
                      (c) => DropdownMenuItem<String>(
                        value: c.id,
                        child: Text(
                          c.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (val) => setState(() => _selectedCustomerId = val),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: _addCustomerInline,
              icon: const Icon(Icons.person_add_alt_1, size: 18),
              label: const Text('Baru'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (loadItems.isEmpty)
          const Text(
            'Semua muatan hari ini sudah habis atau belum dimuat.',
            style: TextStyle(color: AppTheme.textSecondary),
          )
        else
          ...loadItems.map((item) {
            final qty = _qtyByProduct[item.productId] ?? 0;
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.productName,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '${CurrencyHelper.format(item.price)} • Sisa ${item.remainingQty} ${item.unit}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        onPressed: qty > 0
                            ? () => setState(
                                () => _qtyByProduct[item.productId] = qty - 1,
                              )
                            : null,
                        icon: const Icon(Icons.remove_circle_outline),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                      ),
                      Text(
                        '$qty',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      IconButton(
                        onPressed: qty < item.remainingQty
                            ? () => setState(
                                () => _qtyByProduct[item.productId] = qty + 1,
                              )
                            : null,
                        icon: const Icon(Icons.add_circle_outline),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
        const SizedBox(height: 8),
        const Text(
          'Metode Pembayaran',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: SalePaymentMode.values.map((mode) {
            final selected = _mode == mode;
            return ChoiceChip(
              label: Text(mode.label),
              selected: selected,
              onSelected: (_) => setState(() => _mode = mode),
            );
          }).toList(),
        ),
        if (_mode == SalePaymentMode.partial) ...[
          const SizedBox(height: 10),
          TextField(
            controller: _paidController,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Nominal DP / Bayar Sebagian (Rp)',
              hintText: 'Contoh: 50000',
            ),
          ),
        ],
        if (_mode != SalePaymentMode.kasbon) ...[
          const SizedBox(height: 10),
          const Text(
            'Kanal Uang Masuk',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: PaymentChannel.values.map((ch) {
              return ChoiceChip(
                label: Text(ch.label),
                selected: _channel == ch,
                onSelected: (_) => setState(() => _channel = ch),
              );
            }).toList(),
          ),
        ],
        const SizedBox(height: 10),
        TextField(
          controller: _notesController,
          decoration: const InputDecoration(labelText: 'Catatan Kiriman (Opsional)'),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.primaryLight.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _LedgerMetricRow(
                label: 'Total Kiriman',
                value: CurrencyHelper.format(_totalAmount),
              ),
              const SizedBox(height: 4),
              _LedgerMetricRow(
                label: 'Uang Diterima',
                value: CurrencyHelper.format(_paidAmount),
              ),
              const SizedBox(height: 4),
              _LedgerMetricRow(
                label: 'Tambah Kasbon Baru',
                value: CurrencyHelper.format(remainingDebtAdded),
                valueColor:
                    remainingDebtAdded > 0 ? AppTheme.warning : AppTheme.success,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Menyimpan...' : 'Simpan Transaksi Kiriman'),
        ),
      ],
    );
  }

  Future<void> _addCustomerInline() async {
    final created = await showCustomerFormModal(context, widget.provider);
    if (created != null && mounted) {
      setState(() {
        _selectedCustomerId = created.id;
      });
    }
  }

  Future<void> _submit() async {
    if (_selectedCustomerId == null) {
      setState(() => _error = 'Pilih atau tambahkan pelanggan terlebih dahulu.');
      return;
    }

    final lines = _qtyByProduct.entries
        .where((e) => e.value > 0)
        .map((e) => SaleCartLineInput(productId: e.key, qty: e.value))
        .toList();

    if (lines.isEmpty) {
      setState(() => _error = 'Pilih minimal 1 item barang muatan.');
      return;
    }

    if (_mode == SalePaymentMode.partial && _paidAmount <= 0) {
      setState(() => _error = 'Isi nominal DP atau pilih mode Kasbon Penuh.');
      return;
    }

    final customer = widget.provider.customers.firstWhere(
      (c) => c.id == _selectedCustomerId,
    );

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await widget.provider.createSaleTransaction(
        customerId: customer.id,
        lines: lines,
        paidAmount: _paidAmount,
        paymentChannel: _channel,
        notes: _notesController.text,
        latitude: customer.latitude,
        longitude: customer.longitude,
        clientRequestId: _submissionKey,
      );
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Bad state: ', '');
        });
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }
}

class _DebtCollectionSheet extends StatefulWidget {
  final SalesProvider provider;
  final SalesCustomer? preselectedCustomer;

  const _DebtCollectionSheet({
    required this.provider,
    this.preselectedCustomer,
  });

  @override
  State<_DebtCollectionSheet> createState() => _DebtCollectionSheetState();
}

class _DebtCollectionSheetState extends State<_DebtCollectionSheet> {
  String? _customerId;
  late final TextEditingController _amountController;
  late final TextEditingController _notesController;
  late final String _submissionKey;
  String _method = 'Tunai';
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _submissionKey = _modalUuid.v4();
    final debtors = widget.provider.customers
        .where((c) => c.totalDebt > 0)
        .toList();
    final initial = widget.preselectedCustomer != null &&
            widget.preselectedCustomer!.totalDebt > 0
        ? widget.preselectedCustomer
        : (debtors.isNotEmpty ? debtors.first : null);
    _customerId = initial?.id;
    _amountController = TextEditingController(
      text: initial != null ? initial.totalDebt.toStringAsFixed(0) : '',
    );
    _notesController = TextEditingController();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final debtors = widget.provider.customers
        .where((c) => c.totalDebt > 0)
        .toList();
    final selected = debtors.where((c) => c.id == _customerId).firstOrNull;

    return _SheetFrame(
      title: 'Tagih Kasbon Pelanggan',
      subtitle: 'Catat cicilan atau pelunasan piutang di lapangan.',
      errorText: _error,
      children: [
        if (debtors.isEmpty)
          const Text(
            'Saat ini tidak ada pelanggan yang memiliki kasbon aktif.',
            style: TextStyle(color: AppTheme.textSecondary),
          )
        else ...[
          DropdownButtonFormField<String>(
            key: ValueKey(_customerId),
            initialValue: selected?.id,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Pelanggan'),
            items: debtors
                .map(
                  (c) => DropdownMenuItem<String>(
                    value: c.id,
                    child: Text(
                      '${c.name} (${CurrencyHelper.format(c.totalDebt)})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: (val) {
              setState(() {
                _customerId = val;
                final picked = debtors.where((c) => c.id == val).firstOrNull;
                if (picked != null) {
                  _amountController.text = picked.totalDebt.toStringAsFixed(0);
                }
              });
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _amountController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Nominal Ditagih (Rp)'),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: ['Tunai', 'Transfer'].map((method) {
              return ChoiceChip(
                label: Text(method),
                selected: _method == method,
                onSelected: (_) => setState(() => _method = method),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _notesController,
            decoration: const InputDecoration(labelText: 'Catatan Penagihan'),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: _saving ? null : _submit,
            child: Text(_saving ? 'Menyimpan...' : 'Simpan Tagihan'),
          ),
        ],
      ],
    );
  }

  Future<void> _submit() async {
    if (_customerId == null) return;
    final amount = CurrencyHelper.parse(_amountController.text);
    if (amount <= 0) {
      setState(() => _error = 'Nominal tagihan harus lebih dari 0.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await widget.provider.recordDebtCollection(
        customerId: _customerId!,
        amountPaid: amount,
        paymentMethod: _method,
        notes: _notesController.text,
        clientRequestId: _submissionKey,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

class _FieldReturnSheet extends StatefulWidget {
  final SalesProvider provider;
  final SalesCustomer? preselectedCustomer;

  const _FieldReturnSheet({
    required this.provider,
    this.preselectedCustomer,
  });

  @override
  State<_FieldReturnSheet> createState() => _FieldReturnSheetState();
}

class _FieldReturnSheetState extends State<_FieldReturnSheet> {
  String? _customerId;
  String? _productId;
  late final TextEditingController _qtyController;
  late final TextEditingController _reasonController;
  late final String _submissionKey;
  ReturnCondition _condition = ReturnCondition.rusak;
  ReturnSettlementMode _settlementMode = ReturnSettlementMode.potongDanRefund;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _submissionKey = _modalUuid.v4();
    final initialCustomer = widget.preselectedCustomer ??
        (widget.provider.customers.isNotEmpty
            ? widget.provider.customers.first
            : null);
    _customerId = initialCustomer?.id;
    _settlementMode = (initialCustomer?.totalDebt ?? 0) > 0
        ? ReturnSettlementMode.potongDanRefund
        : ReturnSettlementMode.refundTunai;
    _productId = widget.provider.loadItems.isNotEmpty
        ? widget.provider.loadItems.first.productId
        : null;
    _qtyController = TextEditingController(text: '1');
    _reasonController = TextEditingController();
  }

  @override
  void dispose() {
    _qtyController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final customers = widget.provider.customers;
    final products = widget.provider.loadItems;
    final selectedCustomer =
        customers.where((c) => c.id == _customerId).firstOrNull;
    final selectedProduct =
        products.where((p) => p.productId == _productId).firstOrNull;
    final qty = max(0, int.tryParse(_qtyController.text.trim()) ?? 0);
    final returnValue = roundRupiah(qty * (selectedProduct?.price ?? 0));
    final currentDebt = selectedCustomer?.totalDebt ?? 0;

    late final double previewCredit;
    late final double previewRefund;
    switch (_settlementMode) {
      case ReturnSettlementMode.potongKasbon:
        previewCredit = min(returnValue, currentDebt);
        previewRefund = 0;
      case ReturnSettlementMode.potongDanRefund:
        previewCredit = min(returnValue, currentDebt);
        previewRefund = roundRupiah(returnValue - previewCredit);
      case ReturnSettlementMode.refundTunai:
        previewCredit = 0;
        previewRefund = returnValue;
      case ReturnSettlementMode.tukarBarang:
        previewCredit = 0;
        previewRefund = 0;
    }

    return _SheetFrame(
      title: 'Ambil Retur dari Pelanggan',
      subtitle:
          'Catat kondisi barang serta potong kasbon/refund tunai agar pembukuan cocok.',
      errorText: _error,
      children: [
        if (customers.isEmpty || products.isEmpty)
          const Text(
            'Pastikan data pelanggan dan daftar barang tersedia.',
            style: TextStyle(color: AppTheme.textSecondary),
          )
        else ...[
          DropdownButtonFormField<String>(
            key: ValueKey(_customerId),
            initialValue: _customerId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Pelanggan'),
            items: customers
                .map(
                  (c) => DropdownMenuItem<String>(
                    value: c.id,
                    child: Text(
                      '${c.name} (Kasbon ${CurrencyHelper.formatCompact(c.totalDebt)})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: (val) => setState(() => _customerId = val),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: ValueKey(_productId),
            initialValue: _productId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Produk Retur'),
            items: products
                .map(
                  (p) => DropdownMenuItem<String>(
                    value: p.productId,
                    child: Text(
                      '${p.productName} (${CurrencyHelper.format(p.price)})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: (val) => setState(() => _productId = val),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _qtyController,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Jumlah Retur'),
          ),
          const SizedBox(height: 10),
          const Text(
            'Kondisi Barang Retur',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: ReturnCondition.values.map((cond) {
              return ChoiceChip(
                label: Text(cond.label),
                selected: _condition == cond,
                onSelected: (_) => setState(() => _condition = cond),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          const Text(
            'Penyelesaian Pembukuan Retur',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: ReturnSettlementMode.values.map((mode) {
              return ChoiceChip(
                label: Text(mode.label),
                selected: _settlementMode == mode,
                onSelected: (_) => setState(() => _settlementMode = mode),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.primaryLight.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _LedgerMetricRow(
                  label: 'Nilai Retur',
                  value: CurrencyHelper.format(returnValue),
                ),
                const SizedBox(height: 4),
                _LedgerMetricRow(
                  label: 'Potong Kasbon',
                  value: CurrencyHelper.format(previewCredit),
                  valueColor: AppTheme.primaryDark,
                ),
                const SizedBox(height: 4),
                _LedgerMetricRow(
                  label: 'Refund Tunai Keluar',
                  value: CurrencyHelper.format(previewRefund),
                  valueColor:
                      previewRefund > 0 ? AppTheme.danger : AppTheme.textPrimary,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _reasonController,
            decoration: const InputDecoration(
              labelText: 'Alasan Retur',
              hintText: 'Contoh: Kemasan bocor / kadaluwarsa',
            ),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: _saving ? null : _submit,
            child: Text(_saving ? 'Menyimpan...' : 'Simpan Retur Lapangan'),
          ),
        ],
      ],
    );
  }

  Future<void> _submit() async {
    if (_customerId == null || _productId == null) return;
    final qty = int.tryParse(_qtyController.text.trim()) ?? 0;
    if (qty <= 0) {
      setState(() => _error = 'Jumlah barang retur minimal 1.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await widget.provider.recordFieldReturn(
        customerId: _customerId!,
        productId: _productId!,
        qty: qty,
        condition: _condition,
        settlementMode: _settlementMode,
        reason: _reasonController.text,
        clientRequestId: _submissionKey,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

class _AuditJournalSheet extends StatelessWidget {
  final SalesProvider provider;

  const _AuditJournalSheet({required this.provider});

  @override
  Widget build(BuildContext context) {
    final audit = provider.stockAudit;
    final movements = provider.stockMovements;
    final ledger = provider.financialLedger;

    return _SheetFrame(
      title: 'Audit Kartu Stok & Jurnal Keuangan',
      subtitle: 'Catatan mutasi tidak bisa dihapus untuk pertanggungjawaban.',
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: audit.isBalanced
                ? const Color(0xFFDCFCE7)
                : const Color(0xFFFEE2E2),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                audit.isBalanced
                    ? 'Audit Stok & Piutang: Cocok 100%'
                    : 'Ditemukan Selisih Pembukuan',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: audit.isBalanced ? AppTheme.success : AppTheme.danger,
                ),
              ),
              if (audit.discrepancies.isNotEmpty) ...[
                const SizedBox(height: 6),
                for (final issue in audit.discrepancies)
                  Text(
                    '• $issue',
                    style: const TextStyle(fontSize: 12, color: AppTheme.danger),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Kartu Stok Terakhir',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
        const SizedBox(height: 6),
        if (movements.isEmpty)
          const Text(
            'Belum ada mutasi stok.',
            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          )
        else
          ...movements.take(12).map(
            (m) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          m.productName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          '${m.qtyDelta >= 0 ? '+${m.qtyDelta}' : '${m.qtyDelta}'} (Saldo ${m.balanceAfter})',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                            color: m.qtyDelta >= 0
                                ? AppTheme.primaryDark
                                : AppTheme.warning,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${m.refNumber} • ${m.note} • ${DateHelper.formatDateTime(m.createdAt)}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        const SizedBox(height: 12),
        const Text(
          'Jurnal Keuangan & Retur',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
        const SizedBox(height: 6),
        if (ledger.isEmpty)
          const Text(
            'Belum ada jurnal keuangan tercatat.',
            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          )
        else
          ...ledger.take(12).map(
            (entry) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          '${entry.customerName} (${entry.refNumber})',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          entry.paymentChannel,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.secondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 10,
                      runSpacing: 2,
                      children: [
                        if (entry.cashDelta != 0)
                          Text(
                            'Tunai: ${entry.cashDelta >= 0 ? '+' : ''}${CurrencyHelper.format(entry.cashDelta)}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: entry.cashDelta >= 0
                                  ? AppTheme.success
                                  : AppTheme.danger,
                            ),
                          ),
                        if (entry.transferDelta != 0)
                          Text(
                            'Transfer: +${CurrencyHelper.format(entry.transferDelta)}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.secondary,
                            ),
                          ),
                        if (entry.debtDelta != 0)
                          Text(
                            'Piutang: ${entry.debtDelta >= 0 ? '+' : ''}${CurrencyHelper.format(entry.debtDelta)}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: entry.debtDelta >= 0
                                  ? AppTheme.warning
                                  : AppTheme.primaryDark,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
