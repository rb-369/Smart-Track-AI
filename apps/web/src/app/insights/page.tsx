"use client";

import Link from "next/link";
import React, { useCallback, useEffect, useMemo, useState } from "react";
import { AppShell } from "@/components/AppShell";
import {
  api,
  ApiError,
  type InsightItem,
  type Transaction,
} from "@/lib/api";
import { useAuth } from "@/lib/auth";
import {
  formatCurrency,
  formatDateTime,
  getCurrentMonth,
} from "@/lib/format";

const STARTER_PROMPTS = [
  "Why did my spending jump this month?",
  "How much did I spend on food?",
  "Show my recurring charges",
];

function InsightsSkeleton() {
  return (
    <div className="space-y-4 animate-pulse">
      {[0, 1].map((i) => (
        <div
          key={i}
          className="h-44 rounded-2xl border p-5"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        />
      ))}
    </div>
  );
}

function InsightCalloutCard({
  insight,
  txMap,
  currency,
  isLatest = false,
}: {
  insight: InsightItem;
  txMap: Map<string, Transaction>;
  currency: string;
  isLatest?: boolean;
}) {
  const [expandedTxId, setExpandedTxId] = useState<string | null>(null);
  const citedIds = insight.citedTransactionIds || [];
  const expandedTx = expandedTxId ? txMap.get(expandedTxId) : undefined;

  return (
    <article
      className="rounded-2xl border p-5"
      style={{
        backgroundColor: "var(--bg-surface)",
        borderColor: isLatest
          ? "var(--accent-primary)"
          : "var(--border-subtle)",
      }}
    >
      {/* Header */}
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div className="flex items-center gap-2">
          <span
            className="rounded-md px-2 py-0.5 text-[11px] font-semibold uppercase tracking-wider text-white"
            style={{ backgroundColor: "var(--accent-primary)" }}
          >
            AI Insight
          </span>
          {insight.period && (
            <span
              className="tabular-nums rounded-md px-2 py-0.5 text-[11px] font-medium"
              style={{
                backgroundColor: "var(--bg-subtle)",
                color: "var(--text-secondary)",
              }}
            >
              {insight.period}
            </span>
          )}
          {insight.modelName && (
            <span
              className="tabular-nums rounded-md px-2 py-0.5 text-[11px] font-medium"
              style={{
                backgroundColor: "var(--bg-subtle)",
                color: "var(--accent-primary)",
              }}
            >
              {insight.modelName}
              {insight.provider ? ` · ${insight.provider}` : ""}
            </span>
          )}
        </div>
        <span
          className="tabular-nums text-xs"
          style={{ color: "var(--text-secondary)" }}
        >
          {formatDateTime(insight.createdAt)}
        </span>
      </div>

      {/* Question / Title */}
      <h3 className="mt-3 text-base font-semibold tracking-tight">
        {insight.title}
      </h3>

      {/* Narrative Answer */}
      <p
        className="mt-2 whitespace-pre-line text-sm leading-relaxed"
        style={{ color: "var(--text-primary)" }}
      >
        {insight.narrative}
      </p>

      {/* Grounding Footer & Cited Transaction Pills */}
      <div
        className="mt-4 border-t pt-3"
        style={{ borderColor: "var(--border-subtle)" }}
      >
        <div className="flex flex-wrap items-center justify-between gap-2">
          <span
            className="tabular-nums text-xs font-medium"
            style={{ color: "var(--text-secondary)" }}
          >
            Grounded in {citedIds.length}{" "}
            {citedIds.length === 1 ? "transaction" : "transactions"}
          </span>

          {citedIds.length > 0 && (
            <div className="flex flex-wrap items-center gap-1.5">
              {citedIds.map((txId) => {
                const tx = txMap.get(txId);
                const isSelected = expandedTxId === txId;
                const label = tx
                  ? `${tx.merchantNormalized || tx.merchantRaw} · ${formatCurrency(tx.amount, tx.currency || currency)}`
                  : `Tx #${txId.slice(-6)}`;

                return (
                  <button
                    key={txId}
                    type="button"
                    onClick={() =>
                      setExpandedTxId((prev) => (prev === txId ? null : txId))
                    }
                    className="tabular-nums rounded-full border px-2.5 py-1 text-[11px] font-medium transition-colors"
                    style={{
                      borderColor: isSelected
                        ? "var(--accent-primary)"
                        : "var(--border-subtle)",
                      backgroundColor: isSelected
                        ? "var(--accent-primary)"
                        : "var(--bg-subtle)",
                      color: isSelected ? "#FFFFFF" : "var(--text-primary)",
                    }}
                  >
                    {label}
                  </button>
                );
              })}
            </div>
          )}
        </div>

        {/* Expanded Citation Details */}
        {expandedTxId && (
          <div
            className="mt-3 rounded-xl border p-3.5 text-xs"
            style={{
              backgroundColor: "var(--bg-subtle)",
              borderColor: "var(--border-subtle)",
            }}
          >
            {expandedTx ? (
              <div className="flex flex-col gap-2 sm:flex-row sm:items-center sm:justify-between">
                <div className="space-y-1">
                  <div className="flex items-center gap-2">
                    <span className="font-semibold">
                      {expandedTx.merchantNormalized || expandedTx.merchantRaw}
                    </span>
                    <span
                      className="rounded px-1.5 py-0.5 text-[10px] font-medium"
                      style={{
                        backgroundColor: "var(--bg-surface)",
                        color: "var(--text-secondary)",
                      }}
                    >
                      {expandedTx.category}
                    </span>
                  </div>
                  <p
                    className="tabular-nums"
                    style={{ color: "var(--text-secondary)" }}
                  >
                    {formatDateTime(expandedTx.occurredAt)}
                    {expandedTx.userContext?.note
                      ? ` · "${expandedTx.userContext.note}"`
                      : ""}
                  </p>
                </div>

                <div className="flex items-center gap-3">
                  <span
                    className="tabular-nums text-sm font-bold"
                    style={{
                      color:
                        expandedTx.direction === "credit"
                          ? "var(--semantic-credit)"
                          : "var(--semantic-debit)",
                    }}
                  >
                    {expandedTx.direction === "credit" ? "+" : "-"}
                    {formatCurrency(
                      expandedTx.amount,
                      expandedTx.currency || currency
                    )}
                  </span>
                  <Link
                    href="/transactions"
                    className="rounded-lg border px-2.5 py-1 font-medium"
                    style={{
                      backgroundColor: "var(--bg-surface)",
                      borderColor: "var(--border-subtle)",
                      color: "var(--accent-primary)",
                    }}
                  >
                    View Ledger
                  </Link>
                </div>
              </div>
            ) : (
              <div className="flex items-center justify-between gap-2">
                <span
                  className="tabular-nums"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Transaction ID: {expandedTxId}
                </span>
                <Link
                  href="/transactions"
                  className="font-medium underline"
                  style={{ color: "var(--accent-primary)" }}
                >
                  Open Transactions
                </Link>
              </div>
            )}
          </div>
        )}
      </div>
    </article>
  );
}

export default function InsightsPage() {
  const { user } = useAuth();
  const currency = user?.currency || "INR";

  const [question, setQuestion] = useState<string>("");
  const [month, setMonth] = useState<string>(getCurrentMonth);
  const [asking, setAsking] = useState<boolean>(false);
  const [askError, setAskError] = useState<string | null>(null);

  const [insights, setInsights] = useState<InsightItem[]>([]);
  const [transactions, setTransactions] = useState<Transaction[]>([]);
  const [loading, setLoading] = useState<boolean>(true);
  const [error, setError] = useState<string | null>(null);
  const [latestInsightId, setLatestInsightId] = useState<string | null>(null);

  const loadInsights = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const [insightsRes, txRes] = await Promise.all([
        api.getInsights(),
        api.listTransactions({ limit: 200 }).catch(() => ({
          transactions: [] as Transaction[],
          needsContextCount: 0,
        })),
      ]);
      setInsights(insightsRes.insights);
      setTransactions(txRes.transactions);
    } catch (err) {
      setError(
        err instanceof ApiError ? err.message : "Failed to load AI insights."
      );
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void loadInsights();
  }, [loadInsights]);

  const txMap = useMemo(() => {
    const map = new Map<string, Transaction>();
    for (const tx of transactions) {
      map.set(tx.id, tx);
    }
    return map;
  }, [transactions]);

  const submitQuestion = async (promptText: string) => {
    const trimmed = promptText.trim();
    if (!trimmed || asking) return;

    setAsking(true);
    setAskError(null);
    try {
      const res = await api.askInsight(trimmed, month || undefined);
      setInsights((prev) => [
        res.insight,
        ...prev.filter((item) => item.id !== res.insight.id),
      ]);
      setLatestInsightId(res.insight.id);
      setQuestion("");
    } catch (err) {
      setAskError(
        err instanceof ApiError
          ? err.message
          : "Failed to generate insight. Please try again."
      );
    } finally {
      setAsking(false);
    }
  };

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    void submitQuestion(question);
  };

  return (
    <AppShell>
      <div className="space-y-6">
        {/* Page Header */}
        <div className="flex flex-col gap-4 sm:flex-row sm:items-end sm:justify-between">
          <div>
            <p
              className="text-xs font-medium uppercase tracking-wider"
              style={{ color: "var(--text-secondary)" }}
            >
              Grounded Financial Q&amp;A
            </p>
            <h1 className="mt-1 text-2xl font-bold tracking-tight">
              Explainable AI Insights
            </h1>
          </div>

          <div className="flex items-center gap-2">
            <label
              htmlFor="insight-month"
              className="text-xs font-medium"
              style={{ color: "var(--text-secondary)" }}
            >
              Period
            </label>
            <input
              id="insight-month"
              type="month"
              value={month}
              onChange={(e) => setMonth(e.target.value)}
              className="tabular-nums rounded-xl border px-3 py-1.5 text-xs font-medium outline-none"
              style={{
                backgroundColor: "var(--bg-surface)",
                borderColor: "var(--border-subtle)",
                color: "var(--text-primary)",
              }}
            />
          </div>
        </div>

        {/* Q&A Input Card */}
        <section
          aria-label="Ask AI financial assistant"
          className="rounded-2xl border p-5"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        >
          <form onSubmit={handleSubmit} className="space-y-3">
            <label
              htmlFor="insight-question"
              className="block text-xs font-semibold uppercase tracking-wider"
              style={{ color: "var(--text-secondary)" }}
            >
              Ask about your spending
            </label>
            <div className="flex flex-col gap-2 sm:flex-row">
              <input
                id="insight-question"
                type="text"
                value={question}
                onChange={(e) => setQuestion(e.target.value)}
                placeholder="e.g. Why did my spending jump this month?"
                disabled={asking}
                className="w-full rounded-xl border px-4 py-2.5 text-sm outline-none"
                style={{
                  backgroundColor: "var(--bg-subtle)",
                  borderColor: "var(--border-subtle)",
                  color: "var(--text-primary)",
                }}
              />
              <button
                type="submit"
                disabled={asking || question.trim().length === 0}
                className="shrink-0 rounded-xl px-5 py-2.5 text-sm font-semibold text-white transition-opacity hover:opacity-90 disabled:opacity-50"
                style={{ backgroundColor: "var(--accent-primary)" }}
              >
                {asking ? "Analyzing…" : "Ask AI"}
              </button>
            </div>
          </form>

          {/* Suggested Starter Prompts */}
          <div className="mt-3 flex flex-wrap items-center gap-2">
            <span
              className="text-[11px] font-medium"
              style={{ color: "var(--text-secondary)" }}
            >
              Try:
            </span>
            {STARTER_PROMPTS.map((prompt) => (
              <button
                key={prompt}
                type="button"
                disabled={asking}
                onClick={() => {
                  setQuestion(prompt);
                  void submitQuestion(prompt);
                }}
                className="rounded-full border px-3 py-1 text-xs font-medium transition-colors hover:opacity-80 disabled:opacity-50"
                style={{
                  backgroundColor: "var(--bg-subtle)",
                  borderColor: "var(--border-subtle)",
                  color: "var(--text-primary)",
                }}
              >
                {prompt}
              </button>
            ))}
          </div>

          {askError && (
            <p
              className="mt-3 text-xs font-medium"
              style={{ color: "var(--semantic-debit)" }}
            >
              {askError}
            </p>
          )}
        </section>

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
              onClick={loadInsights}
              className="rounded-lg border px-3 py-1.5 text-xs font-medium"
              style={{ borderColor: "var(--border-subtle)" }}
            >
              Retry
            </button>
          </div>
        )}

        {/* Saved Insights History */}
        <section aria-labelledby="insights-history-heading" className="space-y-4">
          <div className="flex items-center justify-between">
            <h2
              id="insights-history-heading"
              className="text-lg font-semibold tracking-tight"
            >
              Insights History
            </h2>
            <span
              className="tabular-nums rounded-full px-2.5 py-1 text-xs font-semibold"
              style={{
                backgroundColor: "var(--bg-subtle)",
                color: "var(--text-secondary)",
              }}
            >
              {insights.length} saved
            </span>
          </div>

          {loading ? (
            <InsightsSkeleton />
          ) : insights.length === 0 ? (
            <div
              className="rounded-2xl border p-10 text-center"
              style={{
                backgroundColor: "var(--bg-surface)",
                borderColor: "var(--border-subtle)",
              }}
            >
              <p className="text-sm font-semibold">No AI insights yet</p>
              <p
                className="mt-1 text-xs"
                style={{ color: "var(--text-secondary)" }}
              >
                Ask a question above or pick one of the starter prompts to
                generate a grounded explanation.
              </p>
            </div>
          ) : (
            <div className="space-y-4">
              {insights.map((item) => (
                <InsightCalloutCard
                  key={item.id}
                  insight={item}
                  txMap={txMap}
                  currency={currency}
                  isLatest={item.id === latestInsightId}
                />
              ))}
            </div>
          )}
        </section>
      </div>
    </AppShell>
  );
}
