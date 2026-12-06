import 'dart:async';
import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../services/local_queue.dart';
import '../services/sms_capture_service.dart';
import '../services/sms_parser.dart';
import '../theme/app_theme.dart';
import '../widgets/server_url_dialog.dart';
import 'analytics_tab.dart';
import 'inbox_tab.dart';
import 'insights_tab.dart';
import 'overview_tab.dart';
import 'transactions_tab.dart';

/// 5-tab authenticated app shell: Overview, Analytics, Inbox, Transactions, Insights.
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.user,
    required this.apiClient,
    required this.queue,
    required this.smsCapture,
    required this.onLogout,
    this.onToggleTheme,
  });

  final AuthUser user;
  final ApiClient apiClient;
  final LocalQueueService queue;
  final MethodChannelSmsCaptureService smsCapture;
  final VoidCallback onLogout;
  final VoidCallback? onToggleTheme;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  StreamSubscription<RawSmsMessage>? _smsSub;
  int _selectedIndex = 0;
  int _needsContextCount = 0;
  int _refreshSignal = 0;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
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
    try {
      await widget.apiClient.syncPendingQueue(widget.queue);
      if (mounted) {
        setState(() => _refreshSignal++);
      }
    } catch (_) {
      // Stays queued offline in SQLite until next sync.
    }
  }

  Future<void> _openServerSettings() async {
    final saved = await showServerUrlDialog(
      context,
      apiClient: widget.apiClient,
    );
    if (saved && mounted) {
      setState(() => _refreshSignal++);
    }
  }

  Future<void> _scanSmsAndSync() async {
    if (_syncing) return;
    setState(() => _syncing = true);

    String message;
    try {
      final now = DateTime.now();
      final monthStart = DateTime(now.year, now.month, 1);
      final scanned = await widget.smsCapture.scanAndQueueRecentSms(
        queue: widget.queue,
        userId: widget.user.id,
        limit: 1000,
        since: monthStart,
      );
      final result = await widget.apiClient.syncPendingQueue(widget.queue);
      message =
          'Scanned $scanned SMS · Synced ${result.insertedCount} new';
      if (mounted) {
        setState(() => _refreshSignal++);
      }
    } on ApiException catch (e) {
      message = 'Sync queued offline (${e.message})';
    } catch (_) {
      message = 'SMS scan queued offline';
    } finally {
      if (mounted) {
        setState(() => _syncing = false);
      }
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  void _updateNeedsContextCount(int count) {
    if (!mounted || _needsContextCount == count) return;
    setState(() => _needsContextCount = count);
  }

  @override
  void dispose() {
    _smsSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    final pages = <Widget>[
      OverviewTab(
        apiClient: widget.apiClient,
        refreshSignal: _refreshSignal,
        onNeedsContextCountChanged: _updateNeedsContextCount,
      ),
      AnalyticsTab(
        apiClient: widget.apiClient,
        refreshSignal: _refreshSignal,
      ),
      InboxTab(
        apiClient: widget.apiClient,
        refreshSignal: _refreshSignal,
        onNeedsContextCountChanged: _updateNeedsContextCount,
        onContextSaved: () => setState(() => _refreshSignal++),
      ),
      TransactionsTab(
        apiClient: widget.apiClient,
        refreshSignal: _refreshSignal,
        onNeedsContextCountChanged: _updateNeedsContextCount,
      ),
      InsightsTab(
        apiClient: widget.apiClient,
        refreshSignal: _refreshSignal,
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Smart-Track-AI'),
        actions: [
          TextButton.icon(
            onPressed: _syncing ? null : _scanSmsAndSync,
            icon: _syncing
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_outlined, size: 18),
            label: const Text('Scan SMS & Sync'),
          ),
          IconButton(
            onPressed: _openServerSettings,
            tooltip: 'Server URL',
            icon: const Icon(Icons.dns_outlined, size: 20),
          ),
          if (widget.onToggleTheme != null)
            IconButton(
              onPressed: widget.onToggleTheme,
              tooltip: 'Toggle theme',
              icon: Icon(
                Theme.of(context).brightness == Brightness.dark
                    ? Icons.light_mode_outlined
                    : Icons.dark_mode_outlined,
                size: 20,
              ),
            ),
          IconButton(
            onPressed: widget.onLogout,
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout_outlined),
          ),
        ],
      ),
      body: IndexedStack(
        index: _selectedIndex,
        children: pages,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        backgroundColor: colors.bgSurface,
        indicatorColor: colors.bgSubtle,
        onDestinationSelected: (index) {
          setState(() => _selectedIndex = index);
        },
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Overview',
          ),
          const NavigationDestination(
            icon: Icon(Icons.pie_chart_outline),
            selectedIcon: Icon(Icons.pie_chart),
            label: 'Analytics',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: _needsContextCount > 0,
              backgroundColor: colors.semanticWarning,
              label: Text('$_needsContextCount'),
              child: const Icon(Icons.inbox_outlined),
            ),
            selectedIcon: Badge(
              isLabelVisible: _needsContextCount > 0,
              backgroundColor: colors.semanticWarning,
              label: Text('$_needsContextCount'),
              child: const Icon(Icons.inbox),
            ),
            label: 'Inbox',
          ),
          const NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Transactions',
          ),
          const NavigationDestination(
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome),
            label: 'Insights',
          ),
        ],
      ),
    );
  }
}
