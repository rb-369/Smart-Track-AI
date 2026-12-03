"use client";

import React, { useCallback, useEffect, useMemo, useState } from "react";
import { AppShell } from "@/components/AppShell";
import { api, ApiError, type BankAccount } from "@/lib/api";
import { useAuth } from "@/lib/auth";
import { formatCurrency, formatDateTime } from "@/lib/format";

function AccountsSkeleton() {
  return (
    <div className="grid grid-cols-1 gap-4 md:grid-cols-2 animate-pulse">
      {[0, 1, 2, 3].map((i) => (
        <div
          key={i}
          className="h-40 rounded-2xl border p-5"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        />
      ))}
    </div>
  );
}

export default function AccountsPage() {
  const { user } = useAuth();
  const currency = user?.currency || "INR";

  const [accounts, setAccounts] = useState<BankAccount[]>([]);
  const [loading, setLoading] = useState<boolean>(true);
  const [error, setError] = useState<string | null>(null);

  // Add Account form state
  const [showAddForm, setShowAddForm] = useState<boolean>(false);
  const [bankName, setBankName] = useState<string>("");
  const [accountLast4, setAccountLast4] = useState<string>("");
  const [initialBalance, setInitialBalance] = useState<string>("");
  const [creating, setCreating] = useState<boolean>(false);
  const [createError, setCreateError] = useState<string | null>(null);

  // Inline Update Balance state
  const [editingId, setEditingId] = useState<string | null>(null);
  const [balanceInput, setBalanceInput] = useState<string>("");
  const [savingBalanceId, setSavingBalanceId] = useState<string | null>(null);
  const [balanceError, setBalanceError] = useState<string | null>(null);

  const loadAccounts = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const res = await api.getAccounts();
      setAccounts(res.accounts);
    } catch (err) {
      setError(
        err instanceof ApiError ? err.message : "Failed to load bank accounts."
      );
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void loadAccounts();
  }, [loadAccounts]);

  const totalBalance = useMemo(
    () => accounts.reduce((sum, acc) => sum + (acc.manualBalance || 0), 0),
    [accounts]
  );

  const handleCreateAccount = async (e: React.FormEvent) => {
    e.preventDefault();
    setCreateError(null);

    const trimmedBank = bankName.trim();
    const trimmedLast4 = accountLast4.trim();
    if (!trimmedBank || !trimmedLast4) {
      setCreateError("Bank name and account last 4 digits are required.");
      return;
    }

    const parsedBalance =
      initialBalance.trim() === "" ? 0 : Number(initialBalance);
    if (!Number.isFinite(parsedBalance)) {
      setCreateError("Initial balance must be a valid number.");
      return;
    }

    setCreating(true);
    try {
      const res = await api.createAccount({
        bankName: trimmedBank,
        accountLast4: trimmedLast4,
        manualBalance: parsedBalance,
      });
      setAccounts((prev) => [...prev, res.account]);
      setBankName("");
      setAccountLast4("");
      setInitialBalance("");
      setShowAddForm(false);
    } catch (err) {
      setCreateError(
        err instanceof ApiError ? err.message : "Failed to create account."
      );
    } finally {
      setCreating(false);
    }
  };

  const startEditingBalance = (account: BankAccount) => {
    setEditingId(account.id);
    setBalanceInput(String(account.manualBalance));
    setBalanceError(null);
  };

  const cancelEditingBalance = () => {
    setEditingId(null);
    setBalanceInput("");
    setBalanceError(null);
  };

  const handleSaveBalance = async (account: BankAccount) => {
    setBalanceError(null);
    const parsed = Number(balanceInput);
    if (balanceInput.trim() === "" || !Number.isFinite(parsed)) {
      setBalanceError("Enter a valid numeric balance.");
      return;
    }

    const previousAccount = account;
    const optimisticTimestamp = new Date().toISOString();

    // Optimistic update
    setAccounts((prev) =>
      prev.map((item) =>
        item.id === account.id
          ? {
              ...item,
              manualBalance: parsed,
              lastBalanceUpdatedAt: optimisticTimestamp,
            }
          : item
      )
    );
    setSavingBalanceId(account.id);

    try {
      const res = await api.updateAccountBalance(account.id, parsed);
      setAccounts((prev) =>
        prev.map((item) => (item.id === account.id ? res.account : item))
      );
      setEditingId(null);
      setBalanceInput("");
    } catch (err) {
      // Revert optimistic update on failure
      setAccounts((prev) =>
        prev.map((item) => (item.id === account.id ? previousAccount : item))
      );
      setBalanceError(
        err instanceof ApiError ? err.message : "Failed to update balance."
      );
    } finally {
      setSavingBalanceId(null);
    }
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
              Manual Balance Tracking
            </p>
            <h1 className="mt-1 text-2xl font-bold tracking-tight">
              Bank Accounts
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
                Total Tracked
              </p>
              <p className="tabular-nums text-base font-bold">
                {formatCurrency(totalBalance, currency)}
              </p>
            </div>

            <button
              type="button"
              onClick={() => {
                setShowAddForm((v) => !v);
                setCreateError(null);
              }}
              className="rounded-xl px-4 py-2.5 text-sm font-semibold text-white transition-opacity hover:opacity-90"
              style={{ backgroundColor: "var(--accent-primary)" }}
            >
              {showAddForm ? "Close" : "+ Add Account"}
            </button>
          </div>
        </div>

        {/* Add Account Form */}
        {showAddForm && (
          <section
            aria-label="Add bank account"
            className="rounded-2xl border p-5"
            style={{
              backgroundColor: "var(--bg-surface)",
              borderColor: "var(--border-subtle)",
            }}
          >
            <h2 className="text-sm font-semibold">Add Bank Account</h2>
            <p
              className="mt-0.5 text-xs"
              style={{ color: "var(--text-secondary)" }}
            >
              Accounts detected from bank SMS appear automatically, or you can
              add one manually.
            </p>

            <form
              onSubmit={handleCreateAccount}
              className="mt-4 grid grid-cols-1 gap-4 sm:grid-cols-3"
            >
              <div>
                <label
                  htmlFor="bankName"
                  className="mb-1.5 block text-xs font-medium"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Bank Name
                </label>
                <input
                  id="bankName"
                  type="text"
                  value={bankName}
                  onChange={(e) => setBankName(e.target.value)}
                  placeholder="e.g. IOB, HDFC, SBI"
                  required
                  className="w-full rounded-xl border px-3 py-2 text-sm outline-none"
                  style={{
                    backgroundColor: "var(--bg-subtle)",
                    borderColor: "var(--border-subtle)",
                    color: "var(--text-primary)",
                  }}
                />
              </div>

              <div>
                <label
                  htmlFor="accountLast4"
                  className="mb-1.5 block text-xs font-medium"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Last 4 Digits
                </label>
                <input
                  id="accountLast4"
                  type="text"
                  value={accountLast4}
                  onChange={(e) => setAccountLast4(e.target.value)}
                  placeholder="e.g. 52 or XX52"
                  maxLength={8}
                  required
                  className="tabular-nums w-full rounded-xl border px-3 py-2 text-sm outline-none"
                  style={{
                    backgroundColor: "var(--bg-subtle)",
                    borderColor: "var(--border-subtle)",
                    color: "var(--text-primary)",
                  }}
                />
              </div>

              <div>
                <label
                  htmlFor="manualBalance"
                  className="mb-1.5 block text-xs font-medium"
                  style={{ color: "var(--text-secondary)" }}
                >
                  Current Balance ({currency})
                </label>
                <input
                  id="manualBalance"
                  type="number"
                  step="0.01"
                  value={initialBalance}
                  onChange={(e) => setInitialBalance(e.target.value)}
                  placeholder="0.00"
                  className="tabular-nums w-full rounded-xl border px-3 py-2 text-sm outline-none"
                  style={{
                    backgroundColor: "var(--bg-subtle)",
                    borderColor: "var(--border-subtle)",
                    color: "var(--text-primary)",
                  }}
                />
              </div>

              {createError && (
                <p
                  className="sm:col-span-3 text-xs font-medium"
                  style={{ color: "var(--semantic-debit)" }}
                >
                  {createError}
                </p>
              )}

              <div className="sm:col-span-3 flex items-center justify-end gap-2">
                <button
                  type="button"
                  onClick={() => setShowAddForm(false)}
                  className="rounded-xl border px-4 py-2 text-xs font-medium"
                  style={{
                    borderColor: "var(--border-subtle)",
                    color: "var(--text-secondary)",
                  }}
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={creating}
                  className="rounded-xl px-4 py-2 text-xs font-semibold text-white disabled:opacity-60"
                  style={{ backgroundColor: "var(--accent-primary)" }}
                >
                  {creating ? "Adding…" : "Save Account"}
                </button>
              </div>
            </form>
          </section>
        )}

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
              onClick={loadAccounts}
              className="rounded-lg border px-3 py-1.5 text-xs font-medium"
              style={{ borderColor: "var(--border-subtle)" }}
            >
              Retry
            </button>
          </div>
        )}

        {/* Accounts List */}
        {loading ? (
          <AccountsSkeleton />
        ) : accounts.length === 0 ? (
          <div
            className="rounded-2xl border p-10 text-center"
            style={{
              backgroundColor: "var(--bg-surface)",
              borderColor: "var(--border-subtle)",
            }}
          >
            <p className="text-sm font-semibold">No bank accounts yet</p>
            <p
              className="mt-1 text-xs"
              style={{ color: "var(--text-secondary)" }}
            >
              Add an account manually or sync bank SMS from the mobile app to
              track balances.
            </p>
          </div>
        ) : (
          <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
            {accounts.map((account) => {
              const isEditing = editingId === account.id;
              const isSaving = savingBalanceId === account.id;
              const last4Display = account.accountLast4.startsWith("XX")
                ? account.accountLast4
                : `XX${account.accountLast4}`;

              return (
                <article
                  key={account.id}
                  className="flex flex-col justify-between rounded-2xl border p-5"
                  style={{
                    backgroundColor: "var(--bg-surface)",
                    borderColor: "var(--border-subtle)",
                  }}
                >
                  <div className="flex items-start justify-between gap-3">
                    <div>
                      <div className="flex items-center gap-2">
                        <span className="text-base font-semibold tracking-tight">
                          {account.bankName}
                        </span>
                        <span
                          className="tabular-nums rounded-md px-2 py-0.5 text-xs font-medium"
                          style={{
                            backgroundColor: "var(--bg-subtle)",
                            color: "var(--text-secondary)",
                          }}
                        >
                          •{last4Display}
                        </span>
                      </div>
                      <p
                        className="mt-1 text-xs"
                        style={{ color: "var(--text-secondary)" }}
                      >
                        Updated{" "}
                        <span className="tabular-nums">
                          {formatDateTime(account.lastBalanceUpdatedAt)}
                        </span>
                      </p>
                    </div>

                    {!isEditing && (
                      <button
                        type="button"
                        onClick={() => startEditingBalance(account)}
                        className="rounded-lg border px-3 py-1.5 text-xs font-medium transition-colors hover:opacity-80"
                        style={{
                          borderColor: "var(--border-subtle)",
                          backgroundColor: "var(--bg-subtle)",
                          color: "var(--text-primary)",
                        }}
                      >
                        Update Balance
                      </button>
                    )}
                  </div>

                  <div
                    className="mt-5 border-t pt-4"
                    style={{ borderColor: "var(--border-subtle)" }}
                  >
                    {isEditing ? (
                      <div className="space-y-2">
                        <label
                          htmlFor={`balance-${account.id}`}
                          className="block text-[11px] font-medium uppercase tracking-wider"
                          style={{ color: "var(--text-secondary)" }}
                        >
                          New Balance ({currency})
                        </label>
                        <div className="flex items-center gap-2">
                          <input
                            id={`balance-${account.id}`}
                            type="number"
                            step="0.01"
                            value={balanceInput}
                            onChange={(e) => setBalanceInput(e.target.value)}
                            onKeyDown={(e) => {
                              if (e.key === "Enter") {
                                e.preventDefault();
                                void handleSaveBalance(account);
                              } else if (e.key === "Escape") {
                                cancelEditingBalance();
                              }
                            }}
                            autoFocus
                            className="tabular-nums w-full rounded-xl border px-3 py-2 text-sm font-semibold outline-none"
                            style={{
                              backgroundColor: "var(--bg-subtle)",
                              borderColor: "var(--accent-primary)",
                              color: "var(--text-primary)",
                            }}
                          />
                          <button
                            type="button"
                            disabled={isSaving}
                            onClick={() => void handleSaveBalance(account)}
                            className="shrink-0 rounded-xl px-3.5 py-2 text-xs font-semibold text-white disabled:opacity-60"
                            style={{ backgroundColor: "var(--accent-primary)" }}
                          >
                            {isSaving ? "Saving…" : "Save"}
                          </button>
                          <button
                            type="button"
                            disabled={isSaving}
                            onClick={cancelEditingBalance}
                            className="shrink-0 rounded-xl border px-3 py-2 text-xs font-medium"
                            style={{
                              borderColor: "var(--border-subtle)",
                              color: "var(--text-secondary)",
                            }}
                          >
                            Cancel
                          </button>
                        </div>
                        {balanceError && (
                          <p
                            className="text-xs font-medium"
                            style={{ color: "var(--semantic-debit)" }}
                          >
                            {balanceError}
                          </p>
                        )}
                      </div>
                    ) : (
                      <div className="flex items-baseline justify-between">
                        <span
                          className="text-xs font-medium uppercase tracking-wider"
                          style={{ color: "var(--text-secondary)" }}
                        >
                          Current Balance
                        </span>
                        <span className="tabular-nums text-2xl font-bold tracking-tight">
                          {formatCurrency(account.manualBalance, currency)}
                        </span>
                      </div>
                    )}
                  </div>
                </article>
              );
            })}
          </div>
        )}
      </div>
    </AppShell>
  );
}
