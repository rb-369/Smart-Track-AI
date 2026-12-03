# Use Cases — Smart-Track-AI

## UC-1: Authentication & Multi-User Isolation
- User registers/logs in on Flutter mobile app or Next.js web dashboard.
- Receives JWT access + refresh tokens; all subsequent data belongs strictly to their `userId`.

## UC-2: Automated Bank SMS Ingestion & Deduplication
- User pays via GPay/PhonePe/UPI and receives a Bank SMS (e.g., IOB debit SMS).
- Android app intercepts SMS in background (or user triggers manual SMS inbox scan), parses `amount`, `direction`, `merchantRaw`, `refId`, `accountLast4`, `occurredAt`.
- Queues locally in SQLite and syncs to `POST /api/transactions/sync`.
- Backend deduplicates, auto-creates/matches the bank account (`IOB - XX52`), categorizes via hybrid AI pipeline, embeds into Qdrant, and saves with `status: "needs_context"`.

## UC-3: Post-Payment Context Inbox
- Mobile app shows an `Inbox / Needs Context` badge with pending transactions.
- Optional local push notification reminds the user to tag/note the transaction.
- User opens the card, picks/confirms a category, adds a note (e.g., `"Dinner with friends, split later"`) and tags (`#dinner`, `#split`).
- Backend updates `status: "completed"`, triggers Qdrant re-embedding with the new context, and increments labeled count for personal XGBoost retraining.

## UC-4: Manual Bank Balance Tracking
- User views their detected bank accounts (`IOB XX52`, `HDFC XX19`, etc.) and manually updates current balance whenever desired.

## UC-5: Analytics Dashboard & ML Insights (Mobile + Web)
- User views:
  - Monthly spend vs. forecast pace.
  - Category breakdown & daily trend chart.
  - Flagged unusual spending (anomalies) with reasons.
  - Detected recurring subscriptions & upcoming expected charges.

## UC-6: Explainable Financial Insights & RAG Q&A
- User asks: *"Why did my spending jump this month?"* or *"How much did I spend on food with friends?"*
- Python AI service retrieves exact MongoDB aggregates + top-k Qdrant RAG transactions (including user's added context notes) and generates a grounded, cited explanation via the configured LLM.
