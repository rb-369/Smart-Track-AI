"use client";

import React, { useCallback, useEffect, useState } from "react";
import { AppShell } from "@/components/AppShell";
import {
  api,
  ApiError,
  type AnalyticsTrendsResponse,
  type HeatmapDayItem,
} from "@/lib/api";

const CHART_PALETTE = [
  "#2B4C7E",
  "#0F8A5F",
  "#D97706",
  "#7C3AED",
  "#DC2626",
  "#0891B2",
  "#DB2777",
  "#4B5563",
];

function formatInr(amount: number): string {
  return new Intl.NumberFormat("en-IN", {
    style: "currency",
    currency: "INR",
    maximumFractionDigits: 2,
  }).format(amount);
}

function shiftMonth(month: string, delta: number): string {
  const [y, m] = month.split("-").map(Number);
  const d = new Date(Date.UTC(y, m - 1 + delta, 1));
  return d.toISOString().slice(0, 7);
}

export default function AnalyticsPage() {
  const [month, setMonth] = useState<string>(() =>
    new Date().toISOString().slice(0, 7)
  );
  const [mode, setMode] = useState<"monthly" | "weekly">("monthly");
  const [data, setData] = useState<AnalyticsTrendsResponse | null>(null);
  const [selectedDay, setSelectedDay] = useState<HeatmapDayItem | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const res = await api.getAnalyticsTrends({ month, months: 6 });
      setData(res);
      setSelectedDay(null);
    } catch (err) {
      setError(
        err instanceof ApiError ? err.message : "Failed to load analytics"
      );
    } finally {
      setLoading(false);
    }
  }, [month]);

  useEffect(() => {
    void load();
  }, [load]);

  const categories = data?.categoryBreakdown ?? [];
  const totalCatSpend = categories.reduce((acc, c) => acc + c.amount, 0);
  const heatmap = data?.dailyHeatmap ?? [];
  const maxHeatDebit = Math.max(1, ...heatmap.map((d) => d.debit));
  const leadingBlanks = heatmap.length > 0 ? heatmap[0].weekday : 0;

  const trendSeries =
    mode === "monthly"
      ? (data?.monthlyTrend ?? []).map((m) => ({
          label: m.month,
          spend: m.totalSpend,
          credit: m.totalCredit,
          sub: `${m.txCount} txns`,
        }))
      : (data?.weeklyBreakdown ?? []).map((w) => ({
          label: w.weekLabel,
          spend: w.totalSpend,
          credit: w.totalCredit,
          sub: `${w.txCount} txns`,
        }));
  const maxTrendVal = Math.max(
    1,
    ...trendSeries.flatMap((t) => [t.spend, t.credit])
  );

  const weekdays = data?.weekdayBreakdown ?? [];
  const maxWeekdaySpend = Math.max(1, ...weekdays.map((w) => w.totalSpend));

  return (
    <AppShell>
      <header className="mb-6 flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-[var(--text-primary)]">
            Analytics
          </h1>
          <p className="mt-1 text-sm text-[var(--text-secondary)]">
            Monthly &amp; weekly trends, category donut, and spending heatmap
          </p>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <div className="flex items-center rounded-lg border border-[var(--border-subtle)] bg-[var(--bg-surface)] px-1 py-0.5 text-xs">
            <button
              type="button"
              onClick={() => setMonth((m) => shiftMonth(m, -1))}
              className="px-2 py-1 text-[var(--text-secondary)] hover:text-[var(--text-primary)]"
              aria-label="Previous month"
            >
              ‹
            </button>
            <span className="px-2 font-mono font-medium text-[var(--text-primary)]">
              {month}
            </span>
            <button
              type="button"
              onClick={() => setMonth((m) => shiftMonth(m, 1))}
              className="px-2 py-1 text-[var(--text-secondary)] hover:text-[var(--text-primary)]"
              aria-label="Next month"
            >
              ›
            </button>
          </div>
          <div className="flex rounded-lg border border-[var(--border-subtle)] bg-[var(--bg-surface)] p-0.5 text-xs">
            <button
              type="button"
              onClick={() => setMode("monthly")}
              className={`rounded-md px-3 py-1 font-medium ${
                mode === "monthly"
                  ? "bg-[var(--accent-primary)] text-white"
                  : "text-[var(--text-secondary)]"
              }`}
            >
              Monthly
            </button>
            <button
              type="button"
              onClick={() => setMode("weekly")}
              className={`rounded-md px-3 py-1 font-medium ${
                mode === "weekly"
                  ? "bg-[var(--accent-primary)] text-white"
                  : "text-[var(--text-secondary)]"
              }`}
            >
              Weekly
            </button>
          </div>
        </div>
      </header>
      {error && (
        <div className="mb-4 rounded-xl border border-red-300 bg-red-50 px-4 py-3 text-sm text-red-700">
          {error}
        </div>
      )}

      {/* KPI Strip */}
      <div className="mb-6 grid grid-cols-2 gap-4 lg:grid-cols-4">
        <div className="rounded-xl border border-[var(--border-subtle)] bg-[var(--bg-surface)] p-4">
          <div className="text-xs font-medium text-[var(--text-secondary)]">
            Month Spend
          </div>
          <div className="mt-1 font-mono text-xl font-semibold text-[var(--text-primary)]">
            {loading ? "—" : formatInr(data?.totalSpend ?? 0)}
          </div>
        </div>
        <div className="rounded-xl border border-[var(--border-subtle)] bg-[var(--bg-surface)] p-4">
          <div className="text-xs font-medium text-[var(--text-secondary)]">
            Month Income
          </div>
          <div className="mt-1 font-mono text-xl font-semibold text-emerald-600">
            {loading ? "—" : formatInr(data?.totalCredit ?? 0)}
          </div>
        </div>
        <div className="rounded-xl border border-[var(--border-subtle)] bg-[var(--bg-surface)] p-4">
          <div className="text-xs font-medium text-[var(--text-secondary)]">
            Savings Rate
          </div>
          <div className="mt-1 font-mono text-xl font-semibold text-[var(--accent-primary)]">
            {loading ? "—" : `${data?.savingsRate ?? 0}%`}
          </div>
        </div>
        <div className="rounded-xl border border-[var(--border-subtle)] bg-[var(--bg-surface)] p-4">
          <div className="text-xs font-medium text-[var(--text-secondary)]">
            Active Spend Days
          </div>
          <div className="mt-1 font-mono text-xl font-semibold text-[var(--text-primary)]">
            {loading ? "—" : `${data?.activeSpendDays ?? 0} days`}
          </div>
        </div>
      </div>

      {/* Category Donut + Spending Heatmap */}
      <div className="mb-6 grid gap-6 lg:grid-cols-2">
        <section className="rounded-xl border border-[var(--border-subtle)] bg-[var(--bg-surface)] p-5">
          <h2 className="text-sm font-semibold text-[var(--text-primary)]">
            Category Share (Donut)
          </h2>
          <p className="mb-4 text-xs text-[var(--text-secondary)]">
            Debit distribution across categories for {month}
          </p>
          {categories.length === 0 ? (
            <div className="py-10 text-center text-sm text-[var(--text-secondary)]">
              No debit spending recorded for {month}.
            </div>
          ) : (
            <div className="flex flex-col items-center gap-6 sm:flex-row">
              <svg
                viewBox="0 0 160 160"
                className="h-44 w-44 shrink-0"
                aria-label="Category spending donut chart"
              >
                {(() => {
                  const radius = 56;
                  const circumference = 2 * Math.PI * radius;
                  let offset = 0;
                  return categories.map((cat, idx) => {
                    const pct = totalCatSpend > 0 ? cat.amount / totalCatSpend : 0;
                    const dash = pct * circumference;
                    const el = (
                      <circle
                        key={cat.category}
                        cx="80"
                        cy="80"
                        r={radius}
                        fill="transparent"
                        stroke={CHART_PALETTE[idx % CHART_PALETTE.length]}
                        strokeWidth="24"
                        strokeDasharray={`${dash} ${circumference - dash}`}
                        strokeDashoffset={-offset}
                        transform="rotate(-90 80 80)"
                      />
                    );
                    offset += dash;
                    return el;
                  });
                })()}
                <text
                  x="80"
                  y="76"
                  textAnchor="middle"
                  className="fill-[var(--text-secondary)] text-[9px]"
                >
                  Total Spend
                </text>
                <text
                  x="80"
                  y="92"
                  textAnchor="middle"
                  className="fill-[var(--text-primary)] font-mono text-[11px] font-semibold"
                >
                  {formatInr(totalCatSpend)}
                </text>
              </svg>

              <div className="w-full space-y-2">
                {categories.map((cat, idx) => {
                  const pct =
                    totalCatSpend > 0
                      ? ((cat.amount / totalCatSpend) * 100).toFixed(1)
                      : "0.0";
                  return (
                    <div
                      key={cat.category}
                      className="flex items-center justify-between text-xs"
                    >
                      <div className="flex items-center gap-2">
                        <span
                          className="h-2.5 w-2.5 rounded-full"
                          style={{
                            backgroundColor:
                              CHART_PALETTE[idx % CHART_PALETTE.length],
                          }}
                        />
                        <span className="font-medium text-[var(--text-primary)]">
                          {cat.category}
                        </span>
                        <span className="text-[var(--text-secondary)]">
                          ({pct}%)
                        </span>
                      </div>
                      <span className="font-mono font-medium text-[var(--text-primary)]">
                        {formatInr(cat.amount)}
                      </span>
                    </div>
                  );
                })}
              </div>
            </div>
          )}
        </section>

        <section className="rounded-xl border border-[var(--border-subtle)] bg-[var(--bg-surface)] p-5">
          <div className="mb-3 flex items-center justify-between">
            <div>
              <h2 className="text-sm font-semibold text-[var(--text-primary)]">
                Daily Spending Heatmap
              </h2>
              <p className="text-xs text-[var(--text-secondary)]">
                Click any day to inspect exact spend & income
              </p>
            </div>
            {selectedDay && (
              <div className="rounded-lg bg-[var(--bg-subtle)] px-2.5 py-1 text-right text-xs">
                <div className="font-mono font-semibold text-[var(--text-primary)]">
                  {selectedDay.date}
                </div>
                <div className="font-mono text-[var(--text-secondary)]">
                  -{formatInr(selectedDay.debit)} · +{formatInr(selectedDay.credit)}
                </div>
              </div>
            )}
          </div>

          <div className="mb-1.5 grid grid-cols-7 gap-1.5 text-center text-[10px] font-medium text-[var(--text-secondary)]">
            {["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].map((d) => (
              <div key={d}>{d}</div>
            ))}
          </div>
          <div className="grid grid-cols-7 gap-1.5">
            {Array.from({ length: leadingBlanks }).map((_, i) => (
              <div key={`blank-${i}`} className="h-9 rounded-md" />
            ))}
            {heatmap.map((cell) => {
              const intensity = cell.debit > 0 ? Math.max(0.2, cell.debit / maxHeatDebit) : 0;
              const isSelected = selectedDay?.date === cell.date;
              return (
                <button
                  key={cell.date}
                  type="button"
                  onClick={() => setSelectedDay(cell)}
                  title={`${cell.date}: Spend ${formatInr(cell.debit)}, Income ${formatInr(cell.credit)}`}
                  style={{
                    backgroundColor:
                      intensity > 0
                        ? `rgba(43, 76, 126, ${intensity.toFixed(2)})`
                        : "var(--bg-subtle)",
                  }}
                  className={`flex h-9 flex-col items-center justify-center rounded-md border text-[11px] font-mono transition ${
                    isSelected
                      ? "border-[var(--accent-primary)] ring-2 ring-[var(--accent-primary)]/40"
                      : "border-transparent"
                  } ${intensity > 0.55 ? "text-white" : "text-[var(--text-primary)]"}`}
                >
                  <span>{cell.day}</span>
                </button>
              );
            })}
          </div>
        </section>
      </div>

      {/* Monthly / Weekly Trend + Day-of-Week Breakdown */}
      <div className="grid gap-6 lg:grid-cols-2">
        <section className="rounded-xl border border-[var(--border-subtle)] bg-[var(--bg-surface)] p-5">
          <h2 className="text-sm font-semibold text-[var(--text-primary)]">
            {mode === "monthly"
              ? "6-Month Spend vs Income Trend"
              : `Weekly Breakdown (${month})`}
          </h2>
          <p className="mb-4 text-xs text-[var(--text-secondary)]">
            Blue: Spend · Green: Income
          </p>
          <div className="space-y-3">
            {trendSeries.map((item) => {
              const spendPct = Math.round((item.spend / maxTrendVal) * 100);
              const creditPct = Math.round((item.credit / maxTrendVal) * 100);
              return (
                <div key={item.label} className="space-y-1">
                  <div className="flex items-center justify-between text-xs">
                    <span className="font-mono font-medium text-[var(--text-primary)]">
                      {item.label}{" "}
                      <span className="text-[var(--text-secondary)]">
                        ({item.sub})
                      </span>
                    </span>
                    <span className="font-mono text-[var(--text-secondary)]">
                      -{formatInr(item.spend)} / +{formatInr(item.credit)}
                    </span>
                  </div>
                  <div className="flex h-2 gap-1 overflow-hidden rounded-full bg-[var(--bg-subtle)]">
                    <div
                      className="h-full rounded-full bg-[var(--accent-primary)]"
                      style={{ width: `${spendPct}%` }}
                    />
                    <div
                      className="h-full rounded-full bg-emerald-500"
                      style={{ width: `${creditPct}%` }}
                    />
                  </div>
                </div>
              );
            })}
          </div>
        </section>

        <section className="rounded-xl border border-[var(--border-subtle)] bg-[var(--bg-surface)] p-5">
          <h2 className="text-sm font-semibold text-[var(--text-primary)]">
            Spending by Day of Week ({month})
          </h2>
          <p className="mb-4 text-xs text-[var(--text-secondary)]">
            Identifies which weekdays drive your highest spending
          </p>
          <div className="space-y-3">
            {weekdays.map((w) => {
              const pct = Math.round((w.totalSpend / maxWeekdaySpend) * 100);
              return (
                <div key={w.day} className="flex items-center gap-3 text-xs">
                  <span className="w-9 font-mono font-medium text-[var(--text-primary)]">
                    {w.day}
                  </span>
                  <div className="h-3 flex-1 overflow-hidden rounded-full bg-[var(--bg-subtle)]">
                    <div
                      className="h-full rounded-full bg-[var(--accent-primary)]"
                      style={{ width: `${pct}%` }}
                    />
                  </div>
                  <span className="w-24 text-right font-mono text-[var(--text-primary)]">
                    {formatInr(w.totalSpend)}
                  </span>
                </div>
              );
            })}
          </div>
        </section>
      </div>
    </AppShell>
  );
}
