import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/app_info.dart';
import '../utils/app_theme.dart';
import '../utils/external_launcher.dart';

/// Halaman informasi aplikasi, kontak pengembang (Ansor.studio), dan Kebijakan
/// Privasi untuk kepatuhan distribusi Google Play Store.
class AboutPrivacyScreen extends StatelessWidget {
  const AboutPrivacyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Info Aplikasi & Privasi'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildIdentityCard(theme),
          const SizedBox(height: 12),
          _buildDeveloperCard(context, theme),
          const SizedBox(height: 16),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Kebijakan Privasi (Play Store)',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () => _copyPrivacyPolicy(context),
                icon: const Icon(Icons.copy, size: 18),
                label: const Text('Salin'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Pembaruan terakhir: ${AppInfo.policyUpdatedAt}',
            style: const TextStyle(
              fontSize: 12,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          for (final section in AppInfo.privacyPolicySections) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      section.title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryDark,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      section.body,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }

  Widget _buildIdentityCard(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppTheme.primaryLight,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.local_shipping,
                    color: AppTheme.primaryDark,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppInfo.appName,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Versi ${AppInfo.fullVersion}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              AppInfo.appTagline,
              style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 8),
            Text(
              'ID Paket: ${AppInfo.applicationId}',
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeveloperCard(BuildContext context, ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Pengembang Resmi',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              AppInfo.developerName,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppTheme.primaryDark,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'WhatsApp Dukungan: ${AppInfo.whatsappDisplay}',
              style: TextStyle(fontSize: 13, color: AppTheme.textPrimary),
            ),
            const SizedBox(height: 2),
            const Text(
              'Jam Layanan: ${AppInfo.supportHours}',
              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => launchExternalUri(
                  context,
                  AppInfo.whatsappUri,
                  failureMessage:
                      'Tidak dapat membuka WhatsApp. Hubungi ${AppInfo.whatsappDisplay}.',
                ),
                icon: const Icon(Icons.chat_outlined, size: 18),
                label: const Text('Hubungi Ansor.studio via WhatsApp'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _copyPrivacyPolicy(BuildContext context) async {
    await Clipboard.setData(
      ClipboardData(text: AppInfo.buildPlainTextPrivacyPolicy()),
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Teks Kebijakan Privasi disalin ke clipboard.'),
      ),
    );
  }
}
