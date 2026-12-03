import 'dart:async';
import 'package:flutter/material.dart';

import 'screens/auth_screen.dart';
import 'services/api_client.dart';
import 'services/local_queue.dart';
import 'services/sms_capture_service.dart';
import 'services/sms_parser.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SmartTrackApp());
}

class SmartTrackApp extends StatefulWidget {
  const SmartTrackApp({
    super.key,
    this.apiClient,
    this.localQueue,
    this.smsCapture,
  });

  final ApiClient? apiClient;
  final LocalQueueService? localQueue;
  final MethodChannelSmsCaptureService? smsCapture;

  @override
  State<SmartTrackApp> createState() => _SmartTrackAppState();
}

class _SmartTrackAppState extends State<SmartTrackApp> {
  late final ApiClient _apiClient = widget.apiClient ?? ApiClient();
  late final LocalQueueService _queue = widget.localQueue ?? LocalQueueService();
  late final MethodChannelSmsCaptureService _smsCapture =
      widget.smsCapture ?? MethodChannelSmsCaptureService();

  AuthUser? _currentUser;
  bool _checkingSession = true;

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    final hasSession = await _apiClient.hasSession();
    final user = hasSession ? await _apiClient.getStoredUser() : null;
    if (!mounted) return;
    setState(() {
      _currentUser = user;
      _checkingSession = false;
    });
  }

  @override
  void dispose() {
    if (widget.smsCapture == null) {
      _smsCapture.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Smart-Track-AI',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.system,
      home: _checkingSession
          ? const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            )
          : _currentUser == null
              ? AuthScreen(
                  apiClient: _apiClient,
                  onAuthenticated: (user) {
                    setState(() => _currentUser = user);
                  },
                )
              : _SyncShellScreen(
                  user: _currentUser!,
                  apiClient: _apiClient,
                  queue: _queue,
                  smsCapture: _smsCapture,
                  onLogout: () async {
                    await _apiClient.logout();
                    if (!mounted) return;
                    setState(() => _currentUser = null);
                  },
                ),
    );
  }
}

class _SyncShellScreen extends StatefulWidget {
  const _SyncShellScreen({
    required this.user,
    required this.apiClient,
    required this.queue,
    required this.smsCapture,
    required this.onLogout,
  });

  final AuthUser user;
  final ApiClient apiClient;
  final LocalQueueService queue;
  final MethodChannelSmsCaptureService smsCapture;
  final VoidCallback onLogout;

  @override
  State<_SyncShellScreen> createState() => _SyncShellScreenState();
}

class _SyncShellScreenState extends State<_SyncShellScreen> {
  StreamSubscription<RawSmsMessage>? _smsSub;
  int _pendingCount = 0;
  bool _busy = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _refreshPendingCount();
    _smsSub = widget.smsCapture.onSmsReceived.listen(_handleIncomingSms);
  }

  Future<void> _handleIncomingSms(RawSmsMessage msg) async {
    final parsed = BankSmsParser.parse(
      msg.body,
      sender: msg.sender,
      receivedAt: msg.receivedAt,
      userId: widget.user.id,
    );
    if (parsed == null) return;

    await widget.queue.enqueue(parsed, userId: widget.user.id);
    await _refreshPendingCount();
  }

  Future<void> _refreshPendingCount() async {
    final count = await widget.queue.pendingCount();
    if (!mounted) return;
    setState(() => _pendingCount = count);
  }

  Future<void> _scanAndSync() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final scanned = await widget.smsCapture.scanAndQueueRecentSms(
        queue: widget.queue,
        userId: widget.user.id,
      );
      final result = await widget.apiClient.syncPendingQueue(widget.queue);
      await _refreshPendingCount();
      if (!mounted) return;
      setState(() {
        _statusMessage =
            'Scanned $scanned bank SMS · Synced ${result.syncedDedupeKeys.length} transactions';
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _statusMessage = 'Sync queued offline (${e.message})');
    } catch (_) {
      if (!mounted) return;
      setState(() => _statusMessage = 'SMS scan queued offline');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _smsSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Smart-Track-AI'),
        actions: [
          IconButton(
            onPressed: widget.onLogout,
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout_outlined),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Signed in as ${widget.user.name}',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      widget.user.email,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Pending Offline Queue',
                          style: textTheme.bodyMedium?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                        Text(
                          '$_pendingCount',
                          style: AppTheme.monoStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: _pendingCount > 0
                                ? colors.semanticWarning
                                : colors.semanticCredit,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    ElevatedButton.icon(
                      onPressed: _busy ? null : _scanAndSync,
                      icon: const Icon(Icons.sync_outlined, size: 18),
                      label: Text(_busy ? 'Scanning & Syncing...' : 'Scan & Sync SMS'),
                    ),
                    if (_statusMessage != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        _statusMessage!,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
