import mongoose from "mongoose";
import {
  Transaction,
  type ITransaction,
  type TransactionDocument,
} from "../models/Transaction.js";

export const MONTH_REGEX = /^\d{4}-(0[1-9]|1[0-2])$/;

export interface CategoryBreakdownItem {
  category: string;
  amount: number;
  count: number;
}

export interface DailySeriesItem {
  date: string;
  debit: number;
  credit: number;
}

export interface MerchantAggregateItem {
  merchant: string;
  amount: number;
  count: number;
}

export interface MonthlyAggregates {
  month: string;
  totalSpend: number;
  totalCredit: number;
  needsContextCount: number;
  categoryBreakdown: CategoryBreakdownItem[];
  dailySeries: DailySeriesItem[];
  topMerchants: MerchantAggregateItem[];
  topIncomeSources: MerchantAggregateItem[];
}

export interface RunRateForecast {
  projectedSpend: number;
  currentSpend: number;
  daysElapsed: number;
  daysInMonth: number;
  method: "run_rate_fallback";
}

export function getDefaultMonth(): string {
  return new Date().toISOString().slice(0, 7);
}

export function getMonthBounds(month: string): {
  start: Date;
  end: Date;
  year: number;
  monthIndex: number;
  daysInMonth: number;
} {
  const [yearStr, monthStr] = month.split("-");
  const year = Number(yearStr);
  const monthIndex = Number(monthStr) - 1;
  const start = new Date(Date.UTC(year, monthIndex, 1, 0, 0, 0, 0));
  const end = new Date(Date.UTC(year, monthIndex + 1, 1, 0, 0, 0, 0));
  const daysInMonth = new Date(Date.UTC(year, monthIndex + 1, 0)).getUTCDate();
  return { start, end, year, monthIndex, daysInMonth };
}

/**
 * Computes deterministic MongoDB aggregations for a user's transactions in a given YYYY-MM month.
 */
export async function computeMonthlyAggregates(
  userId: string,
  month: string
): Promise<MonthlyAggregates> {
  const { start, end } = getMonthBounds(month);
  const userObjectId = new mongoose.Types.ObjectId(userId);

  const [result] = await Transaction.aggregate<{
    totals: Array<{
      totalSpend: number;
      totalCredit: number;
      needsContextCount: number;
    }>;
    categoryBreakdown: CategoryBreakdownItem[];
    dailySeries: DailySeriesItem[];
    topMerchants: MerchantAggregateItem[];
    topIncomeSources: MerchantAggregateItem[];
  }>([
    {
      $match: {
        userId: userObjectId,
        occurredAt: { $gte: start, $lt: end },
      },
    },
    {
      $facet: {
        totals: [
          {
            $group: {
              _id: null,
              totalSpend: {
                $sum: {
                  $cond: [{ $eq: ["$direction", "debit"] }, "$amount", 0],
                },
              },
              totalCredit: {
                $sum: {
                  $cond: [{ $eq: ["$direction", "credit"] }, "$amount", 0],
                },
              },
              needsContextCount: {
                $sum: {
                  $cond: [{ $eq: ["$status", "needs_context"] }, 1, 0],
                },
              },
            },
          },
        ],
        categoryBreakdown: [
          { $match: { direction: "debit" } },
          {
            $group: {
              _id: "$category",
              amount: { $sum: "$amount" },
              count: { $sum: 1 },
            },
          },
          {
            $project: {
              _id: 0,
              category: "$_id",
              amount: 1,
              count: 1,
            },
          },
          { $sort: { amount: -1, category: 1 } },
        ],
        dailySeries: [
          {
            $group: {
              _id: {
                $dateToString: { format: "%Y-%m-%d", date: "$occurredAt" },
              },
              debit: {
                $sum: {
                  $cond: [{ $eq: ["$direction", "debit"] }, "$amount", 0],
                },
              },
              credit: {
                $sum: {
                  $cond: [{ $eq: ["$direction", "credit"] }, "$amount", 0],
                },
              },
            },
          },
          {
            $project: {
              _id: 0,
              date: "$_id",
              debit: 1,
              credit: 1,
            },
          },
          { $sort: { date: 1 } },
        ],
        topMerchants: [
          { $match: { direction: "debit" } },
          {
            $group: {
              _id: "$merchantNormalized",
              amount: { $sum: "$amount" },
              count: { $sum: 1 },
            },
          },
          {
            $project: {
              _id: 0,
              merchant: "$_id",
              amount: 1,
              count: 1,
            },
          },
          { $sort: { amount: -1, merchant: 1 } },
          { $limit: 5 },
        ],
        topIncomeSources: [
          { $match: { direction: "credit" } },
          {
            $group: {
              _id: "$merchantNormalized",
              amount: { $sum: "$amount" },
              count: { $sum: 1 },
            },
          },
          {
            $project: {
              _id: 0,
              merchant: "$_id",
              amount: 1,
              count: 1,
            },
          },
          { $sort: { amount: -1, merchant: 1 } },
          { $limit: 5 },
        ],
      },
    },
  ]);

  const totals = result?.totals[0];
  return {
    month,
    totalSpend: totals?.totalSpend ?? 0,
    totalCredit: totals?.totalCredit ?? 0,
    needsContextCount: totals?.needsContextCount ?? 0,
    categoryBreakdown: result?.categoryBreakdown ?? [],
    dailySeries: result?.dailySeries ?? [],
    topMerchants: result?.topMerchants ?? [],
    topIncomeSources: result?.topIncomeSources ?? [],
  };
}

/**
 * Computes a local daily run-rate forecast when the Python AI service is offline.
 */
export function computeRunRateForecast(
  month: string,
  totalSpend: number
): RunRateForecast {
  const { daysInMonth } = getMonthBounds(month);
  const currentMonth = getDefaultMonth();

  let daysElapsed = daysInMonth;
  if (month === currentMonth) {
    daysElapsed = Math.max(1, new Date().getUTCDate());
  } else if (month > currentMonth) {
    daysElapsed = 1;
  }

  const projectedSpend = Number(
    ((totalSpend / daysElapsed) * daysInMonth).toFixed(2)
  );

  return {
    projectedSpend,
    currentSpend: totalSpend,
    daysElapsed,
    daysInMonth,
    method: "run_rate_fallback",
  };
}

export interface MonthlyTrendItem {
  month: string;
  totalSpend: number;
  totalCredit: number;
  txCount: number;
}

export interface WeeklyBreakdownItem {
  weekLabel: string;
  startDay: number;
  endDay: number;
  totalSpend: number;
  totalCredit: number;
  txCount: number;
}

export interface WeekdayBreakdownItem {
  day: string;
  totalSpend: number;
  totalCredit: number;
  count: number;
}

export interface HeatmapDayItem {
  date: string;
  day: number;
  weekday: number; // 0 = Mon .. 6 = Sun
  debit: number;
  credit: number;
  count: number;
}

export interface AnalyticsTrendsResult {
  month: string;
  totalSpend: number;
  totalCredit: number;
  savingsRate: number;
  activeSpendDays: number;
  categoryBreakdown: CategoryBreakdownItem[];
  monthlyTrend: MonthlyTrendItem[];
  weeklyBreakdown: WeeklyBreakdownItem[];
  weekdayBreakdown: WeekdayBreakdownItem[];
  dailyHeatmap: HeatmapDayItem[];
}

/**
 * Computes multi-month trends, weekly breakdown, weekday patterns, and a full-month daily heatmap.
 */
export async function computeAnalyticsTrends(
  userId: string,
  month: string,
  monthsCount = 6
): Promise<AnalyticsTrendsResult> {
  const safeMonths = Math.max(1, Math.min(12, Math.trunc(monthsCount)));
  const { start: targetStart, end: targetEnd, year, monthIndex, daysInMonth } =
    getMonthBounds(month);

  const monthKeys: string[] = [];
  for (let i = safeMonths - 1; i >= 0; i--) {
    const d = new Date(Date.UTC(year, monthIndex - i, 1));
    monthKeys.push(d.toISOString().slice(0, 7));
  }
  const oldestStart = getMonthBounds(monthKeys[0]).start;

  const userObjectId = new mongoose.Types.ObjectId(userId);
  const txs = await Transaction.find(
    {
      userId: userObjectId,
      occurredAt: { $gte: oldestStart, $lt: targetEnd },
    },
    { direction: 1, amount: 1, category: 1, occurredAt: 1 }
  ).lean();

  const monthTotals = new Map<
    string,
    { totalSpend: number; totalCredit: number; txCount: number }
  >();
  for (const key of monthKeys) {
    monthTotals.set(key, { totalSpend: 0, totalCredit: 0, txCount: 0 });
  }

  const catMap = new Map<string, { amount: number; count: number }>();
  const dayMap = new Map<
    number,
    { debit: number; credit: number; count: number }
  >();
  for (let d = 1; d <= daysInMonth; d++) {
    dayMap.set(d, { debit: 0, credit: 0, count: 0 });
  }

  const weekdayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
  const weekdayMap = weekdayNames.map((day) => ({
    day,
    totalSpend: 0,
    totalCredit: 0,
    count: 0,
  }));

  const weekBuckets: Array<{
    weekLabel: string;
    startDay: number;
    endDay: number;
    totalSpend: number;
    totalCredit: number;
    txCount: number;
  }> = [
    { weekLabel: "W1 (1-7)", startDay: 1, endDay: 7, totalSpend: 0, totalCredit: 0, txCount: 0 },
    { weekLabel: "W2 (8-14)", startDay: 8, endDay: 14, totalSpend: 0, totalCredit: 0, txCount: 0 },
    { weekLabel: "W3 (15-21)", startDay: 15, endDay: 21, totalSpend: 0, totalCredit: 0, txCount: 0 },
    { weekLabel: "W4 (22-28)", startDay: 22, endDay: 28, totalSpend: 0, totalCredit: 0, txCount: 0 },
  ];
  if (daysInMonth > 28) {
    weekBuckets.push({
      weekLabel: `W5 (29-${daysInMonth})`,
      startDay: 29,
      endDay: daysInMonth,
      totalSpend: 0,
      totalCredit: 0,
      txCount: 0,
    });
  }

  let totalSpend = 0;
  let totalCredit = 0;

  for (const tx of txs) {
    const dt =
      tx.occurredAt instanceof Date ? tx.occurredAt : new Date(tx.occurredAt);
    const mKey = dt.toISOString().slice(0, 7);
    const amt = Number(tx.amount ?? 0);
    const isCredit = tx.direction === "credit";

    const mRow = monthTotals.get(mKey);
    if (mRow) {
      if (isCredit) mRow.totalCredit += amt;
      else mRow.totalSpend += amt;
      mRow.txCount += 1;
    }

    if (dt >= targetStart && dt < targetEnd) {
      if (isCredit) totalCredit += amt;
      else totalSpend += amt;

      const dayNum = dt.getUTCDate();
      const dayRow = dayMap.get(dayNum);
      if (dayRow) {
        if (isCredit) dayRow.credit += amt;
        else dayRow.debit += amt;
        dayRow.count += 1;
      }

      const weekdayIdx = (dt.getUTCDay() + 6) % 7; // Mon=0..Sun=6
      if (isCredit) weekdayMap[weekdayIdx].totalCredit += amt;
      else weekdayMap[weekdayIdx].totalSpend += amt;
      weekdayMap[weekdayIdx].count += 1;

      const wIdx = Math.min(Math.floor((dayNum - 1) / 7), weekBuckets.length - 1);
      if (isCredit) weekBuckets[wIdx].totalCredit += amt;
      else weekBuckets[wIdx].totalSpend += amt;
      weekBuckets[wIdx].txCount += 1;

      if (!isCredit) {
        const cat = tx.category || "Uncategorized";
        const cRow = catMap.get(cat) ?? { amount: 0, count: 0 };
        cRow.amount += amt;
        cRow.count += 1;
        catMap.set(cat, cRow);
      }
    }
  }

  const dailyHeatmap: HeatmapDayItem[] = [];
  let activeSpendDays = 0;
  for (let d = 1; d <= daysInMonth; d++) {
    const dt = new Date(Date.UTC(year, monthIndex, d));
    const row = dayMap.get(d)!;
    if (row.debit > 0) activeSpendDays += 1;
    dailyHeatmap.push({
      date: dt.toISOString().slice(0, 10),
      day: d,
      weekday: (dt.getUTCDay() + 6) % 7,
      debit: Number(row.debit.toFixed(2)),
      credit: Number(row.credit.toFixed(2)),
      count: row.count,
    });
  }

  const round2 = (n: number) => Number(n.toFixed(2));
  const categoryBreakdown: CategoryBreakdownItem[] = Array.from(catMap.entries())
    .map(([category, v]) => ({
      category,
      amount: round2(v.amount),
      count: v.count,
    }))
    .sort((a, b) => b.amount - a.amount);

  const monthlyTrend: MonthlyTrendItem[] = monthKeys.map((m) => {
    const v = monthTotals.get(m)!;
    return {
      month: m,
      totalSpend: round2(v.totalSpend),
      totalCredit: round2(v.totalCredit),
      txCount: v.txCount,
    };
  });

  const weeklyBreakdown: WeeklyBreakdownItem[] = weekBuckets.map((w) => ({
    ...w,
    totalSpend: round2(w.totalSpend),
    totalCredit: round2(w.totalCredit),
  }));

  const weekdayBreakdown: WeekdayBreakdownItem[] = weekdayMap.map((w) => ({
    ...w,
    totalSpend: round2(w.totalSpend),
    totalCredit: round2(w.totalCredit),
  }));

  const savingsRate =
    totalCredit > 0
      ? Number((((totalCredit - totalSpend) / totalCredit) * 100).toFixed(1))
      : 0;

  return {
    month,
    totalSpend: round2(totalSpend),
    totalCredit: round2(totalCredit),
    savingsRate,
    activeSpendDays,
    categoryBreakdown,
    monthlyTrend,
    weeklyBreakdown,
    weekdayBreakdown,
    dailyHeatmap,
  };
}

/**
 * Serializes a Transaction document or lean object for AI service payloads and API responses.
 */
export function serializeTransaction(
  tx: TransactionDocument | (ITransaction & { _id: mongoose.Types.ObjectId })
): Record<string, unknown> {
  const obj: ITransaction & { _id: mongoose.Types.ObjectId } =
    typeof (tx as TransactionDocument).toObject === "function"
      ? (tx as TransactionDocument).toObject()
      : tx;

  return {
    id: String(obj._id),
    userId: String(obj.userId),
    accountId: obj.accountId ? String(obj.accountId) : null,
    direction: obj.direction,
    amount: obj.amount,
    currency: obj.currency,
    merchantRaw: obj.merchantRaw,
    merchantNormalized: obj.merchantNormalized,
    refId: obj.refId ?? null,
    dedupeKey: obj.dedupeKey,
    occurredAt:
      obj.occurredAt instanceof Date
        ? obj.occurredAt.toISOString()
        : obj.occurredAt,
    source: obj.source,
    rawSmsMasked: obj.rawSmsMasked,
    rawSmsBalance: obj.rawSmsBalance ?? null,
    category: obj.category,
    categorySource: obj.categorySource,
    categoryConfidence: obj.categoryConfidence,
    status: obj.status,
    userContext: obj.userContext,
    isAnomaly: obj.isAnomaly,
    anomalyReason: obj.anomalyReason ?? null,
    createdAt: obj.createdAt,
    updatedAt: obj.updatedAt,
  };
}
