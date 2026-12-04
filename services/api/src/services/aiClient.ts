import { config } from "../config.js";
import type { CategorySource, TransactionDirection } from "../models/Transaction.js";

export interface CategorizeInput {
  userId: string;
  merchantRaw: string;
  merchantNormalized: string;
  amount: number;
  direction: TransactionDirection;
}

export interface CategorizeResult {
  category: string;
  categorySource: CategorySource;
  categoryConfidence: number;
}

const DEFAULT_CATEGORIZE_FALLBACK: CategorizeResult = {
  category: "Uncategorized",
  categorySource: "rule",
  categoryConfidence: 0,
};

async function postToAi<T>(path: string, body: unknown): Promise<T> {
  const baseUrl = config.AI_SERVICE_URL.replace(/\/+$/, "");
  const response = await fetch(`${baseUrl}${path}`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "X-Internal-Secret": config.INTERNAL_API_SECRET,
    },
    body: JSON.stringify(body),
  });

  if (!response.ok) {
    throw new Error(`AI service ${path} failed with status ${response.status}`);
  }

  return (await response.json()) as T;
}

function isValidCategorySource(value: unknown): value is CategorySource {
  return value === "rule" || value === "ml" || value === "llm" || value === "user";
}

/**
 * HTTP client for communicating with the internal Python AI/ML service.
 */
export const aiClient = {
  /**
   * Categorize a transaction using the hybrid AI pipeline.
   * Falls back to Uncategorized (rule, confidence 0) if the AI service fails.
   */
  async categorize(input: CategorizeInput): Promise<CategorizeResult> {
    try {
      const data = await postToAi<Partial<CategorizeResult>>("/internal/categorize", input);
      if (
        typeof data.category === "string" &&
        data.category.trim().length > 0 &&
        isValidCategorySource(data.categorySource) &&
        typeof data.categoryConfidence === "number" &&
        Number.isFinite(data.categoryConfidence)
      ) {
        return {
          category: data.category,
          categorySource: data.categorySource,
          categoryConfidence: data.categoryConfidence,
        };
      }
      console.warn("[aiClient.categorize] Invalid response payload, using fallback");
      return { ...DEFAULT_CATEGORIZE_FALLBACK };
    } catch (err) {
      console.warn("[aiClient.categorize] AI service unavailable, using fallback:", err);
      return { ...DEFAULT_CATEGORIZE_FALLBACK };
    }
  },

  /**
   * Upsert a transaction into Qdrant RAG vector store.
   * Logs a warning on failure without failing the caller.
   */
  async upsertRag(userId: string, transaction: Record<string, unknown>): Promise<void> {
    try {
      await postToAi("/internal/rag/upsert", { userId, transaction });
    } catch (err) {
      console.warn("[aiClient.upsertRag] Failed to upsert RAG vector:", err);
    }
  },

  /**
   * Trigger personal ML model retraining for a user.
   * Logs a warning on failure without throwing.
   */
  async retrainMl(
    userId: string,
    labeledTransactions: Record<string, unknown>[]
  ): Promise<void> {
    try {
      await postToAi("/internal/ml/retrain", { userId, labeledTransactions });
    } catch (err) {
      console.warn("[aiClient.retrainMl] Failed to trigger ML retrain:", err);
    }
  },

  /**
   * Run anomaly detection, forecasting, and subscription analysis.
   */
  async runAnalytics(
    userId: string,
    transactions: Record<string, unknown>[]
  ): Promise<Record<string, unknown> | null> {
    try {
      return await postToAi<Record<string, unknown>>("/internal/analytics/run", {
        userId,
        transactions,
      });
    } catch (err) {
      console.warn("[aiClient.runAnalytics] Failed to run analytics:", err);
      return null;
    }
  },

  /**
   * Ask grounded RAG Q&A insights question.
   */
  async askInsights(
    userId: string,
    question: string,
    aggregates: Record<string, unknown>,
    transactions: Record<string, unknown>[]
  ): Promise<Record<string, unknown> | null> {
    try {
      return await postToAi<Record<string, unknown>>("/internal/insights/ask", {
        userId,
        question,
        aggregates,
        transactions,
      });
    } catch (err) {
      console.warn("[aiClient.askInsights] Failed to ask insights:", err);
      return null;
    }
  },
};
