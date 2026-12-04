import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../theme/app_theme.dart';

/// Shows a dialog allowing the user to configure and test the backend API URL
/// at runtime (e.g. Hotspot IP, Wi-Fi IP, Tailscale IP, or Cloud VPS URL).
Future<bool> showServerUrlDialog(
  BuildContext context, {
  required ApiClient apiClient,
}) async {
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) => _ServerUrlDialog(apiClient: apiClient),
  );
  return saved ?? false;
}

class _ServerUrlDialog extends StatefulWidget {
  const _ServerUrlDialog({required this.apiClient});

  final ApiClient apiClient;

  @override
  State<_ServerUrlDialog> createState() => _ServerUrlDialogState();
}

class _ServerUrlDialogState extends State<_ServerUrlDialog> {
  late final TextEditingController _controller;
  bool _testing = false;
  bool _saving = false;
  String? _statusMessage;
  bool _statusOk = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.apiClient.baseUrl);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _testConnection() async {
    setState(() {
      _testing = true;
      _statusMessage = null;
    });
    final ok = await widget.apiClient.checkHealth(_controller.text);
    if (!mounted) return;
    setState(() {
      _testing = false;
      _statusOk = ok;
      _statusMessage = ok
          ? 'Connected! Server responded healthy.'
          : 'Could not reach server (/health). Check IP, port 4000, and firewall.';
    });
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _statusMessage = null;
    });
    try {
      await widget.apiClient.setServerUrl(_controller.text);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _statusOk = false;
        _statusMessage = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return AlertDialog(
      title: const Text('API Server URL'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Change anytime for Hotspot, Wi-Fi, Tailscale, or Cloud VPS without reinstalling.',
              style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _controller,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Server URL',
                hintText: 'http://192.168.43.10:4000',
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                ActionChip(
                  label: const Text('USB (localhost)'),
                  onPressed: () =>
                      _controller.text = 'http://localhost:4000',
                ),
                ActionChip(
                  label: const Text('Emulator'),
                  onPressed: () =>
                      _controller.text = 'http://10.0.2.2:4000',
                ),
              ],
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                _statusMessage!,
                style: textTheme.bodySmall?.copyWith(
                  color: _statusOk
                      ? colors.semanticCredit
                      : colors.semanticDebit,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _testing || _saving ? null : _testConnection,
          child: Text(_testing ? 'Testing...' : 'Test'),
        ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving...' : 'Save'),
        ),
      ],
    );
  }
}
