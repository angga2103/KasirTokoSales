import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'providers/sales_provider.dart';
import 'screens/home_sales_screen.dart';
import 'utils/app_info.dart';
import 'utils/app_theme.dart';
import 'utils/date_format.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DateHelper.ensureInitialized();
  runApp(const KasirTokoSalesApp());
}

/// Root widget aplikasi KasirToko Sales Lapangan.
class KasirTokoSalesApp extends StatelessWidget {
  final SalesProvider? providerOverride;
  final bool seedDemoIfEmpty;

  const KasirTokoSalesApp({
    super.key,
    this.providerOverride,
    this.seedDemoIfEmpty = true,
  });

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<SalesProvider>(
      create: (_) {
        final provider = providerOverride ?? SalesProvider();
        if (providerOverride == null) {
          provider.initialize(seedDemoIfEmpty: seedDemoIfEmpty);
        }
        return provider;
      },
      child: MaterialApp(
        title: AppInfo.appName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: const HomeSalesScreen(),
      ),
    );
  }
}
