import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// Overview tab: Monthly Spend vs. Forecast Pace, Detected Bank Accounts,
/// and Category Breakdown bars.
class OverviewTab extends StatefulWidget {
  const OverviewTab({
    super.key,
    required this.apiClient,
    this.refreshSignal = 0,
    this.onNeedsContextCountChanged,
  });

  final ApiClient apiClient;
  final int refreshSignal;
  final ValueChanged<int>? onNeedsContextCountChanged;

  @override
  State<OverviewTab> createState() => _OverviewTabState();
}

class _OverviewTabState extends State<OverviewTab> {
  OverviewData? _overview;
  List<AccountItem> _accounts = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void didUpdateWidget(covariant OverviewTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      _loadData();
    }
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        widget.apiClient.fetchOverview(),
        widget.apiClient.fetchAccounts(),
      ]);
      if (!mounted) return;
      final overview = results[0] as OverviewData;
      final accounts = results[1] as List<AccountItem>;
      setState(() {
        _overview = overview;
        _accounts = accounts;
        _loading = false;
      });
      widget.onNeedsContextCountChanged?.call(overview.needsContextCount);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Unable to load overview';
        _loading = false;
      });
    }
  }

  Future<void> _showAddAccountDialog() async {
    final created = await showDialog<AccountItem>(
      context: context,
      builder: (_) => _AddAccountDialog(apiClient: widget.apiClient),
    );
    if (created != null && mounted) {
      setState(() => _accounts = [..._accounts, created]);
    }
  }

  Future<void> _showEditBalanceDialog(AccountItem account) async {
    final updated = await showDialog<AccountItem>(
      context: context,
      builder: (_) => _EditBalanceDialog(
        account: account,
        apiClient: widget.apiClient,
      ),
    );

    if (updated != null && mounted) {
      setState(() {
        _accounts = _accounts
            .map((a) => a.id == updated.id ? updated : a)
            .toList();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    if (_loading && _overview == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null && _overview == null) {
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

    final overview = _overview!;
    final forecast = overview.forecast;
    final paceRatio = forecast.projectedSpend > 0
        ? (overview.totalSpend / forecast.projectedSpend).clamp(0.0, 1.0)
        : 0.0;

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          _ForecastCard(
            overview: overview,
            paceRatio: paceRatio,
          ),
          const SizedBox(height: AppSpacing.xl),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Detected Bank Accounts',
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              TextButton.icon(
                onPressed: _showAddAccountDialog,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          if (_accounts.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text(
                  'No bank accounts detected yet. Scan SMS to auto-detect accounts.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
            )
          else
            SizedBox(
              height: 124,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _accounts.length,
                separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.md),
                itemBuilder: (context, index) {
                  final account = _accounts[index];
                  return _AccountCard(
                    account: account,
                    onTap: () => _showEditBalanceDialog(account),
                  );
                },
              ),
            ),
          const SizedBox(height: AppSpacing.xl),
          Text(
            'Category Breakdown',
            style: textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if (overview.categoryBreakdown.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text(
                  'No spending recorded for ${overview.month} yet.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
            )
          else
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  children: _buildCategoryBars(
                    context,
                    overview.categoryBreakdown,
                    overview.totalSpend,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildCategoryBars(
    BuildContext context,
    List<CategoryBreakdownItem> items,
    double totalSpend,
  ) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final sorted = List<CategoryBreakdownItem>.from(items)
      ..sort((a, b) => b.amount.compareTo(a.amount));
    final maxAmount = sorted.first.amount > 0 ? sorted.first.amount : 1.0;

    return [
      for (var i = 0; i < sorted.length; i++) ...[
        if (i > 0) const SizedBox(height: AppSpacing.md),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  sorted[i].category,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  formatInr(sorted[i].amount),
                  style: AppTheme.monoStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: (sorted[i].amount / maxAmount).clamp(0.0, 1.0),
                minHeight: 7,
                backgroundColor: colors.bgSubtle,
                valueColor: AlwaysStoppedAnimation<Color>(colors.accentPrimary),
              ),
            ),
          ],
        ),
      ],
    ];
  }
}

class _ForecastCard extends StatelessWidget {
  const _ForecastCard({
    required this.overview,
    required this.paceRatio,
  });

  final OverviewData overview;
  final double paceRatio;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final forecast = overview.forecast;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Monthly Spend vs. Forecast Pace',
                  style: textTheme.labelLarge?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
                Text(
                  overview.month,
                  style: AppTheme.monoStyle(
                    fontSize: 12,
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  formatInr(overview.totalSpend),
                  style: AppTheme.monoStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  '/ ${formatInr(forecast.projectedSpend)} proj.',
                  style: AppTheme.monoStyle(
                    fontSize: 13,
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: paceRatio,
                minHeight: 8,
                backgroundColor: colors.bgSubtle,
                valueColor: AlwaysStoppedAnimation<Color>(colors.accentPrimary),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Day ${forecast.daysElapsed} of ${forecast.daysInMonth}',
                  style: AppTheme.monoStyle(
                    fontSize: 12,
                    color: colors.textSecondary,
                  ),
                ),
                Text(
                  'Credits: ${formatInr(overview.totalCredit)}',
                  style: AppTheme.monoStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: colors.semanticCredit,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.account,
    required this.onTap,
  });

  final AccountItem account;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return SizedBox(
      width: 176,
      child: Card(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      account.shortLabel,
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Icon(
                      Icons.edit_outlined,
                      size: 16,
                      color: colors.textSecondary,
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Manual Balance',
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      formatInr(account.manualBalance),
                      style: AppTheme.monoStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EditBalanceDialog extends StatefulWidget {
  const _EditBalanceDialog({
    required this.account,
    required this.apiClient,
  });

  final AccountItem account;
  final ApiClient apiClient;

  @override
  State<_EditBalanceDialog> createState() => _EditBalanceDialogState();
}

class _EditBalanceDialogState extends State<_EditBalanceDialog> {
  late final TextEditingController _controller;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.account.manualBalance.toStringAsFixed(2),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final parsed = double.tryParse(_controller.text.trim());
    if (parsed == null) {
      setState(() => _error = 'Enter a valid numeric balance');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await widget.apiClient.updateAccountBalance(
        widget.account.id,
        parsed,
      );
      if (mounted) Navigator.of(context).pop(saved);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Failed to update balance';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Update ${widget.account.shortLabel} Balance'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Manual Balance (INR)',
              prefixText: '₹ ',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _error!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.appColors.semanticDebit,
                  ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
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

class _AddAccountDialog extends StatefulWidget {
  const _AddAccountDialog({required this.apiClient});

  final ApiClient apiClient;

  @override
  State<_AddAccountDialog> createState() => _AddAccountDialogState();
}

class _AddAccountDialogState extends State<_AddAccountDialog> {
  final _bankController = TextEditingController();
  final _last4Controller = TextEditingController();
  final _balanceController = TextEditingController(text: '0');
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _bankController.dispose();
    _last4Controller.dispose();
    _balanceController.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final bank = _bankController.text.trim();
    final last4 = _last4Controller.text.trim();
    final balance = double.tryParse(_balanceController.text.trim()) ?? 0.0;
    if (bank.isEmpty || last4.isEmpty) {
      setState(() => _error = 'Enter bank name and account last digits');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final created = await widget.apiClient.createAccount(
        bankName: bank,
        accountLast4: last4,
        manualBalance: balance,
      );
      if (mounted) Navigator.of(context).pop(created);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Failed to add account';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add Bank Account'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _bankController,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Bank Name',
                hintText: 'IOB',
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _last4Controller,
              decoration: const InputDecoration(
                labelText: 'Account Last Digits',
                hintText: 'XX52',
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _balanceController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Current Balance (INR)',
                prefixText: '₹ ',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _error!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.appColors.semanticDebit,
                    ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _create,
          child: Text(_saving ? 'Adding...' : 'Add'),
        ),
      ],
    );
  }
}
