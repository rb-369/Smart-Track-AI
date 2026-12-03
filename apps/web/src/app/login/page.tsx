"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import React, { useEffect, useState } from "react";
import { ApiError } from "@/lib/api";
import { useAuth } from "@/lib/auth";
import { useTheme } from "@/lib/theme";

export default function LoginPage() {
  const router = useRouter();
  const { user, isLoading, login } = useAuth();
  const { theme, toggleTheme } = useTheme();

  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);

  useEffect(() => {
    if (!isLoading && user) {
      router.replace("/");
    }
  }, [isLoading, user, router]);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);

    const trimmedEmail = email.trim();
    if (!trimmedEmail || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(trimmedEmail)) {
      setError("Please enter a valid email address.");
      return;
    }
    if (!password) {
      setError("Please enter your password.");
      return;
    }

    setSubmitting(true);
    try {
      await login(trimmedEmail, password);
      router.replace("/");
    } catch (err) {
      if (err instanceof ApiError) {
        setError(err.message);
      } else {
        setError("Unable to sign in. Please check your connection.");
      }
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <div
      className="flex min-h-screen flex-col justify-between px-4 py-8 sm:px-6"
      style={{
        backgroundColor: "var(--bg-canvas)",
        color: "var(--text-primary)",
      }}
    >
      <div className="mx-auto flex w-full max-w-md items-center justify-between">
        <div className="flex items-center gap-2.5">
          <span
            className="flex h-8 w-8 items-center justify-center rounded-lg text-xs font-bold text-white"
            style={{ backgroundColor: "var(--accent-primary)" }}
          >
            ST
          </span>
          <span className="text-sm font-semibold tracking-tight">
            Smart-Track-AI
          </span>
        </div>
        <button
          type="button"
          onClick={toggleTheme}
          className="rounded-lg border px-3 py-1.5 text-xs font-medium"
          style={{
            borderColor: "var(--border-subtle)",
            backgroundColor: "var(--bg-surface)",
            color: "var(--text-secondary)",
          }}
        >
          {theme === "light" ? "Obsidian Dark" : "Warm Stone"}
        </button>
      </div>

      <div className="mx-auto my-8 w-full max-w-md">
        <div
          className="rounded-2xl border p-6 sm:p-8"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        >
          <div className="mb-6">
            <h1 className="text-2xl font-semibold tracking-tight">
              Sign in to your ledger
            </h1>
            <p
              className="mt-1.5 text-sm"
              style={{ color: "var(--text-secondary)" }}
            >
              Review bank SMS transactions, context notes, and spending pace.
            </p>
          </div>

          {error && (
            <div
              role="alert"
              className="mb-5 rounded-xl border px-4 py-3 text-sm"
              style={{
                borderColor: "rgba(185, 28, 28, 0.3)",
                backgroundColor: "rgba(185, 28, 28, 0.08)",
                color: "var(--semantic-debit)",
              }}
            >
              {error}
            </div>
          )}

          <form onSubmit={handleSubmit} noValidate className="space-y-4">
            <div>
              <label
                htmlFor="email"
                className="mb-1.5 block text-xs font-medium uppercase tracking-wider"
                style={{ color: "var(--text-secondary)" }}
              >
                Email
              </label>
              <input
                id="email"
                type="email"
                autoComplete="email"
                value={email}
                onChange={(e) => setEmail(e.target.value)}
                placeholder="you@example.com"
                className="w-full rounded-xl border px-3.5 py-2.5 text-sm outline-none transition-colors"
                style={{
                  borderColor: "var(--border-subtle)",
                  backgroundColor: "var(--bg-subtle)",
                  color: "var(--text-primary)",
                }}
              />
            </div>

            <div>
              <label
                htmlFor="password"
                className="mb-1.5 block text-xs font-medium uppercase tracking-wider"
                style={{ color: "var(--text-secondary)" }}
              >
                Password
              </label>
              <input
                id="password"
                type="password"
                autoComplete="current-password"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                placeholder="••••••••"
                className="w-full rounded-xl border px-3.5 py-2.5 text-sm outline-none transition-colors"
                style={{
                  borderColor: "var(--border-subtle)",
                  backgroundColor: "var(--bg-subtle)",
                  color: "var(--text-primary)",
                }}
              />
            </div>

            <button
              type="submit"
              disabled={submitting}
              className="mt-2 w-full rounded-xl px-4 py-2.5 text-sm font-semibold text-white transition-opacity disabled:opacity-60"
              style={{ backgroundColor: "var(--accent-primary)" }}
            >
              {submitting ? "Signing in…" : "Sign in"}
            </button>
          </form>

          <p
            className="mt-6 text-center text-sm"
            style={{ color: "var(--text-secondary)" }}
          >
            New to Smart-Track-AI?{" "}
            <Link
              href="/register"
              className="font-semibold underline-offset-4 hover:underline"
              style={{ color: "var(--accent-primary)" }}
            >
              Create an account
            </Link>
          </p>
        </div>
      </div>

      <div
        className="mx-auto w-full max-w-md text-center text-xs"
        style={{ color: "var(--text-secondary)" }}
      >
        Privacy-first personal expense intelligence
      </div>
    </div>
  );
}
