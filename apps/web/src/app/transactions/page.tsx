"use client";

import { useSearchParams } from "next/navigation";
import React, { Suspense, useCallback, useEffect, useMemo, useState } from "react";
import { AppShell } from "@/components/AppShell";
import { api, ApiError, type Transaction } from "@/lib/api";
import { useAuth } from "@/lib/auth";
import { formatCurrency, formatDateTime } from "@/lib/format";

type StatusTab = "all" | "needs_context" | "completed";

const STANDARD_CATEGORIES = [
  "Food & Dining",
  "Groceries",
  "Transport",
  "Utilities",
  "Shopping",
  "Entertainment",
  "Health",
  "Subscriptions",
  "Transfer",
  "Salary",
  "Uncategorized",
];

const QUICK_TAGS = [
  "#dinner",
  "#split",
  "#work",
  "#groceries",
  "#travel",
  "#recurring",
];

function TransactionsSkeleton() {
  return (
    <div className="space-y-3 animate-pulse">
      {[0, 1, 2, 3, 4].map((i) => (
        <div
          key={i}
          className="h-20 rounded-2xl border p-4"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        />
      ))}
    </div>
  );
}

function TransactionsContent() {
  const { user } = useAuth();
  const searchParams = useSearchParams();
  const initialStatusParam = searchParams.get("status");
  const initialTab: StatusTab =
    initialStatusParam === "needs_context" || initialStatusParam === "completed"
      ? initialStatusParam
      : "all";

  const [statusTab, setStatusTab] = useState<StatusTab>(initialTab);
  const [categoryFilter, setCategoryFilter] = useState<string>("");
  const [searchQuery, setSearchQuery] = useState<string>("");

  const [transactions, setTransactions] = useState<Transaction[]>([]);
  const [needsContextCount, setNeedsContextCount] = useState<number>(0);
  const [loading, setLoading] = useState<boolean>(true);
  const [error, setError] = useState<string | null>(null);

  // Drawer / inline Add Context state
  const [editingTx, setEditingTx] = useState<Transaction | null>(null);
  const [editCategory, setEditCategory] = useState<string>("");
  const [editNote, setEditNote] = useState<string>("");
  const [editTags, setEditTags] = useState<string[]>([]);
  const [customTagInput, setCustomTagInput] = useState<string>("");
  const [savingContext, setSavingContext] = useState<boolean>(false);
  const [saveError, setSaveError] = useState<string | null>(null);

  const currency = user?.currency || "INR";

  const loadTransactions = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const res = await api.listTransactions({
        status: statusTab === "all" ? undefined : statusTab,
        category: categoryFilter || undefined,
        limit: 200,
        offset: 0,
      });
      setTransactions(res.transactions);
      setNeedsContextCount(res.needsContextCount);
    } catch (err) {
      if (err instanceof ApiError) {
        setError(err.message);
      } else {
        setError("Failed to load transactions.");
      }
    } finally {
      setLoading(false);
    }
  }, [statusTab, categoryFilter]);

  useEffect(() => {
    if (user) {
      void loadTransactions();
    }
  }, [user, loadTransactions]);

  const availableCategories = useMemo(() => {
    const set = new Set(STANDARD_CATEGORIES);
    for (const tx of transactions) {
      if (tx.category) set.add(tx.category);
    }
    return Array.from(set);
  }, [transactions]);

  const filteredTransactions = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    if (!q) return transactions;
    return transactions.filter((tx) => {
      const merchant = (tx.merchantNormalized || tx.merchantRaw).toLowerCase();
      const raw = tx.merchantRaw.toLowerCase();
      const cat = tx.category.toLowerCase();
      const note = (tx.userContext?.note ?? "").toLowerCase();
      const tags = (tx.userContext?.tags ?? []).join(" ").toLowerCase();
      return (
        merchant.includes(q) ||
        raw.includes(q) ||
        cat.includes(q) ||
        note.includes(q) ||
        tags.includes(q)
      );
    });
  }, [transactions, searchQuery]);

  const openEditor = (tx: Transaction) => {
    setEditingTx(tx);
    setEditCategory(tx.category || "Uncategorized");
    setEditNote(tx.userContext?.note ?? "");
    setEditTags(tx.userContext?.tags ?? []);
    setCustomTagInput("");
    setSaveError(null);
  };

  const closeEditor = () => {
    setEditingTx(null);
    setSaveError(null);
  };

  const toggleTag = (tag: string) => {
    setEditTags((prev) =>
      prev.includes(tag) ? prev.filter((t) => t !== tag) : [...prev, tag]
    );
  };

  const addCustomTag = () => {
    const raw = customTagInput.trim();
    if (!raw) return;
    const normalized = raw.startsWith("#") ? raw : `#${raw}`;
    if (!editTags.includes(normalized)) {
      setEditTags((prev) => [...prev, normalized]);
    }
    setCustomTagInput("");
  };

  const handleSaveContext = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!editingTx) return;

    setSavingContext(true);
    setSaveError(null);

    try {
      const wasNeedsContext = editingTx.status === "needs_context";
      const res = await api.patchTransactionContext(editingTx.id, {
        category: editCategory,
        note: editNote.trim(),
        tags: editTags,
      });

      const updated = res.transaction;
      setTransactions((prev) => {
        if (statusTab === "needs_context") {
          return prev.filter((t) => t.id !== updated.id);
        }
        return prev.map((t) => (t.id === updated.id ? updated : t));
      });
      if (wasNeedsContext && updated.status === "completed") {
        setNeedsContextCount((c) => Math.max(0, c - 1));
      }
      closeEditor();
    } catch (err) {
      if (err instanceof ApiError) {
        setSaveError(err.message);
      } else {
        setSaveError("Failed to save context. Please try again.");
      }
    } finally {
      setSavingContext(false);
    }
  };

  const handleDeleteTx = async (txId: string) => {
    try {
      await api.deleteTransaction(txId);
      setTransactions((prev) => prev.filter((t) => t.id !== txId));
    } catch {
      // Ignore if already deleted
    }
  };

  const handleExportCsv = () => {
    const header = [
      "Date",
      "Direction",
      "Amount",
      "Currency",
      "Merchant",
      "Category",
      "Status",
      "Note",
      "Tags",
    ];
    const rows = filteredTransactions.map((tx) => [
      tx.occurredAt,
      tx.direction,
      String(tx.amount),
      tx.currency || currency,
      `"${(tx.merchantNormalized || tx.merchantRaw).replace(/"/g, '""')}"`,
      `"${tx.category.replace(/"/g, '""')}"`,
      tx.status,
      `"${(tx.userContext?.note || "").replace(/"/g, '""')}"`,
      `"${(tx.userContext?.tags || []).join(" ")}"`,
    ]);
    const csv = [header.join(","), ...rows.map((r) => r.join(","))].join("\n");
    const blob = new Blob([csv], { type: "text/csv;charset=utf-8;" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = `smart-track-transactions-${new Date().toISOString().slice(0, 10)}.csv`;
    a.click();
    URL.revokeObjectURL(url);
  };

  return (
    <AppShell needsContextCount={needsContextCount}>
      {/* Header */}
      <div className="mb-6 flex flex-col gap-2 sm:flex-row sm:items-end sm:justify-between">
        <div>
          <p
            className="text-xs font-medium uppercase tracking-wider"
            style={{ color: "var(--text-secondary)" }}
          >
            Ledger &amp; Context Inbox
          </p>
          <h1 className="mt-1 text-2xl font-semibold tracking-tight sm:text-3xl">
            Transactions
          </h1>
        </div>
        <button
          type="button"
          onClick={handleExportCsv}
          disabled={filteredTransactions.length === 0}
          className="rounded-xl border px-3.5 py-2 text-xs font-semibold transition-colors disabled:opacity-40"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        >
          Export CSV
        </button>
      </div>

      {/* Filter Tabs + Search + Category Filter */}
      <div
        className="mb-6 flex flex-col gap-3 rounded-2xl border p-4 lg:flex-row lg:items-center lg:justify-between"
        style={{
          backgroundColor: "var(--bg-surface)",
          borderColor: "var(--border-subtle)",
        }}
      >
        {/* Status Tabs */}
        <div
          className="inline-flex rounded-xl p-1"
          style={{ backgroundColor: "var(--bg-subtle)" }}
          role="tablist"
          aria-label="Transaction status filter"
        >
          {(
            [
              { id: "all", label: "All" },
              { id: "needs_context", label: "Needs Context" },
              { id: "completed", label: "Completed" },
            ] as const
          ).map((tab) => {
            const active = statusTab === tab.id;
            return (
              <button
                key={tab.id}
                type="button"
                role="tab"
                aria-selected={active}
                onClick={() => setStatusTab(tab.id)}
                className="flex items-center gap-2 rounded-lg px-3 py-1.5 text-xs font-semibold transition-colors"
                style={{
                  backgroundColor: active
                    ? "var(--bg-surface)"
                    : "transparent",
                  color: active
                    ? "var(--text-primary)"
                    : "var(--text-secondary)",
                }}
              >
                <span>{tab.label}</span>
                {tab.id === "needs_context" && needsContextCount > 0 && (
                  <span
                    className="tabular-nums rounded-full px-1.5 py-0.5 text-[10px] font-bold"
                    style={{
                      backgroundColor: "rgba(180, 83, 9, 0.14)",
                      color: "var(--semantic-warning)",
                    }}
                  >
                    {needsContextCount}
                  </span>
                )}
              </button>
            );
          })}
        </div>

        {/* Search & Category */}
        <div className="flex flex-col gap-2 sm:flex-row sm:items-center">
          <input
            type="search"
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            placeholder="Search merchant, note, #tag…"
            aria-label="Search transactions"
            className="w-full rounded-xl border px-3 py-1.5 text-sm outline-none sm:w-64"
            style={{
              borderColor: "var(--border-subtle)",
              backgroundColor: "var(--bg-subtle)",
              color: "var(--text-primary)",
            }}
          />

          <select
            value={categoryFilter}
            onChange={(e) => setCategoryFilter(e.target.value)}
            aria-label="Filter by category"
            className="rounded-xl border px-3 py-1.5 text-sm outline-none"
            style={{
              borderColor: "var(--border-subtle)",
              backgroundColor: "var(--bg-subtle)",
              color: "var(--text-primary)",
            }}
          >
            <option value="">All Categories</option>
            {availableCategories.map((cat) => (
              <option key={cat} value={cat}>
                {cat}
              </option>
            ))}
          </select>
        </div>
      </div>

      {/* Transactions List */}
      {loading ? (
        <TransactionsSkeleton />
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
            onClick={() => void loadTransactions()}
            className="mt-4 rounded-xl px-4 py-2 text-xs font-semibold text-white"
            style={{ backgroundColor: "var(--accent-primary)" }}
          >
            Retry
          </button>
        </div>
      ) : filteredTransactions.length === 0 ? (
        <div
          className="rounded-2xl border p-10 text-center"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        >
          <p className="text-base font-semibold">No matching transactions</p>
          <p
            className="mx-auto mt-1.5 max-w-md text-sm"
            style={{ color: "var(--text-secondary)" }}
          >
            {statusTab === "needs_context"
              ? "Your Needs Context inbox is clear."
              : "Try adjusting your status tab, category filter, or search query."}
          </p>
        </div>
      ) : (
        <div
          className="divide-y rounded-2xl border"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        >
          {filteredTransactions.map((tx) => {
            const merchant = tx.merchantNormalized || tx.merchantRaw;
            const monogram = merchant.slice(0, 2).toUpperCase();
            const isCredit = tx.direction === "credit";
            const needsContext = tx.status === "needs_context";

            return (
              <div
                key={tx.id}
                className="flex flex-col gap-3 p-4 sm:flex-row sm:items-center sm:justify-between"
                style={{ borderColor: "var(--border-subtle)" }}
              >
                <div className="flex min-w-0 items-start gap-3">
                  <div
                    className="relative mt-0.5 flex h-10 w-10 shrink-0 items-center justify-center rounded-xl text-xs font-semibold"
                    style={{
                      backgroundColor: "var(--bg-subtle)",
                      color: "var(--text-primary)",
                    }}
                  >
                    {monogram}
                    {needsContext && (
                      <span
                        title="Needs context"
                        className="absolute -top-0.5 -right-0.5 h-2.5 w-2.5 rounded-full"
                        style={{ backgroundColor: "var(--semantic-warning)" }}
                      />
                    )}
                  </div>

                  <div className="min-w-0">
                    <div className="flex flex-wrap items-center gap-2">
                      <p className="truncate text-sm font-semibold">
                        {merchant}
                      </p>
                      {tx.isAnomaly && (
                        <span
                          className="rounded-full px-2 py-0.5 text-[10px] font-semibold"
                          style={{
                            backgroundColor: "rgba(185, 28, 28, 0.1)",
                            color: "var(--semantic-debit)",
                          }}
                        >
                          Unusual
                        </span>
                      )}
                    </div>

                    <div
                      className="mt-1 flex flex-wrap items-center gap-2 text-xs"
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

                    {(tx.userContext?.note ||
                      (tx.userContext?.tags?.length ?? 0) > 0) && (
                      <div className="mt-2 flex flex-wrap items-center gap-1.5">
                        {tx.userContext?.note && (
                          <span
                            className="text-xs italic"
                            style={{ color: "var(--text-secondary)" }}
                          >
                            &ldquo;{tx.userContext.note}&rdquo;
                          </span>
                        )}
                        {tx.userContext?.tags?.map((tag) => (
                          <span
                            key={tag}
                            className="rounded-full px-2 py-0.5 text-[11px] font-medium"
                            style={{
                              backgroundColor: "var(--bg-subtle)",
                              color: "var(--accent-primary)",
                            }}
                          >
                            {tag}
                          </span>
                        ))}
                      </div>
                    )}
                  </div>
                </div>

                <div className="flex items-center justify-between gap-4 sm:justify-end">
                  <div className="text-left sm:text-right">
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
                    <p
                      className="text-[11px]"
                      style={{
                        color: needsContext
                          ? "var(--semantic-warning)"
                          : "var(--text-secondary)",
                      }}
                    >
                      {needsContext ? "Needs context" : "Completed"}
                    </p>
                  </div>
                  <button
                    type="button"
                    onClick={() => void handleDeleteTx(tx.id)}
                    title="Delete transaction"
                    className="rounded-lg border px-2.5 py-1.5 text-xs font-medium transition-colors hover:opacity-80"
                    style={{
                      borderColor: "var(--border-subtle)",
                      color: "var(--text-secondary)",
                    }}
                  >
                    Delete
                  </button>

                  <button
                    type="button"
                    onClick={() => openEditor(tx)}
                    className="shrink-0 rounded-xl border px-3 py-1.5 text-xs font-semibold transition-colors"
                    style={{
                      borderColor: needsContext
                        ? "var(--semantic-warning)"
                        : "var(--border-subtle)",
                      backgroundColor: needsContext
                        ? "rgba(180, 83, 9, 0.08)"
                        : "var(--bg-subtle)",
                      color: needsContext
                        ? "var(--semantic-warning)"
                        : "var(--text-primary)",
                    }}
                  >
                    {needsContext ? "Add Context" : "Edit"}
                  </button>
                </div>
              </div>
            );
          })}
        </div>
      )}

      {/* Add Context Drawer / Modal */}
      {editingTx && (
        <div
          className="fixed inset-0 z-50 flex items-end justify-center bg-black/40 p-0 sm:items-center sm:p-4"
          role="dialog"
          aria-modal="true"
          aria-labelledby="context-editor-title"
        >
          <div
            className="w-full max-w-lg rounded-t-2xl border p-6 sm:rounded-2xl"
            style={{
              backgroundColor: "var(--bg-surface)",
              borderColor: "var(--border-subtle)",
            }}
          >
            <div className="flex items-start justify-between gap-3">
              <div>
                <p
                  className="text-xs font-medium uppercase tracking-wider"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Transaction Context
                </p>
                <h2
                  id="context-editor-title"
                  className="mt-1 text-lg font-semibold tracking-tight"
                >
                  {editingTx.merchantNormalized || editingTx.merchantRaw}
                </h2>
              </div>
              <button
                type="button"
                onClick={closeEditor}
                aria-label="Close context editor"
                className="rounded-lg border px-2.5 py-1 text-xs font-medium"
                style={{
                  borderColor: "var(--border-subtle)",
                  color: "var(--text-secondary)",
                }}
              >
                Close
              </button>
            </div>

            {/* Parsed SMS / Transaction Summary */}
            <div
              className="mt-4 rounded-xl border p-3.5 text-xs"
              style={{
                borderColor: "var(--border-subtle)",
                backgroundColor: "var(--bg-subtle)",
              }}
            >
              <div className="flex items-center justify-between font-semibold">
                <span className="tabular-nums">
                  {formatDateTime(editingTx.occurredAt)}
                </span>
                <span className="tabular-nums">
                  {editingTx.direction === "credit" ? "+" : "-"}
                  {formatCurrency(
                    editingTx.amount,
                    editingTx.currency || currency
                  )}
                </span>
              </div>
              {editingTx.rawSmsMasked && (
                <p
                  className="mt-1.5 leading-relaxed"
                  style={{ color: "var(--text-secondary)" }}
                >
                  {editingTx.rawSmsMasked}
                </p>
              )}
            </div>

            {saveError && (
              <div
                role="alert"
                className="mt-4 rounded-xl border px-3.5 py-2.5 text-xs"
                style={{
                  borderColor: "rgba(185, 28, 28, 0.3)",
                  backgroundColor: "rgba(185, 28, 28, 0.08)",
                  color: "var(--semantic-debit)",
                }}
              >
                {saveError}
              </div>
            )}

            <form onSubmit={handleSaveContext} className="mt-4 space-y-4">
              {/* Category Selector */}
              <div>
                <label
                  htmlFor="context-category"
                  className="mb-1.5 block text-xs font-medium uppercase tracking-wider"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Category
                </label>
                <select
                  id="context-category"
                  value={editCategory}
                  onChange={(e) => setEditCategory(e.target.value)}
                  className="w-full rounded-xl border px-3 py-2 text-sm outline-none"
                  style={{
                    borderColor: "var(--border-subtle)",
                    backgroundColor: "var(--bg-subtle)",
                    color: "var(--text-primary)",
                  }}
                >
                  {Array.from(
                    new Set([...STANDARD_CATEGORIES, editCategory].filter(Boolean))
                  ).map((cat) => (
                    <option key={cat} value={cat}>
                      {cat}
                    </option>
                  ))}
                </select>
              </div>

              {/* Quick Tags */}
              <div>
                <span
                  className="mb-1.5 block text-xs font-medium uppercase tracking-wider"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Quick Tags
                </span>
                <div className="flex flex-wrap gap-1.5">
                  {Array.from(new Set([...QUICK_TAGS, ...editTags])).map(
                    (tag) => {
                      const selected = editTags.includes(tag);
                      return (
                        <button
                          key={tag}
                          type="button"
                          onClick={() => toggleTag(tag)}
                          className="rounded-full border px-2.5 py-1 text-xs font-medium transition-colors"
                          style={{
                            borderColor: selected
                              ? "var(--accent-primary)"
                              : "var(--border-subtle)",
                            backgroundColor: selected
                              ? "var(--accent-primary)"
                              : "var(--bg-subtle)",
                            color: selected ? "#FFFFFF" : "var(--text-primary)",
                          }}
                        >
                          {tag}
                        </button>
                      );
                    }
                  )}
                </div>

                <div className="mt-2 flex gap-2">
                  <input
                    type="text"
                    value={customTagInput}
                    onChange={(e) => setCustomTagInput(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === "Enter") {
                        e.preventDefault();
                        addCustomTag();
                      }
                    }}
                    placeholder="Add custom tag (e.g. #rent)"
                    className="flex-1 rounded-xl border px-3 py-1.5 text-xs outline-none"
                    style={{
                      borderColor: "var(--border-subtle)",
                      backgroundColor: "var(--bg-subtle)",
                      color: "var(--text-primary)",
                    }}
                  />
                  <button
                    type="button"
                    onClick={addCustomTag}
                    className="rounded-xl border px-3 py-1.5 text-xs font-medium"
                    style={{
                      borderColor: "var(--border-subtle)",
                      backgroundColor: "var(--bg-subtle)",
                    }}
                  >
                    Add
                  </button>
                </div>
              </div>

              {/* Note Input */}
              <div>
                <label
                  htmlFor="context-note"
                  className="mb-1.5 block text-xs font-medium uppercase tracking-wider"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Note
                </label>
                <textarea
                  id="context-note"
                  rows={3}
                  value={editNote}
                  onChange={(e) => setEditNote(e.target.value)}
                  placeholder="Dinner with friends, split later…"
                  className="w-full rounded-xl border px-3 py-2 text-sm outline-none"
                  style={{
                    borderColor: "var(--border-subtle)",
                    backgroundColor: "var(--bg-subtle)",
                    color: "var(--text-primary)",
                  }}
                />
              </div>

              <div className="flex items-center justify-end gap-2 pt-2">
                <button
                  type="button"
                  onClick={closeEditor}
                  className="rounded-xl border px-4 py-2 text-xs font-semibold"
                  style={{
                    borderColor: "var(--border-subtle)",
                    color: "var(--text-secondary)",
                  }}
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={savingContext}
                  className="rounded-xl px-4 py-2 text-xs font-semibold text-white transition-opacity disabled:opacity-60"
                  style={{ backgroundColor: "var(--accent-primary)" }}
                >
                  {savingContext ? "Saving…" : "Save Context"}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </AppShell>
  );
}

export default function TransactionsPage() {
  return (
    <Suspense
      fallback={
        <AppShell>
          <TransactionsSkeleton />
        </AppShell>
      }
    >
      <TransactionsContent />
    </Suspense>
  );
}
