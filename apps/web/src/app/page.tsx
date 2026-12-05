"use client";

import Link from "next/link";
import React, { useCallback, useEffect, useState } from "react";
import { AppShell } from "@/components/AppShell";
import {
  api,
  ApiError,
  type OverviewResponse,
  type Transaction,
} from "@/lib/api";
import { useAuth } from "@/lib/auth";
import {
  formatCurrency,
  formatDateTime,
  formatShortDate,
  getCurrentMonth,
} from "@/lib/format";

function OverviewSkeleton() {
  return (
    <div className="space-y-6 animate-pulse">
      <div className="grid grid-cols-1 gap-4 md:grid-cols-3">
        {[0, 1, 2].map((i) => (
          <div
            key={i}
            className="h-36 rounded-2xl border p-5"
            style={{
              backgroundColor: "var(--bg-surface)",
              borderColor: "var(--border-subtle)",
            }}
          />
        ))}
      </div>
      <div className="grid grid-cols-1 gap-6 lg:grid-cols-5">
        <div
          className="h-72 rounded-2xl border p-5 lg:col-span-3"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        />
        <div
          className="h-72 rounded-2xl border p-5 lg:col-span-2"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        />
      </div>
      <div
        className="h-64 rounded-2xl border p-5"
        style={{
          backgroundColor: "var(--bg-surface)",
          borderColor: "var(--border-subtle)",
        }}
      />
    </div>
  );
}

export default function OverviewPage() {
  const { user } = useAuth();
  const [month, setMonth] = useState<string>(getCurrentMonth);
  const [overview, setOverview] = useState<OverviewResponse | null>(null);
  const [recentTransactions, setRecentTransactions] = useState<Transaction[]>(
    []
  );
  const [loading, setLoading] = useState<boolean>(true);
  const [error, setError] = useState<string | null>(null);

  const currency = user?.currency || "INR";

  const loadData = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const [ov, txRes] = await Promise.all([
        api.getOverview(month),
        api.listTransactions({ limit: 8, offset: 0 }),
      ]);
      setOverview(ov);
      setRecentTransactions(txRes.transactions);
    } catch (err) {
      if (err instanceof ApiError) {
        setError(err.message);
      } else {
        setError("Failed to load overview analytics.");
      }
    } finally {
      setLoading(false);
    }
  }, [month]);

  useEffect(() => {
    if (user) {
      void loadData();
    }
  }, [user, loadData]);

  const projected =
    overview?.forecast?.projectedSpend ??
    overview?.forecast?.projectedTotal ??
    0;
  const totalSpend = overview?.totalSpend ?? 0;
  const spendRatio =
    projected > 0 ? Math.min(100, Math.round((totalSpend / projected) * 100)) : 0;

  const maxDailyDebit = Math.max(
    1,
    ...(overview?.dailySeries?.map((d) => d.debit) ?? [0])
  );

  const hasData =
    overview &&
    (overview.totalSpend > 0 ||
      overview.totalCredit > 0 ||
      overview.dailySeries.length > 0 ||
      recentTransactions.length > 0);

  return (
    <AppShell needsContextCount={overview?.needsContextCount}>
      {/* Header */}
      <div className="mb-6 flex flex-col gap-3 sm:flex-row sm:items-end sm:justify-between">
        <div>
          <p
            className="text-xs font-medium uppercase tracking-wider"
            style={{ color: "var(--text-secondary)" }}
          >
            Financial Overview
          </p>
          <h1 className="mt-1 text-2xl font-semibold tracking-tight sm:text-3xl">
            {user ? `Welcome back, ${user.name.split(" ")[0]}` : "Overview"}
          </h1>
        </div>

        <div className="flex items-center gap-2">
          <label
            htmlFor="month-select"
            className="text-xs font-medium"
            style={{ color: "var(--text-secondary)" }}
          >
            Period
          </label>
          <input
            id="month-select"
            type="month"
            value={month}
            onChange={(e) => {
              if (e.target.value) setMonth(e.target.value);
            }}
            className="tabular-nums rounded-xl border px-3 py-1.5 text-sm outline-none"
            style={{
              borderColor: "var(--border-subtle)",
              backgroundColor: "var(--bg-surface)",
              color: "var(--text-primary)",
            }}
          />
        </div>
      </div>

      {loading ? (
        <OverviewSkeleton />
      ) : error ? (
        <div
          className="rounded-2xl border p-8 text-center"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        >
          <p
            className="text-sm font-medium"
            style={{ color: "var(--semantic-debit)" }}
          >
            {error}
          </p>
          <button
            type="button"
            onClick={() => void loadData()}
            className="mt-4 rounded-xl px-4 py-2 text-xs font-semibold text-white"
            style={{ backgroundColor: "var(--accent-primary)" }}
          >
            Retry
          </button>
        </div>
      ) : !hasData ? (
        <div
          className="rounded-2xl border p-10 text-center"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        >
          <p className="text-base font-semibold">No transactions for {month}</p>
          <p
            className="mx-auto mt-2 max-w-md text-sm"
            style={{ color: "var(--text-secondary)" }}
          >
            Sync bank SMS transactions from the mobile app or switch the period
            above to inspect another month.
          </p>
          <Link
            href="/transactions"
            className="mt-5 inline-block rounded-xl px-4 py-2 text-xs font-semibold text-white"
            style={{ backgroundColor: "var(--accent-primary)" }}
          >
            Go to Transactions
          </Link>
        </div>
      ) : (
        <div className="space-y-6">
          {/* Top KPI Row */}
          <div className="grid grid-cols-1 gap-4 md:grid-cols-3">
            {/* Monthly Spend vs Forecast Pace */}
            <div
              className="rounded-2xl border p-5"
              style={{
                backgroundColor: "var(--bg-surface)",
                borderColor: "var(--border-subtle)",
              }}
            >
              <div className="flex items-center justify-between">
                <span
                  className="text-xs font-medium uppercase tracking-wider"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Monthly Spend vs. Pace
                </span>
                <span
                  className="tabular-nums rounded-full px-2 py-0.5 text-[11px] font-medium"
                  style={{
                    backgroundColor: "var(--bg-subtle)",
                    color: "var(--text-secondary)",
                  }}
                >
                  Day {overview.forecast.daysElapsed}/
                  {overview.forecast.daysInMonth}
                </span>
              </div>

              <p className="tabular-nums mt-3 text-2xl font-semibold tracking-tight sm:text-3xl">
                {formatCurrency(totalSpend, currency)}
              </p>

              <div className="mt-4">
                <div
                  className="h-2 w-full overflow-hidden rounded-full"
                  style={{ backgroundColor: "var(--bg-subtle)" }}
                >
                  <div
                    className="h-full rounded-full transition-all"
                    style={{
                      width: `${spendRatio}%`,
                      backgroundColor: "var(--accent-primary)",
                    }}
                  />
                </div>
                <div
                  className="mt-2 flex items-center justify-between text-xs"
                  style={{ color: "var(--text-secondary)" }}
                >
                  <span>Forecast</span>
                  <span className="tabular-nums font-medium">
                    {formatCurrency(projected, currency)}
                  </span>
                </div>
              </div>
            </div>

            {/* Total Credits */}
            <div
              className="rounded-2xl border p-5"
              style={{
                backgroundColor: "var(--bg-surface)",
                borderColor: "var(--border-subtle)",
              }}
            >
              <span
                className="text-xs font-medium uppercase tracking-wider"
                style={{ color: "var(--text-secondary)" }}
              >
                Total Credits
              </span>
              <p
                className="tabular-nums mt-3 text-2xl font-semibold tracking-tight sm:text-3xl"
                style={{ color: "var(--semantic-credit)" }}
              >
                +{formatCurrency(overview.totalCredit, currency)}
              </p>
              <p
                className="mt-4 text-xs"
                style={{ color: "var(--text-secondary)" }}
              >
                Inflows &amp; refunds recorded in{" "}
                <span className="tabular-nums font-medium">{month}</span>
              </p>
            </div>

            {/* Needs Context Inbox Callout */}
            <div
              className="flex flex-col justify-between rounded-2xl border p-5"
              style={{
                backgroundColor: "var(--bg-surface)",
                borderColor:
                  overview.needsContextCount > 0
                    ? "rgba(180, 83, 9, 0.35)"
                    : "var(--border-subtle)",
              }}
            >
              <div>
                <div className="flex items-center justify-between">
                  <span
                    className="text-xs font-medium uppercase tracking-wider"
                    style={{ color: "var(--text-secondary)" }}
                  >
                    Needs Context Inbox
                  </span>
                  {overview.needsContextCount > 0 && (
                    <span
                      className="h-2.5 w-2.5 rounded-full"
                      style={{ backgroundColor: "var(--semantic-warning)" }}
                    />
                  )}
                </div>
                <p
                  className="tabular-nums mt-3 text-2xl font-semibold tracking-tight sm:text-3xl"
                  style={{
                    color:
                      overview.needsContextCount > 0
                        ? "var(--semantic-warning)"
                        : "var(--text-primary)",
                  }}
                >
                  {overview.needsContextCount}
                </p>
                <p
                  className="mt-1 text-xs"
                  style={{ color: "var(--text-secondary)" }}
                >
                  {overview.needsContextCount === 1
                    ? "Transaction awaiting your note or tags"
                    : "Transactions awaiting your note or tags"}
                </p>
              </div>

              <Link
                href="/transactions?status=needs_context"
                className="mt-4 inline-flex items-center gap-1.5 text-xs font-semibold"
                style={{ color: "var(--accent-primary)" }}
              >
                <span>
                  {overview.needsContextCount > 0
                    ? "Review Inbox →"
                    : "Open Transactions →"}
                </span>
              </Link>
            </div>
          </div>

          {/* Middle Row: Daily Spend Trend + Category Breakdown */}
          <div className="grid grid-cols-1 gap-6 lg:grid-cols-5">
            {/* Daily Spend Trend (Clean SVG/CSS Bar Chart) */}
            <section
              aria-label="Daily spend trend"
              className="rounded-2xl border p-5 lg:col-span-3"
              style={{
                backgroundColor: "var(--bg-surface)",
                borderColor: "var(--border-subtle)",
              }}
            >
              <div className="mb-4 flex items-center justify-between">
                <div>
                  <h2 className="text-sm font-semibold tracking-tight">
                    Daily Spend Trend
                  </h2>
                  <p
                    className="text-xs"
                    style={{ color: "var(--text-secondary)" }}
                  >
                    Daily debit outflows across {month}
                  </p>
                </div>
                <span
                  className="tabular-nums text-xs font-medium"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Peak: {formatCurrency(maxDailyDebit, currency)}
                </span>
              </div>

              {overview.dailySeries.length === 0 ? (
                <div
                  className="flex h-48 items-center justify-center text-xs"
                  style={{ color: "var(--text-secondary)" }}
                >
                  No daily spending recorded for this period.
                </div>
              ) : (
                <div className="mt-2">
                  <div className="flex h-48 items-end gap-1.5 overflow-x-auto pt-4 pb-2">
                    {overview.dailySeries.map((day) => {
                      const heightPct = Math.max(
                        4,
                        Math.round((day.debit / maxDailyDebit) * 100)
                      );
                      return (
                        <div
                          key={day.date}
                          className="group relative flex min-w-[14px] flex-1 flex-col items-center justify-end h-full"
                          title={`${formatShortDate(day.date)}: ${formatCurrency(
                            day.debit,
                            currency
                          )}`}
                        >
                          <div
                            className="w-full max-w-[24px] rounded-t-md transition-opacity group-hover:opacity-80"
                            style={{
                              height: `${day.debit > 0 ? heightPct : 2}%`,
                              backgroundColor:
                                day.debit > 0
                                  ? "var(--accent-primary)"
                                  : "var(--border-subtle)",
                            }}
                          />
                        </div>
                      );
                    })}
                  </div>
                  <div
                    className="tabular-nums mt-2 flex items-center justify-between border-t pt-2 text-[11px]"
                    style={{
                      borderColor: "var(--border-subtle)",
                      color: "var(--text-secondary)",
                    }}
                  >
                    <span>
                      {formatShortDate(overview.dailySeries[0].date)}
                    </span>
                    <span>
                      {formatShortDate(
                        overview.dailySeries[overview.dailySeries.length - 1]
                          .date
                      )}
                    </span>
                  </div>
                </div>
              )}
            </section>

            {/* Category Breakdown */}
            <section
              aria-label="Category breakdown"
              className="rounded-2xl border p-5 lg:col-span-2"
              style={{
                backgroundColor: "var(--bg-surface)",
                borderColor: "var(--border-subtle)",
              }}
            >
              <div className="mb-4">
                <h2 className="text-sm font-semibold tracking-tight">
                  Category Breakdown
                </h2>
                <p
                  className="text-xs"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Debit distribution by category
                </p>
              </div>

              {overview.categoryBreakdown.length === 0 ? (
                <div
                  className="flex h-48 items-center justify-center text-xs"
                  style={{ color: "var(--text-secondary)" }}
                >
                  No categorized expenses yet.
                </div>
              ) : (
                <div className="space-y-3.5">
                  {overview.categoryBreakdown.slice(0, 6).map((item) => {
                    const pct =
                      totalSpend > 0
                        ? Math.round((item.amount / totalSpend) * 100)
                        : 0;
                    return (
                      <div key={item.category}>
                        <div className="mb-1 flex items-center justify-between text-xs">
                          <span className="font-medium truncate pr-2">
                            {item.category}{" "}
                            <span
                              className="tabular-nums text-[11px]"
                              style={{ color: "var(--text-secondary)" }}
                            >
                              ({item.count})
                            </span>
                          </span>
                          <span className="tabular-nums shrink-0 font-semibold">
                            {formatCurrency(item.amount, currency)}
                          </span>
                        </div>
                        <div
                          className="h-1.5 w-full overflow-hidden rounded-full"
                          style={{ backgroundColor: "var(--bg-subtle)" }}
                        >
                          <div
                            className="h-full rounded-full"
                            style={{
                              width: `${Math.max(3, pct)}%`,
                              backgroundColor: "var(--accent-primary)",
                            }}
                          />
                        </div>
                      </div>
                    );
                  })}
                </div>
              )}
            </section>
          </div>

          {/* Top Income Senders & Top Spending Merchants */}
          {((overview.topIncomeSources?.length ?? 0) > 0 ||
            (overview.topMerchants?.length ?? 0) > 0) && (
            <div className="grid grid-cols-1 gap-6 lg:grid-cols-2">
              <section
                aria-label="Top income senders"
                className="rounded-2xl border p-5"
                style={{
                  backgroundColor: "var(--bg-surface)",
                  borderColor: "var(--border-subtle)",
                }}
              >
                <h2 className="text-sm font-semibold tracking-tight">
                  Top Income Senders
                </h2>
                <p
                  className="mb-4 text-xs"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Who sent you money in {overview.month}
                </p>
                {(overview.topIncomeSources?.length ?? 0) === 0 ? (
                  <p
                    className="py-4 text-xs"
                    style={{ color: "var(--text-secondary)" }}
                  >
                    No incoming credits recorded for this period.
                  </p>
                ) : (
                  <div className="space-y-3">
                    {overview.topIncomeSources!.map((item) => (
                      <div
                        key={item.merchant}
                        className="flex items-center justify-between text-xs"
                      >
                        <div>
                          <span className="font-medium">{item.merchant}</span>
                          <span
                            className="ml-2"
                            style={{ color: "var(--text-secondary)" }}
                          >
                            ({item.count} {item.count === 1 ? "txn" : "txns"})
                          </span>
                        </div>
                        <span
                          className="tabular-nums font-semibold"
                          style={{ color: "var(--semantic-credit)" }}
                        >
                          +{formatCurrency(item.amount, currency)}
                        </span>
                      </div>
                    ))}
                  </div>
                )}
              </section>

              <section
                aria-label="Top spending merchants"
                className="rounded-2xl border p-5"
                style={{
                  backgroundColor: "var(--bg-surface)",
                  borderColor: "var(--border-subtle)",
                }}
              >
                <h2 className="text-sm font-semibold tracking-tight">
                  Top Spending Merchants
                </h2>
                <p
                  className="mb-4 text-xs"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Highest debit spend in {overview.month}
                </p>
                {(overview.topMerchants?.length ?? 0) === 0 ? (
                  <p
                    className="py-4 text-xs"
                    style={{ color: "var(--text-secondary)" }}
                  >
                    No merchant spend recorded for this period.
                  </p>
                ) : (
                  <div className="space-y-3">
                    {overview.topMerchants!.map((item) => (
                      <div
                        key={item.merchant}
                        className="flex items-center justify-between text-xs"
                      >
                        <div>
                          <span className="font-medium">{item.merchant}</span>
                          <span
                            className="ml-2"
                            style={{ color: "var(--text-secondary)" }}
                          >
                            ({item.count} {item.count === 1 ? "txn" : "txns"})
                          </span>
                        </div>
                        <span className="tabular-nums font-semibold">
                          -{formatCurrency(item.amount, currency)}
                        </span>
                      </div>
                    ))}
                  </div>
                )}
              </section>
            </div>
          )}

          {/* Recent Transactions */}
          <section
            aria-label="Recent transactions"
            className="rounded-2xl border p-5"
            style={{
              backgroundColor: "var(--bg-surface)",
              borderColor: "var(--border-subtle)",
            }}
          >
            <div className="mb-4 flex items-center justify-between">
              <div>
                <h2 className="text-sm font-semibold tracking-tight">
                  Recent Transactions
                </h2>
                <p
                  className="text-xs"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Latest activity across your synced accounts
                </p>
              </div>
              <Link
                href="/transactions"
                className="text-xs font-semibold"
                style={{ color: "var(--accent-primary)" }}
              >
                View all →
              </Link>
            </div>

            {recentTransactions.length === 0 ? (
              <p
                className="py-6 text-center text-xs"
                style={{ color: "var(--text-secondary)" }}
              >
                No recent transactions found.
              </p>
            ) : (
              <div
                className="divide-y"
                style={{ borderColor: "var(--border-subtle)" }}
              >
                {recentTransactions.map((tx) => {
                  const merchant = tx.merchantNormalized || tx.merchantRaw;
                  const monogram = merchant.slice(0, 2).toUpperCase();
                  const isCredit = tx.direction === "credit";
                  const needsContext = tx.status === "needs_context";

                  return (
                    <div
                      key={tx.id}
                      className="flex items-center justify-between gap-3 py-3"
                      style={{ borderColor: "var(--border-subtle)" }}
                    >
                      <div className="flex min-w-0 items-center gap-3">
                        <div
                          className="relative flex h-9 w-9 shrink-0 items-center justify-center rounded-xl text-xs font-semibold"
                          style={{
                            backgroundColor: "var(--bg-subtle)",
                            color: "var(--text-primary)",
                          }}
                        >
                          {monogram}
                          {needsContext && (
                            <span
                              title="Needs context"
                              className="absolute -top-0.5 -right-0.5 h-2.5 w-2.5 rounded-full ring-2"
                              style={{
                                backgroundColor: "var(--semantic-warning)",
                              }}
                            />
                          )}
                        </div>
                        <div className="min-w-0">
                          <p className="truncate text-sm font-medium">
                            {merchant}
                          </p>
                          <div
                            className="mt-0.5 flex flex-wrap items-center gap-2 text-xs"
                            style={{ color: "var(--text-secondary)" }}
                          >
                            <span className="tabular-nums">
                              {formatDateTime(tx.occurredAt)}
                            </span>
                            <span>•</span>
                            <span
                              className="rounded-md px-1.5 py-0.5 text-[11px] font-medium"
                              style={{ backgroundColor: "var(--bg-subtle)" }}
                            >
                              {tx.category}
                            </span>
                          </div>
                        </div>
                      </div>

                      <div className="shrink-0 text-right">
                        <p
                          className="tabular-nums text-sm font-semibold"
                          style={{
                            color: isCredit
                              ? "var(--semantic-credit)"
                              : "var(--text-primary)",
                          }}
                        >
                          {isCredit ? "+" : "-"}
                          {formatCurrency(tx.amount, tx.currency || currency)}
                        </p>
                        {needsContext && (
                          <Link
                            href="/transactions?status=needs_context"
                            className="text-[11px] font-medium"
                            style={{ color: "var(--semantic-warning)" }}
                          >
                            Add context
                          </Link>
                        )}
                      </div>
                    </div>
                  );
                })}
              </div>
            )}
          </section>
        </div>
      )}
    </AppShell>
  );
}
