"use client";

import React, { useCallback, useEffect, useMemo, useState } from "react";
import { AppShell } from "@/components/AppShell";
import {
  api,
  ApiError,
  type SubscriptionItem,
  type Transaction,
} from "@/lib/api";
import { useAuth } from "@/lib/auth";
import { formatCurrency, formatDateTime, formatShortDate } from "@/lib/format";

function formatCadence(cadenceDays: number): string {
  if (cadenceDays >= 25 && cadenceDays <= 35) return "Monthly";
  if (cadenceDays >= 6 && cadenceDays <= 8) return "Weekly";
  if (cadenceDays >= 13 && cadenceDays <= 16) return "Bi-weekly";
  if (cadenceDays >= 85 && cadenceDays <= 95) return "Quarterly";
  if (cadenceDays >= 360 && cadenceDays <= 370) return "Yearly";
  return `Every ${cadenceDays}d`;
}

function SectionSkeleton() {
  return (
    <div className="grid grid-cols-1 gap-4 md:grid-cols-2 animate-pulse">
      {[0, 1].map((i) => (
        <div
          key={i}
          className="h-32 rounded-2xl border p-5"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        />
      ))}
    </div>
  );
}

export default function SubscriptionsPage() {
  const { user } = useAuth();
  const currency = user?.currency || "INR";

  const [subscriptions, setSubscriptions] = useState<SubscriptionItem[]>([]);
  const [anomalies, setAnomalies] = useState<Transaction[]>([]);
  const [loading, setLoading] = useState<boolean>(true);
  const [error, setError] = useState<string | null>(null);

  const loadData = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const [subsRes, anomaliesRes] = await Promise.all([
        api.getSubscriptions(),
        api.getAnomalies(),
      ]);
      setSubscriptions(subsRes.subscriptions);
      setAnomalies(anomaliesRes.anomalies);
    } catch (err) {
      setError(
        err instanceof ApiError
          ? err.message
          : "Failed to load subscriptions and anomalies."
      );
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void loadData();
  }, [loadData]);

  const monthlyRecurringTotal = useMemo(() => {
    return subscriptions.reduce((sum, sub) => {
      if (sub.cadenceDays <= 0) return sum;
      const monthlyEquivalent = (sub.averageAmount * 30) / sub.cadenceDays;
      return sum + monthlyEquivalent;
    }, 0);
  }, [subscriptions]);

  return (
    <AppShell>
      <div className="space-y-8">
        {/* Page Header */}
        <div className="flex flex-col gap-4 sm:flex-row sm:items-end sm:justify-between">
          <div>
            <p
              className="text-xs font-medium uppercase tracking-wider"
              style={{ color: "var(--text-secondary)" }}
            >
              ML Pattern Detection
            </p>
            <h1 className="mt-1 text-2xl font-bold tracking-tight">
              Subscriptions &amp; Anomalies
            </h1>
          </div>

          <div className="flex items-center gap-3">
            <div
              className="rounded-xl border px-4 py-2 text-right"
              style={{
                backgroundColor: "var(--bg-surface)",
                borderColor: "var(--border-subtle)",
              }}
            >
              <p
                className="text-[11px] font-medium uppercase tracking-wider"
                style={{ color: "var(--text-secondary)" }}
              >
                Est. Monthly Recurring
              </p>
              <p className="tabular-nums text-base font-bold">
                {formatCurrency(monthlyRecurringTotal, currency)}
              </p>
            </div>
            <div
              className="rounded-xl border px-4 py-2 text-right"
              style={{
                backgroundColor: "var(--bg-surface)",
                borderColor: "var(--border-subtle)",
              }}
            >
              <p
                className="text-[11px] font-medium uppercase tracking-wider"
                style={{ color: "var(--text-secondary)" }}
              >
                Flagged Anomalies
              </p>
              <p
                className="tabular-nums text-base font-bold"
                style={{
                  color:
                    anomalies.length > 0
                      ? "var(--semantic-warning)"
                      : "var(--text-primary)",
                }}
              >
                {anomalies.length}
              </p>
            </div>
          </div>
        </div>

        {/* Error Banner */}
        {error && (
          <div
            className="flex items-center justify-between rounded-2xl border p-4"
            style={{
              backgroundColor: "var(--bg-surface)",
              borderColor: "var(--semantic-debit)",
            }}
          >
            <p className="text-sm" style={{ color: "var(--semantic-debit)" }}>
              {error}
            </p>
            <button
              type="button"
              onClick={loadData}
              className="rounded-lg border px-3 py-1.5 text-xs font-medium"
              style={{ borderColor: "var(--border-subtle)" }}
            >
              Retry
            </button>
          </div>
        )}

        {/* Section 1: Recurring Subscriptions */}
        <section aria-labelledby="subscriptions-heading" className="space-y-4">
          <div className="flex items-center justify-between">
            <div>
              <h2
                id="subscriptions-heading"
                className="text-lg font-semibold tracking-tight"
              >
                Recurring Subscriptions
              </h2>
              <p
                className="text-xs"
                style={{ color: "var(--text-secondary)" }}
              >
                Automatically detected from repeated debit intervals and stable
                amounts.
              </p>
            </div>
            <span
              className="tabular-nums rounded-full px-2.5 py-1 text-xs font-semibold"
              style={{
                backgroundColor: "var(--bg-subtle)",
                color: "var(--text-secondary)",
              }}
            >
              {subscriptions.length} active
            </span>
          </div>

          {loading ? (
            <SectionSkeleton />
          ) : subscriptions.length === 0 ? (
            <div
              className="rounded-2xl border p-8 text-center"
              style={{
                backgroundColor: "var(--bg-surface)",
                borderColor: "var(--border-subtle)",
              }}
            >
              <p className="text-sm font-semibold">
                No recurring subscriptions detected yet
              </p>
              <p
                className="mt-1 text-xs"
                style={{ color: "var(--text-secondary)" }}
              >
                Subscriptions appear once at least 2 matching debit charges are
                detected at regular intervals.
              </p>
            </div>
          ) : (
            <div
              className="overflow-hidden rounded-2xl border"
              style={{
                backgroundColor: "var(--bg-surface)",
                borderColor: "var(--border-subtle)",
              }}
            >
              <div className="overflow-x-auto">
                <table className="w-full border-collapse text-left text-sm">
                  <thead>
                    <tr
                      className="border-b text-[11px] font-semibold uppercase tracking-wider"
                      style={{
                        backgroundColor: "var(--bg-subtle)",
                        borderColor: "var(--border-subtle)",
                        color: "var(--text-secondary)",
                      }}
                    >
                      <th className="px-5 py-3">Merchant</th>
                      <th className="px-5 py-3">Cadence</th>
                      <th className="px-5 py-3">Next Expected</th>
                      <th className="px-5 py-3">Confidence</th>
                      <th className="px-5 py-3 text-right">Average Amount</th>
                    </tr>
                  </thead>
                  <tbody>
                    {subscriptions.map((sub, idx) => {
                      const confidencePct = Math.round(
                        Math.max(0, Math.min(1, sub.confidence)) * 100
                      );
                      return (
                        <tr
                          key={sub.id}
                          className={idx > 0 ? "border-t" : ""}
                          style={{ borderColor: "var(--border-subtle)" }}
                        >
                          <td className="px-5 py-4 font-semibold">
                            {sub.merchantNormalized}
                          </td>
                          <td className="px-5 py-4">
                            <span
                              className="inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1 text-xs font-medium"
                              style={{
                                backgroundColor: "var(--bg-subtle)",
                                color: "var(--text-primary)",
                              }}
                            >
                              <span>{formatCadence(sub.cadenceDays)}</span>
                              <span
                                className="tabular-nums text-[11px]"
                                style={{ color: "var(--text-secondary)" }}
                              >
                                ({sub.cadenceDays}d)
                              </span>
                            </span>
                          </td>
                          <td
                            className="tabular-nums px-5 py-4 text-xs font-medium"
                            style={{ color: "var(--text-secondary)" }}
                          >
                            {formatShortDate(sub.nextExpectedDate)}
                          </td>
                          <td className="px-5 py-4">
                            <span
                              className="tabular-nums inline-flex rounded-full px-2.5 py-0.5 text-xs font-semibold"
                              style={{
                                backgroundColor: "rgba(15, 138, 95, 0.12)",
                                color: "var(--semantic-credit)",
                              }}
                            >
                              {confidencePct}%
                            </span>
                          </td>
                          <td className="tabular-nums px-5 py-4 text-right font-semibold">
                            {formatCurrency(sub.averageAmount, currency)}
                          </td>
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>
            </div>
          )}
        </section>

        {/* Section 2: Unusual Spending (Anomalies) */}
        <section aria-labelledby="anomalies-heading" className="space-y-4">
          <div className="flex items-center justify-between">
            <div>
              <h2
                id="anomalies-heading"
                className="text-lg font-semibold tracking-tight"
              >
                Unusual Spending (Anomalies)
              </h2>
              <p
                className="text-xs"
                style={{ color: "var(--text-secondary)" }}
              >
                Transactions flagged for unusual amount, timing, or category
                deviation.
              </p>
            </div>
          </div>

          {loading ? (
            <SectionSkeleton />
          ) : anomalies.length === 0 ? (
            <div
              className="rounded-2xl border p-8 text-center"
              style={{
                backgroundColor: "var(--bg-surface)",
                borderColor: "var(--border-subtle)",
              }}
            >
              <p className="text-sm font-semibold">
                No unusual spending flagged
              </p>
              <p
                className="mt-1 text-xs"
                style={{ color: "var(--text-secondary)" }}
              >
                Your recent transactions are within your normal spending
                patterns.
              </p>
            </div>
          ) : (
            <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
              {anomalies.map((tx) => (
                <article
                  key={tx.id}
                  className="rounded-2xl border p-5"
                  style={{
                    backgroundColor: "var(--bg-surface)",
                    borderColor: "var(--border-subtle)",
                  }}
                >
                  <div className="flex items-start justify-between gap-3">
                    <div className="min-w-0">
                      <div className="flex items-center gap-2">
                        <span
                          className="inline-block h-2 w-2 shrink-0 rounded-full"
                          style={{ backgroundColor: "var(--semantic-warning)" }}
                        />
                        <h3 className="truncate text-sm font-semibold">
                          {tx.merchantNormalized || tx.merchantRaw}
                        </h3>
                      </div>
                      <p
                        className="tabular-nums mt-1 text-xs"
                        style={{ color: "var(--text-secondary)" }}
                      >
                        {formatDateTime(tx.occurredAt)} · {tx.category}
                      </p>
                    </div>

                    <span
                      className="tabular-nums shrink-0 text-base font-bold"
                      style={{
                        color:
                          tx.direction === "credit"
                            ? "var(--semantic-credit)"
                            : "var(--semantic-debit)",
                      }}
                    >
                      {tx.direction === "credit" ? "+" : "-"}
                      {formatCurrency(tx.amount, tx.currency || currency)}
                    </span>
                  </div>

                  <div
                    className="mt-4 rounded-xl border px-3.5 py-2.5 text-xs"
                    style={{
                      backgroundColor: "rgba(180, 83, 9, 0.08)",
                      borderColor: "rgba(180, 83, 9, 0.25)",
                      color: "var(--semantic-warning)",
                    }}
                  >
                    <span className="font-semibold">Reason: </span>
                    <span>
                      {tx.anomalyReason || "Unusual spending pattern detected."}
                    </span>
                  </div>
                </article>
              ))}
            </div>
          )}
        </section>
      </div>
    </AppShell>
  );
}
