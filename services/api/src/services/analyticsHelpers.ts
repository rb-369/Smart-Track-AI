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
