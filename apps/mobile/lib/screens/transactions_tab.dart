import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../widgets/transaction_row.dart';

enum TransactionFilter { all, needsContext, completed }

/// Transactions tab: filterable list (`All`, `Needs Context`, `Completed`)
/// using [TransactionRow].
class TransactionsTab extends StatefulWidget {
  const TransactionsTab({
    super.key,
    required this.apiClient,
    this.refreshSignal = 0,
    this.onNeedsContextCountChanged,
  });

  final ApiClient apiClient;
  final int refreshSignal;
  final ValueChanged<int>? onNeedsContextCountChanged;

  @override
  State<TransactionsTab> createState() => _TransactionsTabState();
}

class _TransactionsTabState extends State<TransactionsTab> {
  TransactionFilter _filter = TransactionFilter.all;
  List<TransactionItem> _transactions = const [];
  Map<String, String> _accountLabels = const {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void didUpdateWidget(covariant TransactionsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      _loadData();
    }
  }

  String? get _statusQuery {
    switch (_filter) {
      case TransactionFilter.all:
        return null;
      case TransactionFilter.needsContext:
        return 'needs_context';
      case TransactionFilter.completed:
        return 'completed';
    }
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        widget.apiClient.fetchTransactions(status: _statusQuery, limit: 50),
        widget.apiClient.fetchAccounts(),
      ]);
      if (!mounted) return;
      final page = results[0] as TransactionsPage;
      final accounts = results[1] as List<AccountItem>;
      final labels = <String, String>{
        for (final acc in accounts) acc.id: acc.shortLabel,
      };
      setState(() {
        _transactions = page.transactions;
        _accountLabels = labels;
        _loading = false;
      });
      widget.onNeedsContextCountChanged?.call(page.needsContextCount);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Unable to load transactions';
        _loading = false;
      });
    }
  }

  void _selectFilter(TransactionFilter filter) {
    if (_filter == filter) return;
    setState(() => _filter = filter);
    _loadData();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          child: Row(
            children: [
              _FilterChipButton(
                label: 'All',
                selected: _filter == TransactionFilter.all,
                onTap: () => _selectFilter(TransactionFilter.all),
              ),
              const SizedBox(width: AppSpacing.sm),
              _FilterChipButton(
                label: 'Needs Context',
                selected: _filter == TransactionFilter.needsContext,
                onTap: () => _selectFilter(TransactionFilter.needsContext),
              ),
              const SizedBox(width: AppSpacing.sm),
              _FilterChipButton(
                label: 'Completed',
                selected: _filter == TransactionFilter.completed,
                onTap: () => _selectFilter(TransactionFilter.completed),
              ),
            ],
          ),
        ),
        Expanded(
          child: _buildBody(colors, textTheme),
        ),
      ],
    );
  }

  Widget _buildBody(AppColors colors, TextTheme textTheme) {
    if (_loading && _transactions.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null && _transactions.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              OutlinedButton(
                onPressed: _loadData,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    if (_transactions.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadData,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Text(
                  'No transactions match this filter.',
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView.builder(
        padding: const EdgeInsets.all(AppSpacing.lg),
        itemCount: 1,
        itemBuilder: (context, _) {
          return Card(
            child: Column(
              children: [
                for (var i = 0; i < _transactions.length; i++) ...[
                  if (i > 0) const Divider(),
                  TransactionRow(
                    transaction: _transactions[i],
                    accountLabel: _transactions[i].accountId != null
                        ? _accountLabels[_transactions[i].accountId!]
                        : null,
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
    );
  }
}
