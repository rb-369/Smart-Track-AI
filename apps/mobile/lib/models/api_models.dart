/// Data models for Smart-Track-AI REST API responses.
class TransactionItem {
  const TransactionItem({
    required this.id,
    this.accountId,
    required this.direction,
    required this.amount,
    this.currency = 'INR',
    required this.merchantRaw,
    required this.merchantNormalized,
    this.refId,
    required this.dedupeKey,
    required this.occurredAt,
    this.source = 'bank_sms',
    this.rawSmsMasked = '',
    this.rawSmsBalance,
    required this.category,
    this.categorySource = 'rule',
    this.categoryConfidence = 0.0,
    required this.status,
    this.note = '',
    this.tags = const [],
    this.isAnomaly = false,
    this.anomalyReason,
  });

  final String id;
  final String? accountId;
  final String direction; // 'debit' | 'credit'
  final double amount;
  final String currency;
  final String merchantRaw;
  final String merchantNormalized;
  final String? refId;
  final String dedupeKey;
  final DateTime occurredAt;
  final String source;
  final String rawSmsMasked;
  final double? rawSmsBalance;
  final String category;
  final String categorySource;
  final double categoryConfidence;
  final String status; // 'needs_context' | 'completed'
  final String note;
  final List<String> tags;
  final bool isAnomaly;
  final String? anomalyReason;

  bool get isDebit => direction == 'debit';
  bool get needsContext => status == 'needs_context';

  String get displayMerchant =>
      merchantNormalized.isNotEmpty ? merchantNormalized : merchantRaw;

  factory TransactionItem.fromJson(Map<String, dynamic> json) {
    final userContext = json['userContext'] is Map<String, dynamic>
        ? json['userContext'] as Map<String, dynamic>
        : const <String, dynamic>{};

    final rawTags = userContext['tags'];
    final tags = rawTags is List
        ? rawTags.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];

    return TransactionItem(
      id: (json['id'] ?? json['_id'] ?? '').toString(),
      accountId: json['accountId']?.toString(),
      direction: (json['direction'] as String?) ?? 'debit',
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      currency: (json['currency'] as String?) ?? 'INR',
      merchantRaw: (json['merchantRaw'] as String?) ?? '',
      merchantNormalized: (json['merchantNormalized'] as String?) ?? '',
      refId: json['refId'] as String?,
      dedupeKey: (json['dedupeKey'] as String?) ?? '',
      occurredAt: DateTime.tryParse((json['occurredAt'] ?? '').toString()) ??
          DateTime.now().toUtc(),
      source: (json['source'] as String?) ?? 'bank_sms',
      rawSmsMasked: (json['rawSmsMasked'] as String?) ?? '',
      rawSmsBalance: (json['rawSmsBalance'] as num?)?.toDouble(),
      category: (json['category'] as String?) ?? 'Other',
      categorySource: (json['categorySource'] as String?) ?? 'rule',
      categoryConfidence:
          (json['categoryConfidence'] as num?)?.toDouble() ?? 0.0,
      status: (json['status'] as String?) ?? 'needs_context',
      note: (userContext['note'] as String?) ?? '',
      tags: tags,
      isAnomaly: (json['isAnomaly'] as bool?) ?? false,
      anomalyReason: json['anomalyReason'] as String?,
    );
  }
}

class TransactionsPage {
  const TransactionsPage({
    required this.transactions,
    required this.needsContextCount,
  });

  final List<TransactionItem> transactions;
  final int needsContextCount;
}

class AccountItem {
  const AccountItem({
    required this.id,
    required this.bankName,
    required this.accountLast4,
    required this.manualBalance,
    this.lastBalanceUpdatedAt,
  });

  final String id;
  final String bankName;
  final String accountLast4;
  final double manualBalance;
  final DateTime? lastBalanceUpdatedAt;

  String get shortLabel => '$bankName •$accountLast4';

  factory AccountItem.fromJson(Map<String, dynamic> json) {
    return AccountItem(
      id: (json['id'] ?? json['_id'] ?? '').toString(),
      bankName: (json['bankName'] as String?) ?? 'Bank',
      accountLast4: (json['accountLast4'] as String?) ?? '0000',
      manualBalance: (json['manualBalance'] as num?)?.toDouble() ?? 0.0,
      lastBalanceUpdatedAt: json['lastBalanceUpdatedAt'] != null
          ? DateTime.tryParse(json['lastBalanceUpdatedAt'].toString())
          : null,
    );
  }
}

class CategoryBreakdownItem {
  const CategoryBreakdownItem({
    required this.category,
    required this.amount,
    required this.count,
  });

  final String category;
  final double amount;
  final int count;

  factory CategoryBreakdownItem.fromJson(Map<String, dynamic> json) {
    return CategoryBreakdownItem(
      category: (json['category'] as String?) ?? 'Other',
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      count: (json['count'] as num?)?.toInt() ?? 0,
    );
  }
}

class ForecastSummary {
  const ForecastSummary({
    required this.projectedSpend,
    required this.currentSpend,
    required this.daysElapsed,
    required this.daysInMonth,
    this.method = 'run_rate_fallback',
  });

  final double projectedSpend;
  final double currentSpend;
  final int daysElapsed;
  final int daysInMonth;
  final String method;

  factory ForecastSummary.fromJson(Map<String, dynamic> json) {
    return ForecastSummary(
      projectedSpend:
          ((json['projectedSpend'] ?? json['projectedTotal']) as num?)
                  ?.toDouble() ??
              0.0,
      currentSpend: (json['currentSpend'] as num?)?.toDouble() ?? 0.0,
      daysElapsed: (json['daysElapsed'] as num?)?.toInt() ?? 1,
      daysInMonth: (json['daysInMonth'] as num?)?.toInt() ?? 30,
      method: (json['method'] as String?) ?? 'run_rate_fallback',
    );
  }
}

class DailySeriesPoint {
  const DailySeriesPoint({
    required this.date,
    required this.debit,
    required this.credit,
  });

  final String date;
  final double debit;
  final double credit;

  factory DailySeriesPoint.fromJson(Map<String, dynamic> json) {
    return DailySeriesPoint(
      date: (json['date'] as String?) ?? '',
      debit: (json['debit'] as num?)?.toDouble() ?? 0.0,
      credit: (json['credit'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class MerchantAggregate {
  const MerchantAggregate({
    required this.merchant,
    required this.amount,
    required this.count,
  });

  final String merchant;
  final double amount;
  final int count;

  factory MerchantAggregate.fromJson(Map<String, dynamic> json) {
    return MerchantAggregate(
      merchant: (json['merchant'] as String?) ?? 'Unknown',
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      count: (json['count'] as num?)?.toInt() ?? 0,
    );
  }
}

class OverviewData {
  const OverviewData({
    required this.month,
    required this.totalSpend,
    required this.totalCredit,
    required this.needsContextCount,
    required this.categoryBreakdown,
    required this.forecast,
    this.dailySeries = const [],
    this.topMerchants = const [],
    this.topIncomeSources = const [],
  });

  final String month;
  final double totalSpend;
  final double totalCredit;
  final int needsContextCount;
  final List<CategoryBreakdownItem> categoryBreakdown;
  final ForecastSummary forecast;
  final List<DailySeriesPoint> dailySeries;
  final List<MerchantAggregate> topMerchants;
  final List<MerchantAggregate> topIncomeSources;

  factory OverviewData.fromJson(Map<String, dynamic> json) {
    final rawBreakdown = json['categoryBreakdown'];
    final breakdown = rawBreakdown is List
        ? rawBreakdown
            .whereType<Map<String, dynamic>>()
            .map(CategoryBreakdownItem.fromJson)
            .toList()
        : const <CategoryBreakdownItem>[];

    final rawForecast = json['forecast'] is Map<String, dynamic>
        ? json['forecast'] as Map<String, dynamic>
        : const <String, dynamic>{};

    final rawDaily = json['dailySeries'];
    final dailySeries = rawDaily is List
        ? rawDaily
            .whereType<Map<String, dynamic>>()
            .map(DailySeriesPoint.fromJson)
            .toList()
        : const <DailySeriesPoint>[];

    final rawMerchants = json['topMerchants'];
    final topMerchants = rawMerchants is List
        ? rawMerchants
            .whereType<Map<String, dynamic>>()
            .map(MerchantAggregate.fromJson)
            .toList()
        : const <MerchantAggregate>[];

    final rawIncome = json['topIncomeSources'];
    final topIncomeSources = rawIncome is List
        ? rawIncome
            .whereType<Map<String, dynamic>>()
            .map(MerchantAggregate.fromJson)
            .toList()
        : const <MerchantAggregate>[];

    return OverviewData(
      month: (json['month'] as String?) ?? '',
      totalSpend: (json['totalSpend'] as num?)?.toDouble() ?? 0.0,
      totalCredit: (json['totalCredit'] as num?)?.toDouble() ?? 0.0,
      needsContextCount: (json['needsContextCount'] as num?)?.toInt() ?? 0,
      categoryBreakdown: breakdown,
      forecast: ForecastSummary.fromJson(rawForecast),
      dailySeries: dailySeries,
      topMerchants: topMerchants,
      topIncomeSources: topIncomeSources,
    );
  }
}

class SubscriptionItem {
  const SubscriptionItem({
    required this.id,
    required this.merchantNormalized,
    required this.averageAmount,
    required this.cadenceDays,
    required this.nextExpectedDate,
    this.confidence = 0.8,
    this.transactionIds = const [],
  });

  final String id;
  final String merchantNormalized;
  final double averageAmount;
  final int cadenceDays;
  final DateTime nextExpectedDate;
  final double confidence;
  final List<String> transactionIds;

  factory SubscriptionItem.fromJson(Map<String, dynamic> json) {
    final rawTxIds = json['transactionIds'];
    final txIds = rawTxIds is List
        ? rawTxIds.map((e) => e.toString()).toList()
        : const <String>[];

    return SubscriptionItem(
      id: (json['id'] ?? json['_id'] ?? '').toString(),
      merchantNormalized: (json['merchantNormalized'] as String?) ?? 'Merchant',
      averageAmount: (json['averageAmount'] as num?)?.toDouble() ?? 0.0,
      cadenceDays: (json['cadenceDays'] as num?)?.toInt() ?? 30,
      nextExpectedDate:
          DateTime.tryParse((json['nextExpectedDate'] ?? '').toString()) ??
              DateTime.now().toUtc(),
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0.8,
      transactionIds: txIds,
    );
  }
}

class InsightItem {
  const InsightItem({
    required this.id,
    required this.type,
    required this.title,
    required this.narrative,
    this.citedTransactionIds = const [],
    this.period = '',
    this.modelName = '',
    this.provider = '',
    required this.createdAt,
  });

  final String id;
  final String type;
  final String title;
  final String narrative;
  final List<String> citedTransactionIds;
  final String period;
  final String modelName;
  final String provider;
  final DateTime createdAt;

  factory InsightItem.fromJson(Map<String, dynamic> json) {
    final rawCited = json['citedTransactionIds'];
    final cited = rawCited is List
        ? rawCited.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];

    return InsightItem(
      id: (json['id'] ?? json['_id'] ?? '').toString(),
      type: (json['type'] as String?) ?? 'qa',
      title: (json['title'] as String?) ?? '',
      narrative: (json['narrative'] as String?) ?? '',
      citedTransactionIds: cited,
      period: (json['period'] as String?) ?? '',
      modelName: (json['modelName'] as String?) ?? '',
      provider: (json['provider'] as String?) ?? '',
      createdAt: DateTime.tryParse((json['createdAt'] ?? '').toString()) ??
          DateTime.now().toUtc(),
    );
  }
}

class AskInsightResult {
  const AskInsightResult({
    required this.insight,
    required this.answer,
    required this.citedTransactionIds,
    this.modelName = '',
    this.provider = '',
  });

  final InsightItem insight;
  final String answer;
  final List<String> citedTransactionIds;
  final String modelName;
  final String provider;
}

class MonthlyTrendItem {
  const MonthlyTrendItem({
    required this.month,
    required this.totalSpend,
    required this.totalCredit,
    required this.txCount,
  });

  final String month;
  final double totalSpend;
  final double totalCredit;
  final int txCount;

  factory MonthlyTrendItem.fromJson(Map<String, dynamic> json) {
    return MonthlyTrendItem(
      month: (json['month'] as String?) ?? '',
      totalSpend: (json['totalSpend'] as num?)?.toDouble() ?? 0,
      totalCredit: (json['totalCredit'] as num?)?.toDouble() ?? 0,
      txCount: (json['txCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class WeeklyBreakdownItem {
  const WeeklyBreakdownItem({
    required this.weekLabel,
    required this.startDay,
    required this.endDay,
    required this.totalSpend,
    required this.totalCredit,
    required this.txCount,
  });

  final String weekLabel;
  final int startDay;
  final int endDay;
  final double totalSpend;
  final double totalCredit;
  final int txCount;

  factory WeeklyBreakdownItem.fromJson(Map<String, dynamic> json) {
    return WeeklyBreakdownItem(
      weekLabel: (json['weekLabel'] as String?) ?? '',
      startDay: (json['startDay'] as num?)?.toInt() ?? 1,
      endDay: (json['endDay'] as num?)?.toInt() ?? 7,
      totalSpend: (json['totalSpend'] as num?)?.toDouble() ?? 0,
      totalCredit: (json['totalCredit'] as num?)?.toDouble() ?? 0,
      txCount: (json['txCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class WeekdayBreakdownItem {
  const WeekdayBreakdownItem({
    required this.day,
    required this.totalSpend,
    required this.totalCredit,
    required this.count,
  });

  final String day;
  final double totalSpend;
  final double totalCredit;
  final int count;

  factory WeekdayBreakdownItem.fromJson(Map<String, dynamic> json) {
    return WeekdayBreakdownItem(
      day: (json['day'] as String?) ?? '',
      totalSpend: (json['totalSpend'] as num?)?.toDouble() ?? 0,
      totalCredit: (json['totalCredit'] as num?)?.toDouble() ?? 0,
      count: (json['count'] as num?)?.toInt() ?? 0,
    );
  }
}

class HeatmapDayItem {
  const HeatmapDayItem({
    required this.date,
    required this.day,
    required this.weekday,
    required this.debit,
    required this.credit,
    required this.count,
  });

  final String date;
  final int day;
  final int weekday;
  final double debit;
  final double credit;
  final int count;

  factory HeatmapDayItem.fromJson(Map<String, dynamic> json) {
    return HeatmapDayItem(
      date: (json['date'] as String?) ?? '',
      day: (json['day'] as num?)?.toInt() ?? 1,
      weekday: (json['weekday'] as num?)?.toInt() ?? 0,
      debit: (json['debit'] as num?)?.toDouble() ?? 0,
      credit: (json['credit'] as num?)?.toDouble() ?? 0,
      count: (json['count'] as num?)?.toInt() ?? 0,
    );
  }
}

class AnalyticsTrendsData {
  const AnalyticsTrendsData({
    required this.month,
    required this.totalSpend,
    required this.totalCredit,
    required this.savingsRate,
    required this.activeSpendDays,
    required this.categoryBreakdown,
    required this.monthlyTrend,
    required this.weeklyBreakdown,
    required this.weekdayBreakdown,
    required this.dailyHeatmap,
  });

  final String month;
  final double totalSpend;
  final double totalCredit;
  final double savingsRate;
  final int activeSpendDays;
  final List<CategoryBreakdownItem> categoryBreakdown;
  final List<MonthlyTrendItem> monthlyTrend;
  final List<WeeklyBreakdownItem> weeklyBreakdown;
  final List<WeekdayBreakdownItem> weekdayBreakdown;
  final List<HeatmapDayItem> dailyHeatmap;

  factory AnalyticsTrendsData.fromJson(Map<String, dynamic> json) {
    final cats = (json['categoryBreakdown'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(CategoryBreakdownItem.fromJson)
        .toList();
    final mTrend = (json['monthlyTrend'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(MonthlyTrendItem.fromJson)
        .toList();
    final wTrend = (json['weeklyBreakdown'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(WeeklyBreakdownItem.fromJson)
        .toList();
    final wdTrend = (json['weekdayBreakdown'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(WeekdayBreakdownItem.fromJson)
        .toList();
    final heat = (json['dailyHeatmap'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(HeatmapDayItem.fromJson)
        .toList();

    return AnalyticsTrendsData(
      month: (json['month'] as String?) ?? '',
      totalSpend: (json['totalSpend'] as num?)?.toDouble() ?? 0,
      totalCredit: (json['totalCredit'] as num?)?.toDouble() ?? 0,
      savingsRate: (json['savingsRate'] as num?)?.toDouble() ?? 0,
      activeSpendDays: (json['activeSpendDays'] as num?)?.toInt() ?? 0,
      categoryBreakdown: cats,
      monthlyTrend: mTrend,
      weeklyBreakdown: wTrend,
      weekdayBreakdown: wdTrend,
      dailyHeatmap: heat,
    );
  }
}
