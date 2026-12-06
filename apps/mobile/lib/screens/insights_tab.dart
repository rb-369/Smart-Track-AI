import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// Insights tab: Flagged Anomalies, Detected Recurring Subscriptions,
/// and Explainable AI Q&A with grounded citation pills.
class InsightsTab extends StatefulWidget {
  const InsightsTab({
    super.key,
    required this.apiClient,
    this.refreshSignal = 0,
  });

  final ApiClient apiClient;
  final int refreshSignal;

  @override
  State<InsightsTab> createState() => _InsightsTabState();
}

class _InsightsTabState extends State<InsightsTab> {
  final TextEditingController _questionController = TextEditingController();

  List<TransactionItem> _anomalies = const [];
  List<SubscriptionItem> _subscriptions = const [];
  List<InsightItem> _insights = const [];
  bool _loading = true;
  bool _asking = false;
  String? _error;
  String? _askError;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void didUpdateWidget(covariant InsightsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      _loadData();
    }
  }

  @override
  void dispose() {
    _questionController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        widget.apiClient.fetchAnomalies(),
        widget.apiClient.fetchSubscriptions(),
        widget.apiClient.fetchInsights(),
      ]);
      if (!mounted) return;
      setState(() {
        _anomalies = results[0] as List<TransactionItem>;
        _subscriptions = results[1] as List<SubscriptionItem>;
        _insights = results[2] as List<InsightItem>;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Unable to load insights';
        _loading = false;
      });
    }
  }

  Future<void> _submitQuestion() async {
    final question = _questionController.text.trim();
    if (question.isEmpty || _asking) return;

    setState(() {
      _asking = true;
      _askError = null;
    });

    try {
      final result = await widget.apiClient.askInsight(question);
      if (!mounted) return;
      _questionController.clear();
      setState(() {
        _insights = [result.insight, ..._insights];
        _asking = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _asking = false;
        _askError = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _asking = false;
        _askError = 'Failed to get AI insight';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    if (_loading &&
        _anomalies.isEmpty &&
        _subscriptions.isEmpty &&
        _insights.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null &&
        _anomalies.isEmpty &&
        _subscriptions.isEmpty &&
        _insights.isEmpty) {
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

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Text(
            'Ask AI Ledger',
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.md),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _questionController,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _submitQuestion(),
                    decoration: const InputDecoration(
                      hintText: 'Why did my spending jump this month?',
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      for (final prompt in const [
                        'Top spending category?',
                        'Projected spend this month?',
                        'Who sent me money?',
                        'Recurring charges?',
                      ])
                        ActionChip(
                          label: Text(
                            prompt,
                            style: textTheme.labelSmall,
                          ),
                          onPressed: _asking
                              ? null
                              : () {
                                  _questionController.text = prompt;
                                  _submitQuestion();
                                },
                        ),
                    ],
                  ),
                  if (_askError != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      _askError!,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.semanticDebit,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  ElevatedButton.icon(
                    onPressed: _asking ? null : _submitQuestion,
                    icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                    label: Text(_asking ? 'Analyzing...' : 'Ask AI'),
                  ),
                ],
              ),
            ),
          ),
          if (_insights.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            for (final insight in _insights) ...[
              _AiInsightCard(insight: insight),
              const SizedBox(height: AppSpacing.md),
            ],
          ],
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Flagged Anomalies',
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.md),
          if (_anomalies.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text(
                  'No unusual spending anomalies flagged.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
            )
          else
            for (final tx in _anomalies) ...[
              _AnomalyCard(transaction: tx),
              const SizedBox(height: AppSpacing.sm),
            ],
          const SizedBox(height: AppSpacing.xl),
          Text(
            'Detected Recurring Subscriptions',
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.md),
          if (_subscriptions.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text(
                  'No recurring subscriptions detected yet.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
            )
          else
            Card(
              child: Column(
                children: [
                  for (var i = 0; i < _subscriptions.length; i++) ...[
                    if (i > 0) const Divider(),
                    _SubscriptionRow(subscription: _subscriptions[i]),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _AiInsightCard extends StatelessWidget {
  const _AiInsightCard({required this.insight});

  final InsightItem insight;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final count = insight.citedTransactionIds.length;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (insight.title.isNotEmpty) ...[
              Text(
                insight.title,
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            Text(
              insight.narrative,
              style: textTheme.bodyMedium?.copyWith(height: 1.45),
            ),
            const SizedBox(height: AppSpacing.md),
            const Divider(),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Text(
                  'Grounded in $count ${count == 1 ? 'transaction' : 'transactions'}',
                  style: AppTheme.monoStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: colors.accentPrimary,
                  ),
                ),
                if (insight.modelName.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: colors.bgSubtle,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colors.borderSubtle),
                    ),
                    child: Text(
                      insight.provider.isNotEmpty
                          ? '${insight.modelName} · ${insight.provider}'
                          : insight.modelName,
                      style: AppTheme.monoStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
            if (insight.citedTransactionIds.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: insight.citedTransactionIds.map((id) {
                  final shortId = id.length > 6
                      ? id.substring(id.length - 6)
                      : id;
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: colors.bgSubtle,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colors.borderSubtle),
                    ),
                    child: Text(
                      'tx •$shortId',
                      style: AppTheme.monoStyle(
                        fontSize: 11,
                        color: colors.textSecondary,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AnomalyCard extends StatelessWidget {
  const _AnomalyCard({required this.transaction});

  final TransactionItem transaction;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: colors.semanticWarning,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Flexible(
                        child: Text(
                          transaction.displayMerchant,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  formatSignedInr(
                    transaction.amount,
                    isDebit: transaction.isDebit,
                  ),
                  style: AppTheme.monoStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: colors.semanticDebit,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              transaction.anomalyReason?.isNotEmpty == true
                  ? transaction.anomalyReason!
                  : 'Unusual spending detected',
              style: textTheme.bodySmall?.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SubscriptionRow extends StatelessWidget {
  const _SubscriptionRow({required this.subscription});

  final SubscriptionItem subscription;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  subscription.merchantNormalized,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Next: ${formatDayMonth(subscription.nextExpectedDate)} · every ${subscription.cadenceDays}d',
                  style: AppTheme.monoStyle(
                    fontSize: 11,
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Text(
            formatInr(subscription.averageAmount),
            style: AppTheme.monoStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
