const API_BASE_URL =
  process.env.NEXT_PUBLIC_API_URL?.replace(/\/+$/, "") ||
  "http://localhost:4000";

const ACCESS_TOKEN_KEY = "st_access_token";
const REFRESH_TOKEN_KEY = "st_refresh_token";
const USER_KEY = "st_user";

export interface User {
  id: string;
  email: string;
  name: string;
  currency: string;
  monthlyBudget?: number;
}

export interface AuthResponse {
  user: User;
  accessToken: string;
  refreshToken: string;
}

export interface Transaction {
  id: string;
  userId: string;
  accountId: string | null;
  direction: "debit" | "credit";
  amount: number;
  currency: string;
  merchantRaw: string;
  merchantNormalized: string;
  refId: string | null;
  dedupeKey: string;
  occurredAt: string;
  source: "bank_sms" | "manual";
  rawSmsMasked: string;
  rawSmsBalance: number | null;
  category: string;
  categorySource: "rule" | "ml" | "llm" | "user";
  categoryConfidence: number;
  status: "needs_context" | "completed";
  userContext: {
    note: string;
    tags: string[];
    updatedAt: string;
  };
  isAnomaly: boolean;
  anomalyReason: string | null;
  createdAt: string;
  updatedAt: string;
}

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

export interface ForecastInfo {
  projectedSpend?: number;
  projectedTotal?: number;
  currentSpend: number;
  daysElapsed: number;
  daysInMonth: number;
  method?: string;
}

export interface MerchantAggregateItem {
  merchant: string;
  amount: number;
  count: number;
}

export interface OverviewResponse {
  month: string;
  totalSpend: number;
  totalCredit: number;
  needsContextCount: number;
  categoryBreakdown: CategoryBreakdownItem[];
  dailySeries: DailySeriesItem[];
  topMerchants?: MerchantAggregateItem[];
  topIncomeSources?: MerchantAggregateItem[];
  forecast: ForecastInfo;
  anomalies: unknown[];
  subscriptions: unknown[];
}

export interface TransactionsListResponse {
  transactions: Transaction[];
  needsContextCount: number;
}

export interface BankAccount {
  id: string;
  userId: string;
  bankName: string;
  accountLast4: string;
  manualBalance: number;
  lastBalanceUpdatedAt: string;
  createdAt: string;
  updatedAt: string;
}

export interface SubscriptionItem {
  id: string;
  userId: string;
  merchantNormalized: string;
  averageAmount: number;
  cadenceDays: number;
  nextExpectedDate: string;
  confidence: number;
  transactionIds: string[];
  createdAt: string;
  updatedAt: string;
}

export interface InsightItem {
  id: string;
  userId: string;
  type: string;
  title: string;
  narrative: string;
  citedTransactionIds: string[];
  period: string;
  modelName?: string;
  provider?: string;
  createdAt: string;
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
  weekday: number;
  debit: number;
  credit: number;
  count: number;
}

export interface AnalyticsTrendsResponse {
  month: string;
  totalSpend: number;
  totalCredit: number;
  savingsRate: number;
  activeSpendDays: number;
  categoryBreakdown: Array<{ category: string; amount: number; count: number }>;
  monthlyTrend: MonthlyTrendItem[];
  weeklyBreakdown: WeeklyBreakdownItem[];
  weekdayBreakdown: WeekdayBreakdownItem[];
  dailyHeatmap: HeatmapDayItem[];
}

export interface AskInsightResponse {
  insight: InsightItem;
  answer: string;
  citedTransactionIds: string[];
  modelName?: string;
  provider?: string;
}

export class ApiError extends Error {
  status: number;
  details?: unknown;

  constructor(status: number, message: string, details?: unknown) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.details = details;
  }
}

export function getStoredTokens(): {
  accessToken: string | null;
  refreshToken: string | null;
} {
  if (typeof window === "undefined") {
    return { accessToken: null, refreshToken: null };
  }
  return {
    accessToken: window.localStorage.getItem(ACCESS_TOKEN_KEY),
    refreshToken: window.localStorage.getItem(REFRESH_TOKEN_KEY),
  };
}

export function setStoredAuth(
  accessToken: string,
  refreshToken: string,
  user?: User
): void {
  if (typeof window === "undefined") return;
  window.localStorage.setItem(ACCESS_TOKEN_KEY, accessToken);
  window.localStorage.setItem(REFRESH_TOKEN_KEY, refreshToken);
  if (user) {
    window.localStorage.setItem(USER_KEY, JSON.stringify(user));
  }
}

export function getStoredUser(): User | null {
  if (typeof window === "undefined") return null;
  const raw = window.localStorage.getItem(USER_KEY);
  if (!raw) return null;
  try {
    return JSON.parse(raw) as User;
  } catch {
    return null;
  }
}

export function clearStoredAuth(): void {
  if (typeof window === "undefined") return;
  window.localStorage.removeItem(ACCESS_TOKEN_KEY);
  window.localStorage.removeItem(REFRESH_TOKEN_KEY);
  window.localStorage.removeItem(USER_KEY);
}

let inflightRefresh: Promise<string | null> | null = null;

async function refreshAccessToken(): Promise<string | null> {
  if (inflightRefresh) {
    return inflightRefresh;
  }

  inflightRefresh = (async () => {
    const { refreshToken } = getStoredTokens();
    if (!refreshToken) {
      return null;
    }

    try {
      const res = await fetch(`${API_BASE_URL}/api/auth/refresh`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ refreshToken }),
      });

      if (!res.ok) {
        return null;
      }

      const data = (await res.json()) as {
        accessToken: string;
        refreshToken: string;
      };
      setStoredAuth(data.accessToken, data.refreshToken);
      return data.accessToken;
    } catch {
      return null;
    }
  })().finally(() => {
    inflightRefresh = null;
  });

  return inflightRefresh;
}

function redirectToLogin(): void {
  clearStoredAuth();
  if (typeof window !== "undefined" && window.location.pathname !== "/login") {
    window.location.assign("/login");
  }
}

export interface RequestOptions extends RequestInit {
  skipAuth?: boolean;
  skipRefresh?: boolean;
}

/**
 * Typed fetch wrapper against NEXT_PUBLIC_API_URL with automatic 401 token refresh.
 */
export async function apiFetch<T>(
  path: string,
  options: RequestOptions = {}
): Promise<T> {
  const { skipAuth = false, skipRefresh = false, headers, ...rest } = options;

  const buildHeaders = (token: string | null): HeadersInit => {
    const base: Record<string, string> = {
      ...(rest.body ? { "Content-Type": "application/json" } : {}),
      ...(headers as Record<string, string> | undefined),
    };
    if (!skipAuth && token) {
      base.Authorization = `Bearer ${token}`;
    }
    return base;
  };

  const { accessToken } = getStoredTokens();
  const url = `${API_BASE_URL}${path.startsWith("/") ? path : `/${path}`}`;

  let response = await fetch(url, {
    ...rest,
    headers: buildHeaders(accessToken),
  });

  if (response.status === 401 && !skipAuth && !skipRefresh) {
    const newAccessToken = await refreshAccessToken();
    if (newAccessToken) {
      response = await fetch(url, {
        ...rest,
        headers: buildHeaders(newAccessToken),
      });
    } else {
      redirectToLogin();
      throw new ApiError(401, "Session expired. Please sign in again.");
    }
  }

  if (response.status === 401 && !skipAuth) {
    redirectToLogin();
  }

  let payload: unknown = null;
  const contentType = response.headers.get("content-type") ?? "";
  if (contentType.includes("application/json")) {
    payload = await response.json().catch(() => null);
  }

  if (!response.ok) {
    const errObj = payload as { error?: string; message?: string; details?: unknown } | null;
    const message =
      errObj?.error || errObj?.message || `Request failed (${response.status})`;
    throw new ApiError(response.status, message, errObj?.details);
  }

  return payload as T;
}

export const api = {
  login(body: { email: string; password: string }) {
    return apiFetch<AuthResponse>("/api/auth/login", {
      method: "POST",
      body: JSON.stringify(body),
      skipAuth: true,
    });
  },

  register(body: {
    name: string;
    email: string;
    password: string;
    currency?: string;
  }) {
    return apiFetch<AuthResponse>("/api/auth/register", {
      method: "POST",
      body: JSON.stringify(body),
      skipAuth: true,
    });
  },

  logout(refreshToken?: string | null) {
    return apiFetch<{ ok: boolean }>("/api/auth/logout", {
      method: "POST",
      body: JSON.stringify(refreshToken ? { refreshToken } : {}),
      skipRefresh: true,
    });
  },

  me() {
    return apiFetch<{ user: User }>("/api/auth/me");
  },

  updateMe(body: { name?: string; currency?: string; monthlyBudget?: number }) {
    return apiFetch<{ user: User }>("/api/auth/me", {
      method: "PATCH",
      body: JSON.stringify(body),
    });
  },

  getOverview(month?: string) {
    const qs = month ? `?month=${encodeURIComponent(month)}` : "";
    return apiFetch<OverviewResponse>(`/api/analytics/overview${qs}`);
  },

  listTransactions(params?: {
    status?: "needs_context" | "completed";
    category?: string;
    q?: string;
    limit?: number;
    offset?: number;
  }) {
    const search = new URLSearchParams();
    if (params?.status) search.set("status", params.status);
    if (params?.category) search.set("category", params.category);
    if (params?.q) search.set("q", params.q);
    if (params?.limit !== undefined) search.set("limit", String(params.limit));
    if (params?.offset !== undefined) search.set("offset", String(params.offset));
    const qs = search.toString();
    return apiFetch<TransactionsListResponse>(
      `/api/transactions${qs ? `?${qs}` : ""}`
    );
  },

  createTransaction(body: {
    direction: "debit" | "credit";
    amount: number;
    merchantRaw: string;
    category?: string;
    note?: string;
    tags?: string[];
    accountId?: string;
    occurredAt?: string;
  }) {
    return apiFetch<{ transaction: Transaction }>("/api/transactions", {
      method: "POST",
      body: JSON.stringify(body),
    });
  },

  deleteTransaction(id: string) {
    return apiFetch<{ deleted: boolean; id: string }>(
      `/api/transactions/${encodeURIComponent(id)}`,
      { method: "DELETE" }
    );
  },

  patchTransactionContext(
    id: string,
    body: { note?: string; tags?: string[]; category?: string }
  ) {
    return apiFetch<{ transaction: Transaction }>(
      `/api/transactions/${encodeURIComponent(id)}/context`,
      {
        method: "PATCH",
        body: JSON.stringify(body),
      }
    );
  },

  getAccounts() {
    return apiFetch<{ accounts: BankAccount[] }>("/api/accounts");
  },

  createAccount(data: {
    bankName: string;
    accountLast4: string;
    manualBalance?: number;
  }) {
    return apiFetch<{ account: BankAccount }>("/api/accounts", {
      method: "POST",
      body: JSON.stringify(data),
    });
  },

  updateAccountBalance(id: string, manualBalance: number) {
    return apiFetch<{ account: BankAccount }>(
      `/api/accounts/${encodeURIComponent(id)}/balance`,
      {
        method: "PATCH",
        body: JSON.stringify({ manualBalance }),
      }
    );
  },

  deleteAccount(id: string) {
    return apiFetch<{ deleted: boolean; id: string }>(
      `/api/accounts/${encodeURIComponent(id)}`,
      { method: "DELETE" }
    );
  },

  getSubscriptions() {
    return apiFetch<{ subscriptions: SubscriptionItem[] }>("/api/subscriptions");
  },

  getAnomalies() {
    return apiFetch<{ anomalies: Transaction[] }>("/api/analytics/anomalies");
  },

  getAnalyticsTrends(params?: { month?: string; months?: number }) {
    const query = new URLSearchParams();
    if (params?.month) query.set("month", params.month);
    if (params?.months) query.set("months", String(params.months));
    const qs = query.toString();
    return apiFetch<AnalyticsTrendsResponse>(
      `/api/analytics/trends${qs ? `?${qs}` : ""}`
    );
  },

  askInsight(question: string, month?: string) {
    return apiFetch<AskInsightResponse>("/api/insights/ask", {
      method: "POST",
      body: JSON.stringify(month ? { question, month } : { question }),
    });
  },

  getInsights() {
    return apiFetch<{ insights: InsightItem[] }>("/api/insights");
  },
};
