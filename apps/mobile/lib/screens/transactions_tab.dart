import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/transaction_row.dart';

enum TransactionFilter { all, needsContext, completed }

enum TransactionGroupMode { month, week, flat }

class _TxGroup {
  const _TxGroup({
    required this.key,
    required this.label,
    required this.items,
    required this.totalSpend,
    required this.totalCredit,
  });

  final String key;
  final String label;
  final List<TransactionItem> items;
  final double totalSpend;
  final double totalCredit;
}

const List<String> _txCategories = [
  'Food & Dining',
  'Transport',
  'Utilities',
  'Shopping',
  'Subscriptions',
  'Healthcare',
  'Transfer',
  'Entertainment',
  'Income',
  'Uncategorized',
];

/// Transactions tab: search, filterable list (`All`, `Needs Context`, `Completed`),
/// manual transaction entry, and tap-to-edit/delete sheet.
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
  final TextEditingController _searchController = TextEditingController();
  TransactionFilter _filter = TransactionFilter.all;
  TransactionGroupMode _groupMode = TransactionGroupMode.month;
  final Set<String> _collapsedGroups = <String>{};
  List<TransactionItem> _transactions = const [];
  List<AccountItem> _accounts = const [];
  Map<String, String> _accountLabels = const {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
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
        widget.apiClient.fetchTransactions(
          status: _statusQuery,
          q: _searchController.text.trim(),
          limit: 50,
        ),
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
        _accounts = accounts;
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

  void _selectGroupMode(TransactionGroupMode mode) {
    if (_groupMode == mode) return;
    setState(() {
      _groupMode = mode;
      _collapsedGroups.clear();
    });
  }

  List<_TxGroup> _buildGroups() {
    if (_groupMode == TransactionGroupMode.flat) {
      double spend = 0;
      double credit = 0;
      for (final tx in _transactions) {
        if (tx.direction == 'credit') {
          credit += tx.amount;
        } else {
          spend += tx.amount;
        }
      }
      return [
        _TxGroup(
          key: 'all',
          label: 'All Transactions',
          items: _transactions,
          totalSpend: spend,
          totalCredit: credit,
        ),
      ];
    }

    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    const fullMonths = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];

    final Map<String, List<TransactionItem>> buckets = {};
    final Map<String, String> labels = {};
    for (final tx in _transactions) {
      final dt = tx.occurredAt.toLocal();
      late final String key;
      late final String label;
      if (_groupMode == TransactionGroupMode.month) {
        final mm = dt.month.toString().padLeft(2, '0');
        key = '${dt.year}-$mm';
        label = '${fullMonths[dt.month - 1]} ${dt.year}';
      } else {
        final weekdayOffset = dt.weekday - 1; // Monday = 0
        final start = DateTime(dt.year, dt.month, dt.day)
            .subtract(Duration(days: weekdayOffset));
        final end = start.add(const Duration(days: 6));
        key = '${start.year}-${start.month}-${start.day}';
        label =
            '${months[start.month - 1]} ${start.day} – ${months[end.month - 1]} ${end.day}';
      }
      buckets.putIfAbsent(key, () => []).add(tx);
      labels[key] = label;
    }

    return buckets.entries.map((entry) {
      double spend = 0;
      double credit = 0;
      for (final tx in entry.value) {
        if (tx.direction == 'credit') {
          credit += tx.amount;
        } else {
          spend += tx.amount;
        }
      }
      return _TxGroup(
        key: entry.key,
        label: labels[entry.key]!,
        items: entry.value,
        totalSpend: spend,
        totalCredit: credit,
      );
    }).toList();
  }

  Future<void> _openAddTransactionDialog() async {
    final created = await showDialog<TransactionItem>(
      context: context,
      builder: (_) => _AddTransactionDialog(
        apiClient: widget.apiClient,
        accounts: _accounts,
      ),
    );
    if (created != null && mounted) {
      _loadData();
    }
  }

  Future<void> _openDetailSheet(TransactionItem tx) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _TransactionDetailSheet(
        transaction: tx,
        apiClient: widget.apiClient,
      ),
    );
    if (changed == true && mounted) {
      _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Stack(
      children: [
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.lg,
                AppSpacing.xs,
              ),
              child: TextField(
                controller: _searchController,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _loadData(),
                decoration: InputDecoration(
                  hintText: 'Search merchant, note, category...',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close, size: 16),
                          onPressed: () {
                            _searchController.clear();
                            _loadData();
                          },
                        )
                      : null,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xs,
                AppSpacing.lg,
                AppSpacing.xs,
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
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
                    const SizedBox(width: AppSpacing.md),
                    _FilterChipButton(
                      label: 'Month',
                      selected: _groupMode == TransactionGroupMode.month,
                      onTap: () => _selectGroupMode(TransactionGroupMode.month),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    _FilterChipButton(
                      label: 'Week',
                      selected: _groupMode == TransactionGroupMode.week,
                      onTap: () => _selectGroupMode(TransactionGroupMode.week),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    _FilterChipButton(
                      label: 'Flat',
                      selected: _groupMode == TransactionGroupMode.flat,
                      onTap: () => _selectGroupMode(TransactionGroupMode.flat),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: _buildBody(colors, textTheme),
            ),
          ],
        ),
        Positioned(
          right: AppSpacing.lg,
          bottom: AppSpacing.lg,
          child: FloatingActionButton.extended(
            onPressed: _openAddTransactionDialog,
            backgroundColor: colors.accentPrimary,
            foregroundColor: Colors.white,
            icon: const Icon(Icons.add),
            label: const Text('Add'),
          ),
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

    final groups = _buildGroups();

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          88,
        ),
        itemCount: groups.length,
        itemBuilder: (context, groupIdx) {
          final group = groups[groupIdx];
          final collapsed = _collapsedGroups.contains(group.key);
          return Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_groupMode != TransactionGroupMode.flat)
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      setState(() {
                        if (collapsed) {
                          _collapsedGroups.remove(group.key);
                        } else {
                          _collapsedGroups.add(group.key);
                        }
                      });
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs,
                        vertical: AppSpacing.xs,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            collapsed
                                ? Icons.chevron_right
                                : Icons.expand_more,
                            size: 18,
                            color: colors.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              '${group.label} (${group.items.length})',
                              style: textTheme.labelLarge?.copyWith(
                                color: colors.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (group.totalCredit > 0) ...[
                            Text(
                              '+${formatInr(group.totalCredit)}',
                              style: textTheme.labelSmall?.copyWith(
                                color: colors.semanticCredit,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                          ],
                          Text(
                            '-${formatInr(group.totalSpend)}',
                            style: textTheme.labelSmall?.copyWith(
                              color: colors.semanticDebit,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (!collapsed)
                  Card(
                    child: Column(
                      children: [
                        for (var i = 0; i < group.items.length; i++) ...[
                          if (i > 0) const Divider(),
                          TransactionRow(
                            transaction: group.items[i],
                            accountLabel: group.items[i].accountId != null
                                ? _accountLabels[group.items[i].accountId!]
                                : null,
                            onTap: () => _openDetailSheet(group.items[i]),
                          ),
                        ],
                      ],
                    ),
                  ),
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

class _AddTransactionDialog extends StatefulWidget {
  const _AddTransactionDialog({
    required this.apiClient,
    required this.accounts,
  });

  final ApiClient apiClient;
  final List<AccountItem> accounts;

  @override
  State<_AddTransactionDialog> createState() => _AddTransactionDialogState();
}

class _AddTransactionDialogState extends State<_AddTransactionDialog> {
  final _merchantController = TextEditingController();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  String _direction = 'debit';
  String _category = 'Food & Dining';
  String? _accountId;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _merchantController.dispose();
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final merchant = _merchantController.text.trim();
    final amount = double.tryParse(_amountController.text.trim());
    if (merchant.isEmpty || amount == null || amount <= 0) {
      setState(() => _error = 'Enter a valid merchant and positive amount');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final created = await widget.apiClient.createTransaction(
        direction: _direction,
        amount: amount,
        merchantRaw: merchant,
        category: _category,
        note: _noteController.text.trim(),
        accountId: _accountId,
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
        _error = 'Failed to add transaction';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add Transaction'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'debit', label: Text('Expense')),
                ButtonSegment(value: 'credit', label: Text('Income')),
              ],
              selected: {_direction},
              onSelectionChanged: (val) {
                setState(() {
                  _direction = val.first;
                  if (_direction == 'credit') _category = 'Income';
                });
              },
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _merchantController,
              decoration: InputDecoration(
                labelText: _direction == 'credit' ? 'Sender / Source' : 'Merchant',
                hintText: _direction == 'credit' ? 'Salary / Rahul' : 'Local Cafe',
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _amountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Amount (INR)',
                prefixText: '₹ ',
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            DropdownButtonFormField<String>(
              initialValue: _category,
              decoration: const InputDecoration(labelText: 'Category'),
              items: _txCategories
                  .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                  .toList(),
              onChanged: (val) {
                if (val != null) setState(() => _category = val);
              },
            ),
            if (widget.accounts.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              DropdownButtonFormField<String?>(
                initialValue: _accountId,
                decoration: const InputDecoration(labelText: 'Account (optional)'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Cash / Unlinked'),
                  ),
                  ...widget.accounts.map(
                    (a) => DropdownMenuItem<String?>(
                      value: a.id,
                      child: Text(a.shortLabel),
                    ),
                  ),
                ],
                onChanged: (val) => setState(() => _accountId = val),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _noteController,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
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
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Adding...' : 'Add'),
        ),
      ],
    );
  }
}

class _TransactionDetailSheet extends StatefulWidget {
  const _TransactionDetailSheet({
    required this.transaction,
    required this.apiClient,
  });

  final TransactionItem transaction;
  final ApiClient apiClient;

  @override
  State<_TransactionDetailSheet> createState() =>
      _TransactionDetailSheetState();
}

class _TransactionDetailSheetState extends State<_TransactionDetailSheet> {
  late final TextEditingController _noteController;
  late String _category;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _noteController = TextEditingController(text: widget.transaction.note);
    _category = _txCategories.contains(widget.transaction.category)
        ? widget.transaction.category
        : 'Uncategorized';
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.apiClient.updateTransactionContext(
        widget.transaction.id,
        note: _noteController.text.trim(),
        category: _category,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Failed to update transaction';
      });
    }
  }

  Future<void> _delete() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.apiClient.deleteTransaction(widget.transaction.id);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Failed to delete transaction';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final tx = widget.transaction;

    return Padding(
      padding: EdgeInsets.only(
        left: AppSpacing.lg,
        right: AppSpacing.lg,
        top: AppSpacing.lg,
        bottom: MediaQuery.of(context).viewInsets.bottom + AppSpacing.xl,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  tx.displayMerchant,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                formatSignedInr(tx.amount, isDebit: tx.isDebit),
                style: AppTheme.monoStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: tx.isDebit ? colors.textPrimary : colors.semanticCredit,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            formatShortTimestamp(tx.occurredAt),
            style: AppTheme.monoStyle(
              fontSize: 12,
              color: colors.textSecondary,
            ),
          ),
          if (tx.rawSmsMasked.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: colors.bgSubtle,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                tx.rawSmsMasked,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          DropdownButtonFormField<String>(
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Category'),
            items: _txCategories
                .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                .toList(),
            onChanged: (val) {
              if (val != null) setState(() => _category = val);
            },
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _noteController,
            decoration: const InputDecoration(labelText: 'Note'),
            minLines: 1,
            maxLines: 2,
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _error!,
              style: textTheme.bodySmall?.copyWith(color: colors.semanticDebit),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: [
              TextButton.icon(
                onPressed: _busy ? null : _delete,
                icon: Icon(
                  Icons.delete_outline,
                  size: 18,
                  color: colors.semanticDebit,
                ),
                label: Text(
                  'Delete',
                  style: TextStyle(color: colors.semanticDebit),
                ),
              ),
              const Spacer(),
              ElevatedButton(
                onPressed: _busy ? null : _save,
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(120, 44),
                ),
                child: Text(_busy ? 'Saving...' : 'Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
