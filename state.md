# Project State & Implementation Ledger — Smart-Track-AI

> **Notice for Any Agent Starting a Session:**
> 1. Read this file first before touching any code.
> 2. Identify the next unblocked ticket marked `[ ]`.
> 3. Read the linked spec files in `specs/` declared on that ticket.
> 4. Implement only that ticket as a vertical slice.
> 5. Verify with an unbiased task review / test run before marking it `[x]`.

## Active Tickets

- [x] **T-01: Monorepo Scaffolding, Docker Compose & Base Tooling**
  - **Type:** Scaffolding
  - **Blocked by:** None
  - **Read before starting:** `specs/architecture.md`
  - **Acceptance Criteria:**
    - `docker-compose.yml` defines MongoDB and Qdrant services with persistent volumes.
    - `services/api` (Node.js/TypeScript + Fastify + Vitest), `services/ai` (Python FastAPI + pytest), `apps/web` (Next.js App Router + Tailwind), and `apps/mobile` (Flutter) skeletons exist.
    - `.gitignore` and `.env.example` are configured without secrets.
    - Base test/lint/typecheck commands execute cleanly in `services/api` and `services/ai`.
  - **Status:** Done

- [x] **T-02: Auth, JWT Refresh & Multi-User Isolation (Node.js API)**
  - **Type:** Backend (Vertical Slice)
  - **Blocked by:** T-01
  - **Read before starting:** `specs/architecture.md`, `specs/data-and-sync.md`
  - **Acceptance Criteria:**
    - `users` MongoDB model and indexes created.
    - `POST /api/auth/register`, `POST /api/auth/login`, `POST /api/auth/refresh`, `POST /api/auth/logout` implemented with password hashing and rotated refresh tokens.
    - Auth middleware verifies JWT access tokens and attaches `req.userId`.
    - Unit and integration tests pass.
  - **Status:** Done

- [x] **T-03: Bank Accounts & Manual Balance Tracking (Node.js API)**
  - **Type:** Backend (Vertical Slice)
  - **Blocked by:** T-02
  - **Read before starting:** `specs/data-and-sync.md`, `specs/use-cases.md`
  - **Acceptance Criteria:**
    - `accounts` MongoDB model scoped by `userId`.
    - `GET /api/accounts`, `POST /api/accounts`, and `PATCH /api/accounts/:id/balance` implemented.
    - Manual balance updates update `manualBalance` and `lastBalanceUpdatedAt` without auto-overwriting from SMS.
    - Unit and integration tests pass.
  - **Status:** Done

- [x] **T-04: Python AI Service — Configurable LLM Adapter, PII Scrubber & Qdrant RAG Store**
  - **Type:** Backend (Vertical Slice)
  - **Blocked by:** T-01
  - **Read before starting:** `specs/architecture.md`, `specs/agent-and-tools.md`, `specs/data-and-sync.md`
  - **Acceptance Criteria:**
    - Configurable LLM adapter supports `gemini`, `nvidia`, `openrouter`, `ollama`, and `openai` via env vars.
    - PII scrubber masks account numbers, phone numbers, and ref IDs before external LLM calls.
    - Local `sentence-transformers/all-MiniLM-L6-v2` embedder + Qdrant `transactions_rag` store enforces `userId` payload filtering.
    - Internal `X-Internal-Secret` middleware and pytest unit tests pass.
  - **Status:** Done

- [x] **T-05: Python AI Service — Hybrid Categorization, Anomaly Detection, Forecasting & Subscriptions**
  - **Type:** Backend (Vertical Slice)
  - **Blocked by:** T-04
  - **Read before starting:** `specs/agent-and-tools.md`, `specs/data-and-sync.md`
  - **Acceptance Criteria:**
    - Hybrid categorizer: deterministic Indian UPI/merchant rules + LLM fallback + per-user `TF-IDF + XGBoost` training when `>= 50` labeled transactions exist.
    - Anomaly detection (MAD z-score + `IsolationForest` at `>= 20` txns), monthly forecasting, and recurring subscription clustering implemented.
    - Internal FastAPI endpoints `/internal/categorize`, `/internal/rag/upsert`, `/internal/analytics/run`, and `/internal/insights/ask` implemented.
    - Pytest unit tests pass for cold-start and trained paths.
  - **Status:** Done

- [x] **T-06: Transaction Sync, Deduplication & Post-Payment Context Flow (Node.js API)**
  - **Type:** Backend (Vertical Slice)
  - **Blocked by:** T-03, T-05
  - **Read before starting:** `specs/data-and-sync.md`, `specs/use-cases.md`
  - **Acceptance Criteria:**
    - `transactions` MongoDB model with unique `{ userId: 1, dedupeKey: 1 }` index.
    - `POST /api/transactions/sync` batch-upserts parsed SMS idempotently, auto-matches/creates `accounts`, calls AI categorize + Qdrant upsert, and sets `status: "needs_context"`.
    - `GET /api/transactions` supports filtering by `status`, `category`, `accountId`, and date range.
    - `PATCH /api/transactions/:id/context` updates note/tags/category, sets `status: "completed"`, and triggers Qdrant re-embed.
    - Tests pass.
  - **Status:** Done

- [x] **T-07: Analytics, Subscriptions & Explainable RAG Insights Endpoints (Node.js API)**
  - **Type:** Backend (Vertical Slice)
  - **Blocked by:** T-06
  - **Read before starting:** `specs/agent-and-tools.md`, `specs/use-cases.md`
  - **Acceptance Criteria:**
    - `GET /api/analytics/overview` returns monthly spend, forecast pace, category breakdown, and daily series.
    - `GET /api/analytics/anomalies` and `GET /api/subscriptions` return user-scoped ML results.
    - `POST /api/insights/ask` and `GET /api/insights` proxy grounded RAG Q&A and persist cited insights.
    - Tests pass.
  - **Status:** Done

- [x] **T-08: Next.js Web Dashboard — Design System, Auth & Overview/Transactions**
  - **Type:** Frontend
  - **Blocked by:** T-07
  - **Read before starting:** `specs/design.md`, `specs/use-cases.md`
  - **Acceptance Criteria:**
    - Crisp Editorial Fintech theme (Warm Stone light + Obsidian dark, tabular numerals) implemented in Tailwind/CSS tokens.
    - Login/Register flow with JWT refresh handling.
    - Overview page shows monthly spend vs. forecast, category breakdown, and daily chart.
    - Transactions page supports `needs_context` filter and inline context/note/tag editing.
  - **Status:** Done

- [x] **T-09: Next.js Web Dashboard — Accounts, Subscriptions & Explainable AI Insights**
  - **Type:** Frontend
  - **Blocked by:** T-08
  - **Read before starting:** `specs/design.md`, `specs/use-cases.md`
  - **Acceptance Criteria:**
    - Accounts page supports adding accounts and manually updating balances.
    - Subscriptions & Anomalies views display recurring charges and flagged unusual spending.
    - AI Insights page supports natural-language RAG Q&A with clickable cited transaction pills.
    - Build (`next build`) and lint pass without errors.
  - **Status:** Done

- [x] **T-10: Flutter Android App — Design System, Auth & Bank SMS Capture/Sync**
  - **Type:** Frontend / Mobile
  - **Blocked by:** T-06
  - **Read before starting:** `specs/design.md`, `specs/data-and-sync.md`, `specs/use-cases.md`
  - **Acceptance Criteria:**
    - Crisp Editorial Fintech Flutter theme (light/dark, tabular figures) and secure JWT storage.
    - Bank SMS parser handles IOB, HDFC, SBI, ICICI, and generic Indian UPI debit/credit SMS formats.
    - Local SQLite offline queue + `dedupeKey` generation + batch sync to `POST /api/transactions/sync`.
    - Flutter unit tests for SMS parser & deduplication pass.
  - **Status:** Done

- [x] **T-11: Flutter Android App — Inbox, Overview, Transactions & AI Insights**
  - **Type:** Frontend / Mobile
  - **Blocked by:** T-07, T-10
  - **Read before starting:** `specs/design.md`, `specs/use-cases.md`
  - **Acceptance Criteria:**
    - 4-tab navigation (`Overview`, `Inbox` with `needs_context` badge, `Transactions`, `Insights`).
    - Inbox card allows quick category/tag/note entry + optional local push notification prompt.
    - Overview includes manual bank balance editor, forecast pace, and category breakdown.
    - Insights tab displays anomalies, recurring subscriptions, and RAG Q&A chat.
  - **Status:** Done

- [x] **T-12: Separate Provider Env Vars & Default-Local LLM Routing**
  - **Type:** Backend (Vertical Slice)
  - **Blocked by:** T-04
  - **Read before starting:** `specs/agent-and-tools.md`
  - **Acceptance Criteria:**
    - `LLM_PROVIDER` defaults to `"local"` (routed to Ollama) and supports `local`, `ollama`, `gemini`, `nvidia`, `openrouter`, `openai`.
    - Separate env vars exist in `services/ai/app/config.py` and `.env.example` for `LOCAL_LLM_*`, `GEMINI_*`, `NVIDIA_*`, `OPENROUTER_*`, and `OPENAI_*`.
    - `LLMAdapter` resolves the active provider's key, model, and base URL cleanly without cross-provider collisions.
    - Updated pytest suite passes.
  - **Status:** Done

- [x] **T-13: Qwen Personal Finance Fine-Tuning Pipeline & Ollama Modelfile**
  - **Type:** AI / ML
  - **Blocked by:** T-12
  - **Read before starting:** `specs/agent-and-tools.md`
  - **Acceptance Criteria:**
    - `services/ai/finetune/build_dataset.py` generates valid ChatML JSONL train/val datasets for Indian UPI categorization, grounded Q&A, and anomaly/subscription explanations (with optional PII-scrubbed MongoDB export).
    - `services/ai/finetune/train_qwen_lora.py` implements QLoRA (`peft` + `trl` + 4-bit) fine-tuning for Qwen2.5 Instruct.
    - `services/ai/finetune/Modelfile` and `README.md` configure `smart-track-qwen` for local Ollama.
    - Unit tests in `services/ai/tests/test_finetune.py` pass.
  - **Status:** Done

---

## Session Handoff Log
- *2026-12-04*: Initialized `specs/` and `state.md` vertical-slice implementation ledger.
- *2026-12-04*: Completed all 11 vertical-slice tickets (T-01 through T-11) across `services/api`, `services/ai`, `apps/web`, and `apps/mobile`.
- *2026-12-04*: Completed T-12 (separate provider env vars, default `LLM_PROVIDER=local`) and T-13 (Qwen personal finance fine-tuning pipeline + Ollama `Modelfile`).
