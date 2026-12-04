import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

const List<String> _quickTags = [
  '#food',
  '#travel',
  '#split',
  '#groceries',
  '#bills',
];

const List<String> _categories = [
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

/// Inbox tab: lists `needs_context` transactions as Inbox Context Cards.
class InboxTab extends StatefulWidget {
  const InboxTab({
    super.key,
    required this.apiClient,
    this.refreshSignal = 0,
    this.onNeedsContextCountChanged,
    this.onContextSaved,
  });

  final ApiClient apiClient;
  final int refreshSignal;
  final ValueChanged<int>? onNeedsContextCountChanged;
  final VoidCallback? onContextSaved;

  @override
  State<InboxTab> createState() => _InboxTabState();
}

class _InboxTabState extends State<InboxTab> {
  List<TransactionItem> _pending = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPending();
  }

  @override
  void didUpdateWidget(covariant InboxTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      _loadPending();
    }
  }

  Future<void> _loadPending() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.apiClient.fetchTransactions(
        status: 'needs_context',
        limit: 50,
      );
      if (!mounted) return;
      setState(() {
        _pending = page.transactions;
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
        _error = 'Unable to load inbox';
        _loading = false;
      });
    }
  }

  void _handleSaved(String transactionId) {
    setState(() {
      _pending = _pending.where((tx) => tx.id != transactionId).toList();
    });
    widget.onNeedsContextCountChanged?.call(_pending.length);
    widget.onContextSaved?.call();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    if (_loading && _pending.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null && _pending.isEmpty) {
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
                onPressed: _loadPending,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    if (_pending.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadPending,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Column(
                  children: [
                    Icon(
                      Icons.check_circle_outline,
                      size: 36,
                      color: colors.semanticCredit,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      'All caught up',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'No transactions waiting for context.',
                      textAlign: TextAlign.center,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadPending,
      child: ListView.separated(
        padding: const EdgeInsets.all(AppSpacing.lg),
        itemCount: _pending.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.md),
        itemBuilder: (context, index) {
          final tx = _pending[index];
          return _InboxContextCard(
            key: ValueKey(tx.id),
            transaction: tx,
            apiClient: widget.apiClient,
            onSaved: () => _handleSaved(tx.id),
          );
        },
      ),
    );
  }
}

class _InboxContextCard extends StatefulWidget {
  const _InboxContextCard({
    super.key,
    required this.transaction,
    required this.apiClient,
    required this.onSaved,
  });

  final TransactionItem transaction;
  final ApiClient apiClient;
  final VoidCallback onSaved;

  @override
  State<_InboxContextCard> createState() => _InboxContextCardState();
}

class _InboxContextCardState extends State<_InboxContextCard> {
  late final TextEditingController _noteController;
  late String _selectedCategory;
  late Set<String> _selectedTags;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _noteController = TextEditingController(text: widget.transaction.note);
    _selectedCategory = widget.transaction.category;
    _selectedTags = widget.transaction.tags.toSet();
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _saveContext() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.apiClient.updateTransactionContext(
        widget.transaction.id,
        note: _noteController.text.trim(),
        tags: _selectedTags.toList(),
        category: _selectedCategory,
      );
      if (!mounted) return;
      widget.onSaved();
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
        _error = 'Failed to save context';
      });
    }
  }

  Future<void> _pickCategory() async {
    final options = <String>{
      widget.transaction.category,
      ..._categories,
    }.toList();

    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text(
                  'Select Category',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              for (final cat in options)
                ListTile(
                  title: Text(cat),
                  trailing: cat == _selectedCategory
                      ? Icon(Icons.check, color: ctx.appColors.accentPrimary)
                      : null,
                  onTap: () => Navigator.of(ctx).pop(cat),
                ),
            ],
          ),
        );
      },
    );

    if (picked != null && mounted) {
      setState(() => _selectedCategory = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final tx = widget.transaction;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tx.displayMerchant,
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        formatShortTimestamp(tx.occurredAt),
                        style: AppTheme.monoStyle(
                          fontSize: 12,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  formatSignedInr(tx.amount, isDebit: tx.isDebit),
                  style: AppTheme.monoStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: tx.isDebit
                        ? colors.textPrimary
                        : colors.semanticCredit,
                  ),
                ),
              ],
            ),
            if (tx.rawSmsMasked.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: colors.bgSubtle,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  tx.rawSmsMasked,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Text(
                  'Suggested:',
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                ActionChip(
                  label: Text(_selectedCategory),
                  avatar: Icon(
                    Icons.label_outline,
                    size: 16,
                    color: colors.accentPrimary,
                  ),
                  onPressed: _pickCategory,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: _quickTags.map((tag) {
                final selected = _selectedTags.contains(tag);
                return FilterChip(
                  label: Text(tag),
                  selected: selected,
                  onSelected: (value) {
                    setState(() {
                      if (value) {
                        _selectedTags.add(tag);
                      } else {
                        _selectedTags.remove(tag);
                      }
                    });
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _noteController,
              decoration: const InputDecoration(
                hintText: 'Add a note (e.g. Dinner with friends, split later)',
              ),
              minLines: 1,
              maxLines: 2,
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _error!,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.semanticDebit,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            ElevatedButton(
              onPressed: _saving ? null : _saveContext,
              child: Text(_saving ? 'Saving...' : 'Save Context'),
            ),
          ],
        ),
      ),
    );
  }
}
