# Data & Sync Specification — Smart-Track-AI

## 1. MongoDB Collections

### `users`
- `_id`: ObjectId
- `email`: string (unique, indexed)
- `passwordHash`: string
- `name`: string
- `currency`: string (default `"INR"`)
- `refreshTokens`: `[{ tokenHash, expiresAt }]`
- `createdAt`, `updatedAt`: Date

### `accounts`
- `_id`: ObjectId
- `userId`: ObjectId (indexed)
- `bankName`: string (e.g., `"IOB"`, `"HDFC"`, `"SBI"`)
- `accountLast4`: string (e.g., `"XX52"`)
- `manualBalance`: number (user-updated manually; never auto-overwritten)
- `lastBalanceUpdatedAt`: Date
- `createdAt`, `updatedAt`: Date

### `transactions`
- `_id`: ObjectId
- `userId`: ObjectId (indexed)
- `accountId`: ObjectId (nullable)
- `direction`: `"debit" | "credit"`
- `amount`: number
- `currency`: string (default `"INR"`)
- `merchantRaw`: string (e.g., `"865xxxxx!ptyes"`)
- `merchantNormalized`: string
- `refId`: string (nullable, e.g., `"651xxxxxxx"`)
- `dedupeKey`: string (unique compound index `{ userId: 1, dedupeKey: 1 }`)
- `occurredAt`: Date (indexed)
- `source`: `"bank_sms" | "manual"`
- `rawSmsMasked`: string (account digits masked)
- `rawSmsBalance`: number (nullable, metadata only)
- `category`: string (e.g., `"Food & Dining"`, `"Utilities"`, `"Transfer"`, `"Uncategorized"`)
- `categorySource`: `"rule" | "ml" | "llm" | "user"`
- `categoryConfidence`: number (0.0–1.0)
- `status`: `"needs_context" | "completed"`
- `userContext`:
  - `note`: string
  - `tags`: string[]
  - `updatedAt`: Date
- `isAnomaly`: boolean
- `anomalyReason`: string (nullable)
- `createdAt`, `updatedAt`: Date

### `subscriptions`
- `_id`: ObjectId
- `userId`: ObjectId (indexed)
- `merchantNormalized`: string
- `averageAmount`: number
- `cadenceDays`: number (e.g., 30)
- `nextExpectedDate`: Date
- `confidence`: number
- `transactionIds`: ObjectId[]

### `insights`
- `_id`: ObjectId
- `userId`: ObjectId (indexed)
- `type`: `"monthly_summary" | "anomaly_alert" | "pattern_change" | "qa"`
- `title`: string
- `narrative`: string
- `citedTransactionIds`: ObjectId[]
- `period`: string (e.g., `"2026-05"`)
- `createdAt`: Date

### `ml_models_meta`
- `_id`: ObjectId
- `userId`: ObjectId (unique)
- `labeledCount`: number
- `modelVersion`: number
- `modelPath`: string
- `accuracy`: number
- `lastTrainedAt`: Date

## 2. Bank SMS Parsing & Deduplication
- **Capture:** Android `BroadcastReceiver` (`RECEIVE_SMS` / `READ_SMS`) captures incoming bank SMS (plus optional user-triggered historical SMS scan).
- **Parser:** Extracts `direction` (debited/credited), `amount`, `merchantRaw`, `date/time`, `refId`, `bankName`, `accountLast4`, and optional `rawSmsBalance`.
- **Deduplication Key:**
  - If `refId` is present: `sha256(userId + "|" + refId + "|" + amount + "|" + direction)`
  - Else: `sha256(userId + "|" + accountLast4 + "|" + amount + "|" + direction + "|" + floorMinute(occurredAt))`
- **Offline Queue & Sync:**
  - Mobile writes parsed SMS to local SQLite (`pending_sync = 1`).
  - `POST /api/transactions/sync` accepts an array of parsed transactions, upserts by `(userId, dedupeKey)` idempotently, and returns synced IDs so mobile marks them synced.
  - Newly synced transactions default to `status: "needs_context"`.

## 3. Qdrant Vector Collection (`transactions_rag`)
- **Vector Size:** `384` (`all-MiniLM-L6-v2`, Cosine distance).
- **Point ID:** Deterministic UUID derived from `transaction._id`.
- **Payload:** `{ userId, transactionId, direction, amount, category, merchantNormalized, occurredAtTs, status, textSummary }`.
- **Text Embedded:** `"{direction} of INR {amount} at {merchantNormalized} on {date} in category {category}. Context: {userContext.note} Tags: {tags}"`.
- **Trigger:** Embedded on initial sync, and **re-embedded** whenever the user adds/updates `userContext` or `category`.
