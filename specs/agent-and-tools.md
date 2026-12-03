# AI/ML, Qdrant RAG & LLM Specification — Smart-Track-AI

## 1. Configurable LLM Adapter (`services/ai/llm/`)
- Controlled via environment variables:
  - `LLM_PROVIDER`: `gemini` | `nvidia` | `openrouter` | `ollama` | `openai`
  - `LLM_MODEL`: provider-specific model name
  - `LLM_API_KEY` / `LLM_BASE_URL`
- Unified async interface: `generate(system_prompt: str, user_prompt: str, json_mode: bool = False) -> str`.
- **PII Scrubber:** Runs before every external provider call (skipped only when `LLM_PROVIDER=ollama` if desired, though scrubbing by default is safer). Masks `a/c XXXXX52`, phone numbers, and ref IDs.

## 2. Embeddings & Qdrant RAG (`services/ai/rag/`)
- **Embedding Model:** Local `sentence-transformers/all-MiniLM-L6-v2` (runs in Python, zero external data leakage).
- **Retrieval:** Every Qdrant search applies `Filter(must=[FieldCondition(key="userId", match=MatchValue(value=user_id))])`.
- **Grounded Q&A / Explainable Insights:**
  1. Compute deterministic MongoDB aggregations for the requested timeframe (total spend, category breakdown, month-over-month delta).
  2. Query Qdrant for top-k relevant transactions matching the user's question or anomaly/pattern shift.
  3. Pass *both* the exact aggregate numbers and retrieved transaction summaries (with IDs) to the LLM.
  4. Prompt instructs the LLM to cite only observed amounts/merchants/IDs and never invent figures.

## 3. ML Pipeline (`services/ai/ml/`)
1. **Transaction Categorization (Hybrid Cold-Start):**
   - **Stage 1 (Rules):** Fast regex/keyword dictionary for common Indian UPI handles & merchants (Swiggy, Zomato, Uber, Jio, Amazon, IRCTC, etc.).
   - **Stage 2 (Personal ML):** If `labeledCount >= 50` for `userId`, load per-user `TF-IDF + XGBoost` (or `LogisticRegression` / `LinearSVC` fallback if single-class edge case) model trained on user-confirmed transactions (`categorySource == "user"` or `status == "completed"`).
   - **Stage 3 (LLM Zero-Shot Fallback):** If confidence < 0.65 and no rule matched, classify via LLM adapter.
   - **Retraining:** Background endpoint/task retrains per-user model when new labeled count crosses every +10 threshold above 50.
2. **Anomaly Detection:**
   - Needs `>= 20` historical transactions.
   - Combines per-category robust z-score (MAD) + `scikit-learn` `IsolationForest` on `(amount, hour_of_day, day_of_week, category_encoded)`.
   - Flags `isAnomaly = True` with human-readable `anomalyReason` (e.g., `"3.4x higher than your usual Food & Dining spend"`).
3. **Monthly Expense Forecasting:**
   - If `< 2` full months of data: simple daily run-rate projection (`current_spend / days_elapsed * days_in_month`).
   - If `>= 2` months: weighted moving average + day-of-month pacing curve (upgradable to seasonal decomposition as history grows).
4. **Recurring Subscription Detection:**
   - Groups debit transactions by `merchantNormalized`.
   - Clusters intervals (`25–35 days` monthly, `6–8 days` weekly) with `<= 10%` amount variance and `>= 2` occurrences.
   - Upserts into `subscriptions` collection.
