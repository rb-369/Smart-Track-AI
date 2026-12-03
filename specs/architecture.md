# Architecture Specification — Smart-Track-AI

## 1. System Overview
Smart-Track-AI is a privacy-first personal expense tracker with automated Android Bank SMS ingestion, post-payment user context capture, ML-powered analytics, and Qdrant RAG explainable financial insights.

## 2. Monorepo Structure
```text
Smart-Track-AI/
├── apps/
│   ├── mobile/          # Flutter (Dart) Android app (SMS capture, offline queue, Inbox, analytics)
│   └── web/             # Next.js (TypeScript, App Router) web analytics & AI insights dashboard
├── services/
│   ├── api/             # Node.js (TypeScript, Fastify) core REST API, auth, CRUD, sync
│   └── ai/              # Python (FastAPI) AI/ML microservice, Qdrant RAG, configurable LLM adapter
├── specs/               # Modular specifications
├── state.md             # Vertical-slice ticket ledger
├── docker-compose.yml   # Local MongoDB + Qdrant (+ optional Ollama)
└── MAIN_IDEA.md
```

## 3. Service Boundaries & Data Flow
1. **Clients (`apps/mobile`, `apps/web`)** communicate **only** with `services/api` (Node.js) over HTTPS/TLS using JWT Bearer tokens.
2. **Core API (`services/api`)**:
   - Owns authentication (register, login, refresh, logout), user accounts, bank accounts, transactions, categories, and sync endpoints.
   - Reads/writes MongoDB with mandatory `userId` scoping on every query.
   - Calls `services/ai` (Python FastAPI) over internal HTTP (`X-Internal-Secret` header) for categorization, embedding/indexing, anomaly detection, forecasting, subscription clustering, and RAG insights.
3. **AI Service (`services/ai`)**:
   - Reads/writes MongoDB (`transactions`, `ml_models_meta`, `insights`, `subscriptions`) scoped by `userId`.
   - Owns all Qdrant vector operations (`transactions_rag` collection, filtered by `userId`).
   - Exposes internal endpoints for categorization, context re-embedding, analytics/ML batch runs, and grounded LLM chat/insights.

## 4. Security & Privacy
- **Authentication:** JWT Access Token (15m) + Refresh Token (7d, rotated and hashed in MongoDB). Passwords hashed with `argon2` or `bcrypt`.
- **Multi-User Isolation:** Every MongoDB document and Qdrant point carries `userId`. Queries without an explicit `userId` filter are forbidden.
- **PII Scrubbing:** Before sending any transaction text or context to an external LLM provider, `services/ai` strips bank account numbers, card last-4 digits, phone numbers, and raw reference IDs.
- **On-Device Security:** Android app stores JWTs in `flutter_secure_storage` and queues unsynced SMS in local SQLite.
