import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Membuka tautan eksternal (Google Maps, WhatsApp) dengan penanganan error
/// yang ramah pengguna.
Future<void> launchExternalUri(
  BuildContext context,
  Uri uri, {
  required String failureMessage,
}) async {
  try {
    final launched = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    );
    if (!launched && context.mounted) {
      _showFeedback(context, failureMessage);
    }
  } catch (_) {
    if (context.mounted) {
      _showFeedback(context, failureMessage);
    }
  }
}

void _showFeedback(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message)),
  );
}
