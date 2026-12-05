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
  double _monthlyBudget = 0.0;
  String? _selectedMonth;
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
        widget.apiClient.fetchOverview(month: _selectedMonth),
        widget.apiClient.fetchAccounts(),
        widget.apiClient.getStoredUser(),
      ]);
      if (!mounted) return;
      final overview = results[0] as OverviewData;
      final accounts = results[1] as List<AccountItem>;
      final user = results[2] as AuthUser?;
      setState(() {
        _overview = overview;
        _accounts = accounts;
        _monthlyBudget = user?.monthlyBudget ?? 0.0;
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

  void _shiftMonth(int delta) {
    final base = _selectedMonth ?? _overview?.month;
    if (base == null || base.length < 7) return;
    final parts = base.split('-');
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    if (year == null || month == null) return;
    final next = DateTime.utc(year, month + delta, 1);
    final formatted =
        '${next.year.toString().padLeft(4, '0')}-${next.month.toString().padLeft(2, '0')}';
    setState(() => _selectedMonth = formatted);
    _loadData();
  }

  Future<void> _showBudgetDialog() async {
    final updated = await showDialog<double>(
      context: context,
      builder: (_) => _BudgetDialog(
        currentBudget: _monthlyBudget,
        apiClient: widget.apiClient,
      ),
    );
    if (updated != null && mounted) {
      setState(() => _monthlyBudget = updated);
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
    final result = await showDialog<_EditBalanceResult>(
      context: context,
      builder: (_) => _EditBalanceDialog(
        account: account,
        apiClient: widget.apiClient,
      ),
    );

    if (result == null || !mounted) return;
    if (result.deleted) {
      setState(() {
        _accounts = _accounts.where((a) => a.id != account.id).toList();
      });
    } else if (result.updated != null) {
      setState(() {
        _accounts = _accounts
            .map((a) => a.id == result.updated!.id ? result.updated! : a)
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
            onPrevMonth: () => _shiftMonth(-1),
            onNextMonth: () => _shiftMonth(1),
          ),
          const SizedBox(height: AppSpacing.md),
          _NetCashflowCard(overview: overview),
          const SizedBox(height: AppSpacing.md),
          _BudgetCard(
            totalSpend: overview.totalSpend,
            budget: _monthlyBudget,
            onEdit: _showBudgetDialog,
          ),
          if (overview.dailySeries.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xl),
            Text(
              'Daily Spend & Income',
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            _DailySeriesCard(series: overview.dailySeries),
          ],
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
          if (overview.topIncomeSources.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xl),
            Text(
              'Top Income Senders',
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            _MerchantAggregateCard(
              items: overview.topIncomeSources,
              isCredit: true,
            ),
          ],
          if (overview.topMerchants.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xl),
            Text(
              'Top Spending Merchants',
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            _MerchantAggregateCard(
              items: overview.topMerchants,
              isCredit: false,
            ),
          ],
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

class _NetCashflowCard extends StatelessWidget {
  const _NetCashflowCard({required this.overview});

  final OverviewData overview;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final net = overview.totalCredit - overview.totalSpend;
    final savingsRate = overview.totalCredit > 0
        ? ((net / overview.totalCredit) * 100).clamp(-999.0, 100.0).round()
        : null;
    final netColor = net >= 0 ? colors.semanticCredit : colors.semanticDebit;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Income',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    formatSignedInr(overview.totalCredit, isDebit: false),
                    style: AppTheme.monoStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: colors.semanticCredit,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Net Cashflow',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    formatSignedInr(net.abs(), isDebit: net < 0),
                    style: AppTheme.monoStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: netColor,
                    ),
                  ),
                ],
              ),
            ),
            if (savingsRate != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: netColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$savingsRate% saved',
                  style: AppTheme.monoStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: netColor,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DailySeriesCard extends StatelessWidget {
  const _DailySeriesCard({required this.series});

  final List<DailySeriesPoint> series;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final recent = series.length > 10 ? series.sublist(series.length - 10) : series;
    var maxVal = 1.0;
    for (final pt in recent) {
      if (pt.debit > maxVal) maxVal = pt.debit;
      if (pt.credit > maxVal) maxVal = pt.credit;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          children: [
            SizedBox(
              height: 112,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final pt in recent)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Flexible(
                                    child: Container(
                                      width: 8,
                                      height: ((pt.debit / maxVal) * 84)
                                          .clamp(pt.debit > 0 ? 4.0 : 0.0, 84.0),
                                      decoration: BoxDecoration(
                                        color: colors.accentPrimary,
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                    ),
                                  ),
                                  if (pt.credit > 0) ...[
                                    const SizedBox(width: 2),
                                    Flexible(
                                      child: Container(
                                        width: 8,
                                        height: ((pt.credit / maxVal) * 84)
                                            .clamp(4.0, 84.0),
                                        decoration: BoxDecoration(
                                          color: colors.semanticCredit,
                                          borderRadius: BorderRadius.circular(3),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              pt.date.length >= 10
                                  ? pt.date.substring(8, 10)
                                  : pt.date,
                              style: AppTheme.monoStyle(
                                fontSize: 10,
                                color: colors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _LegendDot(color: colors.accentPrimary, label: 'Spend'),
                const SizedBox(width: AppSpacing.md),
                _LegendDot(color: colors.semanticCredit, label: 'Income'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: textTheme.labelSmall?.copyWith(
            color: context.appColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _MerchantAggregateCard extends StatelessWidget {
  const _MerchantAggregateCard({
    required this.items,
    required this.isCredit,
  });

  final List<MerchantAggregate> items;
  final bool isCredit;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.md,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          items[i].merchant,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${items[i].count} ${items[i].count == 1 ? 'txn' : 'txns'}',
                          style: AppTheme.monoStyle(
                            fontSize: 11,
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    formatSignedInr(items[i].amount, isDebit: !isCredit),
                    style: AppTheme.monoStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: isCredit
                          ? colors.semanticCredit
                          : colors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ForecastCard extends StatelessWidget {
  const _ForecastCard({
    required this.overview,
    required this.paceRatio,
    this.onPrevMonth,
    this.onNextMonth,
  });

  final OverviewData overview;
  final double paceRatio;
  final VoidCallback? onPrevMonth;
  final VoidCallback? onNextMonth;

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
                Flexible(
                  child: Text(
                    'Monthly Spend vs. Forecast Pace',
                    style: textTheme.labelLarge?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (onPrevMonth != null)
                      InkWell(
                        onTap: onPrevMonth,
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(
                            Icons.chevron_left,
                            size: 16,
                            color: colors.textSecondary,
                          ),
                        ),
                      ),
                    Text(
                      overview.month,
                      style: AppTheme.monoStyle(
                        fontSize: 12,
                        color: colors.textSecondary,
                      ),
                    ),
                    if (onNextMonth != null)
                      InkWell(
                        onTap: onNextMonth,
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(
                            Icons.chevron_right,
                            size: 16,
                            color: colors.textSecondary,
                          ),
                        ),
                      ),
                  ],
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

class _EditBalanceResult {
  const _EditBalanceResult({this.updated, this.deleted = false});

  final AccountItem? updated;
  final bool deleted;
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({
    required this.totalSpend,
    required this.budget,
    required this.onEdit,
  });

  final double totalSpend;
  final double budget;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final hasBudget = budget > 0;
    final ratio = hasBudget ? (totalSpend / budget).clamp(0.0, 1.0) : 0.0;
    final over = hasBudget && totalSpend > budget;

    return Card(
      child: InkWell(
        onTap: onEdit,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Monthly Budget',
                    style: textTheme.labelLarge?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  Text(
                    hasBudget ? 'Edit' : 'Set Budget',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.accentPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              if (!hasBudget)
                Text(
                  'Tap to set a monthly spending target.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                )
              else ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${formatInr(totalSpend)} / ${formatInr(budget)}',
                      style: AppTheme.monoStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: over ? colors.semanticDebit : colors.textPrimary,
                      ),
                    ),
                    Text(
                      '${((totalSpend / budget) * 100).round()}%',
                      style: AppTheme.monoStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: over ? colors.semanticDebit : colors.semanticCredit,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: ratio,
                    minHeight: 7,
                    backgroundColor: colors.bgSubtle,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      over ? colors.semanticDebit : colors.semanticCredit,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BudgetDialog extends StatefulWidget {
  const _BudgetDialog({
    required this.currentBudget,
    required this.apiClient,
  });

  final double currentBudget;
  final ApiClient apiClient;

  @override
  State<_BudgetDialog> createState() => _BudgetDialogState();
}

class _BudgetDialogState extends State<_BudgetDialog> {
  late final TextEditingController _controller;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.currentBudget > 0
          ? widget.currentBudget.toStringAsFixed(0)
          : '',
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final val = double.tryParse(_controller.text.trim());
    if (val == null || val < 0) {
      setState(() => _error = 'Enter a valid budget amount');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final user = await widget.apiClient.updateMonthlyBudget(val);
      if (mounted) Navigator.of(context).pop(user.monthlyBudget);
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
        _error = 'Failed to update budget';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Monthly Budget'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _controller,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Target Spend (INR)',
              prefixText: '₹ ',
              hintText: '15000',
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
      if (mounted) {
        Navigator.of(context).pop(_EditBalanceResult(updated: saved));
      }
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

  Future<void> _deleteAccount() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.apiClient.deleteAccount(widget.account.id);
      if (mounted) {
        Navigator.of(context).pop(const _EditBalanceResult(deleted: true));
      }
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
        _error = 'Failed to delete account';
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
          onPressed: _saving ? null : _deleteAccount,
          child: Text(
            'Delete',
            style: TextStyle(color: context.appColors.semanticDebit),
          ),
        ),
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
