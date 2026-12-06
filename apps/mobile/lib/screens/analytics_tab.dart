import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

const List<Color> _donutPalette = [
  Color(0xFF2B4C7E),
  Color(0xFF0F8A5F),
  Color(0xFFD97706),
  Color(0xFF7C3AED),
  Color(0xFFB91C1C),
  Color(0xFF0891B2),
  Color(0xFFDB2777),
  Color(0xFF4B5563),
];

/// Analytics tab: Monthly/Weekly toggle, Category Donut Chart, Daily Spending
/// Heatmap, 6-Month Spend vs Income Trend, and Day-of-Week Breakdown.
class AnalyticsTab extends StatefulWidget {
  const AnalyticsTab({
    super.key,
    required this.apiClient,
    this.refreshSignal = 0,
  });

  final ApiClient apiClient;
  final int refreshSignal;

  @override
  State<AnalyticsTab> createState() => _AnalyticsTabState();
}

class _AnalyticsTabState extends State<AnalyticsTab> {
  late String _month;
  bool _weeklyMode = false;
  AnalyticsTrendsData? _data;
  HeatmapDayItem? _selectedDay;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    _load();
  }

  @override
  void didUpdateWidget(covariant AnalyticsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      _load();
    }
  }

  void _shiftMonth(int delta) {
    final parts = _month.split('-');
    final y = int.parse(parts[0]);
    final m = int.parse(parts[1]);
    final d = DateTime.utc(y, m + delta, 1);
    setState(() {
      _month = '${d.year}-${d.month.toString().padLeft(2, '0')}';
    });
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.apiClient.fetchAnalyticsTrends(
        month: _month,
        months: 6,
      );
      if (!mounted) return;
      setState(() {
        _data = res;
        _selectedDay = null;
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
        _error = 'Unable to load analytics';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    if (_loading && _data == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null && _data == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(color: colors.textSecondary),
              ),
              const SizedBox(height: AppSpacing.md),
              OutlinedButton(onPressed: _load, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }

    final data = _data!;
    final categories = data.categoryBreakdown;
    final totalCatSpend =
        categories.fold<double>(0, (sum, item) => sum + item.amount);

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Row(
            children: [
              Container(
                decoration: BoxDecoration(
                  color: colors.bgSurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.borderSubtle),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.chevron_left, size: 18),
                      onPressed: () => _shiftMonth(-1),
                    ),
                    Text(
                      _month,
                      style: AppTheme.monoStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.chevron_right, size: 18),
                      onPressed: () => _shiftMonth(1),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Monthly')),
                  ButtonSegment(value: true, label: Text('Weekly')),
                ],
                selected: {_weeklyMode},
                onSelectionChanged: (s) {
                  setState(() => _weeklyMode = s.first);
                },
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: _KpiMiniCard(
                  label: 'Savings Rate',
                  value: '${data.savingsRate.toStringAsFixed(1)}%',
                  valueColor: colors.accentPrimary,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _KpiMiniCard(
                  label: 'Active Days',
                  value: '${data.activeSpendDays} days',
                  valueColor: colors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          _DonutChartCard(
            month: _month,
            categories: categories,
            totalSpend: totalCatSpend,
          ),
          const SizedBox(height: AppSpacing.lg),
          _HeatmapCard(
            month: _month,
            days: data.dailyHeatmap,
            selectedDay: _selectedDay,
            onSelectDay: (d) => setState(() => _selectedDay = d),
          ),
          const SizedBox(height: AppSpacing.lg),
          _TrendBarsCard(
            title: _weeklyMode
                ? 'Weekly Breakdown ($_month)'
                : '6-Month Spend vs Income',
            items: _weeklyMode
                ? data.weeklyBreakdown
                    .map(
                      (w) => _TrendBarDatum(
                        label: w.weekLabel,
                        spend: w.totalSpend,
                        credit: w.totalCredit,
                      ),
                    )
                    .toList()
                : data.monthlyTrend
                    .map(
                      (m) => _TrendBarDatum(
                        label: m.month,
                        spend: m.totalSpend,
                        credit: m.totalCredit,
                      ),
                    )
                    .toList(),
          ),
          const SizedBox(height: AppSpacing.lg),
          _WeekdayCard(weekdays: data.weekdayBreakdown),
          const SizedBox(height: AppSpacing.xl),
        ],
      ),
    );
  }
}

class _KpiMiniCard extends StatelessWidget {
  const _KpiMiniCard({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: textTheme.labelSmall?.copyWith(color: colors.textSecondary),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: AppTheme.monoStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: valueColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DonutChartCard extends StatelessWidget {
  const _DonutChartCard({
    required this.month,
    required this.categories,
    required this.totalSpend,
  });

  final String month;
  final List<CategoryBreakdownItem> categories;
  final double totalSpend;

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
            Text(
              'Category Share ($month)',
              style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: AppSpacing.md),
            if (categories.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
                child: Text(
                  'No debit spending recorded for $month.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              )
            else
              Row(
                children: [
                  SizedBox(
                    width: 132,
                    height: 132,
                    child: CustomPaint(
                      painter: _DonutPainter(
                        categories: categories,
                        totalSpend: totalSpend,
                        emptyColor: colors.bgSubtle,
                      ),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Total',
                              style: textTheme.labelSmall?.copyWith(
                                color: colors.textSecondary,
                                fontSize: 10,
                              ),
                            ),
                            Text(
                              formatInr(totalSpend),
                              style: AppTheme.monoStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(
                    child: Column(
                      children: [
                        for (var i = 0; i < categories.length; i++) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              children: [
                                Container(
                                  width: 9,
                                  height: 9,
                                  decoration: BoxDecoration(
                                    color:
                                        _donutPalette[i % _donutPalette.length],
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    categories[i].category,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodySmall?.copyWith(
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                Text(
                                  totalSpend > 0
                                      ? '${((categories[i].amount / totalSpend) * 100).toStringAsFixed(0)}%'
                                      : '0%',
                                  style: AppTheme.monoStyle(
                                    fontSize: 11,
                                    color: colors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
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

class _DonutPainter extends CustomPainter {
  const _DonutPainter({
    required this.categories,
    required this.totalSpend,
    required this.emptyColor,
  });

  final List<CategoryBreakdownItem> categories;
  final double totalSpend;
  final Color emptyColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 12;
    final rect = Rect.fromCircle(center: center, radius: radius);
    const strokeWidth = 20.0;

    if (totalSpend <= 0 || categories.isEmpty) {
      final paint = Paint()
        ..color = emptyColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth;
      canvas.drawArc(rect, 0, math.pi * 2, false, paint);
      return;
    }

    var startAngle = -math.pi / 2;
    for (var i = 0; i < categories.length; i++) {
      final sweep = (categories[i].amount / totalSpend) * math.pi * 2;
      final paint = Paint()
        ..color = _donutPalette[i % _donutPalette.length]
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(rect, startAngle, sweep, false, paint);
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) {
    return oldDelegate.totalSpend != totalSpend ||
        oldDelegate.categories != categories;
  }
}

class _HeatmapCard extends StatelessWidget {
  const _HeatmapCard({
    required this.month,
    required this.days,
    required this.selectedDay,
    required this.onSelectDay,
  });

  final String month;
  final List<HeatmapDayItem> days;
  final HeatmapDayItem? selectedDay;
  final ValueChanged<HeatmapDayItem> onSelectDay;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final maxDebit = days.fold<double>(
      1,
      (m, d) => d.debit > m ? d.debit : m,
    );
    final leadingBlanks = days.isNotEmpty ? days.first.weekday : 0;
    const headers = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Daily Spending Heatmap ($month)',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (selectedDay != null)
                  Text(
                    '${selectedDay!.date}: -${formatInr(selectedDay!.debit)}',
                    style: AppTheme.monoStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: colors.accentPrimary,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: headers
                  .map(
                    (h) => Expanded(
                      child: Center(
                        child: Text(
                          h,
                          style: AppTheme.monoStyle(
                            fontSize: 10,
                            color: colors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 6),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: leadingBlanks + days.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
                childAspectRatio: 1.15,
              ),
              itemBuilder: (context, idx) {
                if (idx < leadingBlanks) {
                  return const SizedBox.shrink();
                }
                final item = days[idx - leadingBlanks];
                final intensity = item.debit > 0
                    ? math.max(0.22, item.debit / maxDebit)
                    : 0.0;
                final isSelected = selectedDay?.date == item.date;
                final bg = intensity > 0
                    ? colors.accentPrimary.withValues(alpha: intensity)
                    : colors.bgSubtle;
                return InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => onSelectDay(item),
                  child: Container(
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: isSelected
                            ? colors.textPrimary
                            : Colors.transparent,
                        width: 1.5,
                      ),
                    ),
                    child: Center(
                      child: Text(
                        '${item.day}',
                        style: AppTheme.monoStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: intensity > 0.55
                              ? Colors.white
                              : colors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _TrendBarDatum {
  const _TrendBarDatum({
    required this.label,
    required this.spend,
    required this.credit,
  });

  final String label;
  final double spend;
  final double credit;
}

class _TrendBarsCard extends StatelessWidget {
  const _TrendBarsCard({
    required this.title,
    required this.items,
  });

  final String title;
  final List<_TrendBarDatum> items;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final maxVal = items.fold<double>(
      1,
      (m, e) => math.max(m, math.max(e.spend, e.credit)),
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: AppSpacing.md),
            for (final item in items) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          item.label,
                          style: AppTheme.monoStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '-${formatInr(item.spend)}  +${formatInr(item.credit)}',
                          style: AppTheme.monoStyle(
                            fontSize: 11,
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: (item.spend / maxVal).clamp(0.0, 1.0),
                        minHeight: 6,
                        backgroundColor: colors.bgSubtle,
                        valueColor: AlwaysStoppedAnimation(colors.accentPrimary),
                      ),
                    ),
                    if (item.credit > 0) ...[
                      const SizedBox(height: 2),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: (item.credit / maxVal).clamp(0.0, 1.0),
                          minHeight: 5,
                          backgroundColor: colors.bgSubtle,
                          valueColor:
                              AlwaysStoppedAnimation(colors.semanticCredit),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _WeekdayCard extends StatelessWidget {
  const _WeekdayCard({required this.weekdays});

  final List<WeekdayBreakdownItem> weekdays;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final maxVal = weekdays.fold<double>(
      1,
      (m, w) => w.totalSpend > m ? w.totalSpend : m,
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Spending by Day of Week',
              style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: AppSpacing.md),
            for (final w in weekdays)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 34,
                      child: Text(
                        w.day,
                        style: AppTheme.monoStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: (w.totalSpend / maxVal).clamp(0.0, 1.0),
                          minHeight: 8,
                          backgroundColor: colors.bgSubtle,
                          valueColor:
                              AlwaysStoppedAnimation(colors.accentPrimary),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    SizedBox(
                      width: 72,
                      child: Text(
                        formatInr(w.totalSpend),
                        textAlign: TextAlign.right,
                        style: AppTheme.monoStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
