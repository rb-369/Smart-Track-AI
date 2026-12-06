"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import React, { useEffect, useState } from "react";
import { useAuth } from "@/lib/auth";
import { useTheme } from "@/lib/theme";

interface NavItem {
  label: string;
  href: string;
  icon: (active: boolean) => React.ReactNode;
}

const NAV_ITEMS: NavItem[] = [
  {
    label: "Overview",
    href: "/",
    icon: (active) => (
      <svg
        width="18"
        height="18"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth={active ? "2" : "1.6"}
        strokeLinecap="round"
        strokeLinejoin="round"
        aria-hidden="true"
      >
        <rect x="3" y="3" width="7" height="9" rx="1.5" />
        <rect x="14" y="3" width="7" height="5" rx="1.5" />
        <rect x="14" y="12" width="7" height="9" rx="1.5" />
        <rect x="3" y="16" width="7" height="5" rx="1.5" />
      </svg>
    ),
  },
  {
    label: "Analytics",
    href: "/analytics",
    icon: (active) => (
      <svg
        width="18"
        height="18"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth={active ? "2" : "1.6"}
        strokeLinecap="round"
        strokeLinejoin="round"
        aria-hidden="true"
      >
        <path d="M21.21 15.89A10 10 0 1 1 8 2.83" />
        <path d="M22 12A10 10 0 0 0 12 2v10z" />
      </svg>
    ),
  },
  {
    label: "Transactions",
    href: "/transactions",
    icon: (active) => (
      <svg
        width="18"
        height="18"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth={active ? "2" : "1.6"}
        strokeLinecap="round"
        strokeLinejoin="round"
        aria-hidden="true"
      >
        <path d="M8 6h13" />
        <path d="M8 12h13" />
        <path d="M8 18h13" />
        <path d="M3 6h.01" />
        <path d="M3 12h.01" />
        <path d="M3 18h.01" />
      </svg>
    ),
  },
  {
    label: "Subscriptions",
    href: "/subscriptions",
    icon: (active) => (
      <svg
        width="18"
        height="18"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth={active ? "2" : "1.6"}
        strokeLinecap="round"
        strokeLinejoin="round"
        aria-hidden="true"
      >
        <path d="M21 12a9 9 0 1 1-9-9c2.52 0 4.93 1 6.74 2.74L21 8" />
        <path d="M21 3v5h-5" />
      </svg>
    ),
  },
  {
    label: "Accounts",
    href: "/accounts",
    icon: (active) => (
      <svg
        width="18"
        height="18"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth={active ? "2" : "1.6"}
        strokeLinecap="round"
        strokeLinejoin="round"
        aria-hidden="true"
      >
        <rect x="2" y="5" width="20" height="14" rx="2" />
        <path d="M2 10h20" />
      </svg>
    ),
  },
  {
    label: "AI Insights",
    href: "/insights",
    icon: (active) => (
      <svg
        width="18"
        height="18"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth={active ? "2" : "1.6"}
        strokeLinecap="round"
        strokeLinejoin="round"
        aria-hidden="true"
      >
        <path d="M12 3l1.9 5.8a2 2 0 0 0 1.3 1.3L21 12l-5.8 1.9a2 2 0 0 0-1.3 1.3L12 21l-1.9-5.8a2 2 0 0 0-1.3-1.3L3 12l5.8-1.9a2 2 0 0 0 1.3-1.3L12 3z" />
      </svg>
    ),
  },
];

function ThemeToggleButton() {
  const { theme, toggleTheme } = useTheme();
  return (
    <button
      type="button"
      onClick={toggleTheme}
      aria-label={`Switch to ${theme === "light" ? "dark" : "light"} theme`}
      className="flex items-center gap-2 rounded-lg border px-3 py-1.5 text-xs font-medium transition-colors"
      style={{
        borderColor: "var(--border-subtle)",
        backgroundColor: "var(--bg-subtle)",
        color: "var(--text-primary)",
      }}
    >
      {theme === "light" ? (
        <>
          <svg
            width="14"
            height="14"
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth="1.8"
            strokeLinecap="round"
            strokeLinejoin="round"
            aria-hidden="true"
          >
            <path d="M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z" />
          </svg>
          <span>Obsidian</span>
        </>
      ) : (
        <>
          <svg
            width="14"
            height="14"
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth="1.8"
            strokeLinecap="round"
            strokeLinejoin="round"
            aria-hidden="true"
          >
            <circle cx="12" cy="12" r="4" />
            <path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41" />
          </svg>
          <span>Warm Stone</span>
        </>
      )}
    </button>
  );
}

/**
 * Crisp Editorial Fintech App Shell with left navigation rail, mobile drawer + bottom bar,
 * theme toggle, user profile footer, and auth protection.
 */
export function AppShell({
  children,
  needsContextCount,
}: {
  children: React.ReactNode;
  needsContextCount?: number;
}) {
  const pathname = usePathname();
  const router = useRouter();
  const { user, isLoading, logout } = useAuth();
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false);

  useEffect(() => {
    if (!isLoading && !user) {
      router.replace("/login");
    }
  }, [isLoading, user, router]);

  useEffect(() => {
    setMobileMenuOpen(false);
  }, [pathname]);

  if (isLoading || !user) {
    return (
      <div
        className="flex min-h-screen items-center justify-center"
        style={{ backgroundColor: "var(--bg-canvas)" }}
      >
        <div className="flex flex-col items-center gap-3">
          <div
            className="h-8 w-8 animate-spin rounded-full border-2 border-t-transparent"
            style={{
              borderColor: "var(--border-subtle)",
              borderTopColor: "var(--accent-primary)",
            }}
          />
          <p
            className="text-xs font-medium tracking-wide uppercase"
            style={{ color: "var(--text-secondary)" }}
          >
            Loading workspace…
          </p>
        </div>
      </div>
    );
  }

  const initials = user.name
    .split(" ")
    .map((p) => p[0])
    .filter(Boolean)
    .slice(0, 2)
    .join("")
    .toUpperCase();

  const handleLogout = async () => {
    await logout();
    router.replace("/login");
  };

  return (
    <div
      className="flex min-h-screen flex-col md:flex-row"
      style={{
        backgroundColor: "var(--bg-canvas)",
        color: "var(--text-primary)",
      }}
    >
      {/* Desktop Left Rail */}
      <aside
        className="hidden w-64 shrink-0 flex-col justify-between border-r md:flex"
        style={{
          backgroundColor: "var(--bg-surface)",
          borderColor: "var(--border-subtle)",
        }}
      >
        <div className="p-5">
          <Link href="/" className="flex items-center gap-2.5 px-2 py-1">
            <span
              className="flex h-8 w-8 items-center justify-center rounded-lg text-xs font-bold text-white"
              style={{ backgroundColor: "var(--accent-primary)" }}
            >
              ST
            </span>
            <div className="flex flex-col">
              <span className="text-sm font-semibold tracking-tight">
                Smart-Track-AI
              </span>
              <span
                className="text-[11px]"
                style={{ color: "var(--text-secondary)" }}
              >
                Editorial Ledger
              </span>
            </div>
          </Link>

          <nav className="mt-7 flex flex-col gap-1" aria-label="Primary">
            {NAV_ITEMS.map((item) => {
              const active =
                item.href === "/"
                  ? pathname === "/"
                  : pathname.startsWith(item.href);
              return (
                <Link
                  key={item.href}
                  href={item.href}
                  className="flex items-center justify-between rounded-xl px-3 py-2.5 text-sm font-medium transition-colors"
                  style={{
                    backgroundColor: active
                      ? "var(--bg-subtle)"
                      : "transparent",
                    color: active
                      ? "var(--accent-primary)"
                      : "var(--text-secondary)",
                  }}
                >
                  <span className="flex items-center gap-3">
                    {item.icon(active)}
                    <span>{item.label}</span>
                  </span>
                  {item.href === "/transactions" &&
                    typeof needsContextCount === "number" &&
                    needsContextCount > 0 && (
                      <span
                        className="tabular-nums rounded-full px-2 py-0.5 text-[11px] font-semibold"
                        style={{
                          backgroundColor: "rgba(180, 83, 9, 0.12)",
                          color: "var(--semantic-warning)",
                        }}
                      >
                        {needsContextCount}
                      </span>
                    )}
                </Link>
              );
            })}
          </nav>
        </div>

        {/* Profile & Theme Footer */}
        <div
          className="border-t p-4"
          style={{ borderColor: "var(--border-subtle)" }}
        >
          <div className="mb-3 flex items-center justify-between">
            <span
              className="text-[11px] font-medium uppercase tracking-wider"
              style={{ color: "var(--text-secondary)" }}
            >
              Theme
            </span>
            <ThemeToggleButton />
          </div>

          <div
            className="flex items-center justify-between gap-2 rounded-xl border p-2.5"
            style={{
              borderColor: "var(--border-subtle)",
              backgroundColor: "var(--bg-canvas)",
            }}
          >
            <div className="flex min-w-0 items-center gap-2.5">
              <div
                className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full text-xs font-semibold text-white"
                style={{ backgroundColor: "var(--accent-primary)" }}
              >
                {initials || "U"}
              </div>
              <div className="min-w-0">
                <p className="truncate text-xs font-semibold">{user.name}</p>
                <p
                  className="truncate text-[11px]"
                  style={{ color: "var(--text-secondary)" }}
                >
                  {user.email}
                </p>
              </div>
            </div>
            <button
              type="button"
              onClick={handleLogout}
              title="Sign out"
              aria-label="Sign out"
              className="shrink-0 rounded-lg p-1.5 transition-colors hover:opacity-80"
              style={{ color: "var(--text-secondary)" }}
            >
              <svg
                width="16"
                height="16"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="1.75"
                strokeLinecap="round"
                strokeLinejoin="round"
              >
                <path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4" />
                <polyline points="16 17 21 12 16 7" />
                <line x1="21" y1="12" x2="9" y2="12" />
              </svg>
            </button>
          </div>
        </div>
      </aside>

      {/* Mobile Header */}
      <header
        className="flex items-center justify-between border-b px-4 py-3 md:hidden"
        style={{
          backgroundColor: "var(--bg-surface)",
          borderColor: "var(--border-subtle)",
        }}
      >
        <Link href="/" className="flex items-center gap-2">
          <span
            className="flex h-7 w-7 items-center justify-center rounded-lg text-xs font-bold text-white"
            style={{ backgroundColor: "var(--accent-primary)" }}
          >
            ST
          </span>
          <span className="text-sm font-semibold tracking-tight">
            Smart-Track-AI
          </span>
        </Link>
        <div className="flex items-center gap-2">
          <ThemeToggleButton />
          <button
            type="button"
            onClick={() => setMobileMenuOpen((v) => !v)}
            aria-label="Toggle navigation menu"
            className="rounded-lg border p-1.5"
            style={{
              borderColor: "var(--border-subtle)",
              backgroundColor: "var(--bg-subtle)",
            }}
          >
            <svg
              width="18"
              height="18"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="1.8"
              strokeLinecap="round"
            >
              <path d="M4 6h16M4 12h16M4 18h16" />
            </svg>
          </button>
        </div>
      </header>

      {/* Mobile Drawer */}
      {mobileMenuOpen && (
        <div
          className="border-b px-4 py-3 md:hidden"
          style={{
            backgroundColor: "var(--bg-surface)",
            borderColor: "var(--border-subtle)",
          }}
        >
          <nav className="flex flex-col gap-1" aria-label="Mobile drawer">
            {NAV_ITEMS.map((item) => {
              const active =
                item.href === "/"
                  ? pathname === "/"
                  : pathname.startsWith(item.href);
              return (
                <Link
                  key={item.href}
                  href={item.href}
                  className="flex items-center justify-between rounded-xl px-3 py-2 text-sm font-medium"
                  style={{
                    backgroundColor: active
                      ? "var(--bg-subtle)"
                      : "transparent",
                    color: active
                      ? "var(--accent-primary)"
                      : "var(--text-secondary)",
                  }}
                >
                  <span className="flex items-center gap-3">
                    {item.icon(active)}
                    <span>{item.label}</span>
                  </span>
                </Link>
              );
            })}
          </nav>
          <div
            className="mt-3 flex items-center justify-between border-t pt-3"
            style={{ borderColor: "var(--border-subtle)" }}
          >
            <div className="min-w-0">
              <p className="truncate text-xs font-semibold">{user.name}</p>
              <p
                className="truncate text-[11px]"
                style={{ color: "var(--text-secondary)" }}
              >
                {user.email}
              </p>
            </div>
            <button
              type="button"
              onClick={handleLogout}
              className="rounded-lg border px-3 py-1.5 text-xs font-medium"
              style={{
                borderColor: "var(--border-subtle)",
                color: "var(--semantic-debit)",
              }}
            >
              Sign out
            </button>
          </div>
        </div>
      )}

      {/* Main Content Canvas */}
      <main className="flex-1 pb-20 md:pb-10">
        <div className="mx-auto w-full max-w-[1280px] px-4 py-6 sm:px-6 lg:px-8">
          {children}
        </div>
      </main>

      {/* Mobile Bottom Nav */}
      <nav
        aria-label="Mobile bottom navigation"
        className="fixed inset-x-0 bottom-0 z-30 grid grid-cols-5 border-t md:hidden"
        style={{
          backgroundColor: "var(--bg-surface)",
          borderColor: "var(--border-subtle)",
        }}
      >
        {NAV_ITEMS.map((item) => {
          const active =
            item.href === "/"
              ? pathname === "/"
              : pathname.startsWith(item.href);
          return (
            <Link
              key={item.href}
              href={item.href}
              className="relative flex flex-col items-center justify-center gap-1 py-2 text-[10px] font-medium"
              style={{
                color: active
                  ? "var(--accent-primary)"
                  : "var(--text-secondary)",
              }}
            >
              {item.icon(active)}
              <span className="truncate">{item.label.split(" ")[0]}</span>
              {item.href === "/transactions" &&
                typeof needsContextCount === "number" &&
                needsContextCount > 0 && (
                  <span
                    className="tabular-nums absolute top-1.5 right-3 rounded-full px-1.5 text-[9px] font-bold text-white"
                    style={{ backgroundColor: "var(--semantic-warning)" }}
                  >
                    {needsContextCount}
                  </span>
                )}
            </Link>
          );
        })}
      </nav>
    </div>
  );
}
