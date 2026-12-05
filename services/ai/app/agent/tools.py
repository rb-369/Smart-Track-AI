from __future__ import annotations

from calendar import monthrange
from collections import defaultdict
from datetime import datetime, timezone
import logging
import re
from typing import Any

from bson import ObjectId
from motor.motor_asyncio import AsyncIOMotorClient, AsyncIOMotorDatabase

from app.ml.analytics import detect_subscriptions, forecast_monthly_expense
from app.config import get_settings

logger = logging.getLogger(__name__)

_MONGO_CLIENT: AsyncIOMotorClient | None = None

TOOL_DEFINITIONS: list[dict[str, Any]] = [
    {
        "type": "function",
        "function": {
            "name": "get_monthly_summary",
            "description": (
                "Get exact spending, income, category breakdown, top merchants, "
                "top income senders, transaction counts, and monthly forecast for a YYYY-MM month."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "month": {
                        "type": "string",
                        "description": "Target month in YYYY-MM format (e.g. '2026-12').",
                    }
                },
                "required": ["month"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "query_transactions",
            "description": (
                "Query user transactions with optional filters and return exact count, "
                "totalAmount, and matching transaction rows."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "month": {
                        "type": "string",
                        "description": "Optional YYYY-MM month prefix (e.g. '2026-12').",
                    },
                    "category": {
                        "type": "string",
                        "description": "Optional category name (e.g. 'Transport', 'Food & Dining').",
                    },
                    "merchant": {
                        "type": "string",
                        "description": "Optional merchant substring (case-insensitive, e.g. 'Swiggy').",
                    },
                    "direction": {
                        "type": "string",
                        "enum": ["debit", "credit"],
                        "description": "Optional direction filter: 'debit' for spending or 'credit' for income.",
                    },
                    "limit": {
                        "type": "integer",
                        "description": "Maximum transactions to return (1-25, default 10).",
                    },
                },
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "get_account_balances",
            "description": "Get the user's bank account balances, total balance, and monthly budget.",
            "parameters": {"type": "object", "properties": {}},
        },
    },
    {
        "type": "function",
        "function": {
            "name": "get_recurring_charges",
            "description": "Detect recurring subscriptions and repeat charges from transaction history.",
            "parameters": {"type": "object", "properties": {}},
        },
    },
    {
        "type": "function",
        "function": {
            "name": "search_notes_and_tags",
            "description": "Semantic search across transaction notes, tags, and merchant descriptions.",
            "parameters": {
                "type": "object",
                "properties": {
                    "query": {
                        "type": "string",
                        "description": "Search query text (e.g. 'train ticket', '#trip', 'lunch').",
                    },
                    "limit": {
                        "type": "integer",
                        "description": "Maximum results (1-10, default 5).",
                    },
                },
                "required": ["query"],
            },
        },
    },
]


def _get_mongo_db() -> AsyncIOMotorDatabase | None:
    global _MONGO_CLIENT
    settings = get_settings()
    uri = (settings.MONGO_URI or "").strip()
    if not uri:
        return None
    try:
        if _MONGO_CLIENT is None:
            _MONGO_CLIENT = AsyncIOMotorClient(uri, serverSelectionTimeoutMS=3000)
        db = _MONGO_CLIENT.get_default_database()
        return db if db is not None else _MONGO_CLIENT["smart_track_ai"]
    except Exception as exc:
        logger.warning("Unable to initialize MongoDB client for agent tools: %r", exc)
        return None


def _user_id_filter(user_id: str) -> Any:
    if ObjectId.is_valid(user_id):
        return {"$in": [ObjectId(user_id), user_id]}
    return user_id


def _month_bounds(month: str) -> tuple[datetime, datetime] | None:
    if not re.match(r"^\d{4}-(0[1-9]|1[0-2])$", month):
        return None
    year, mon = int(month[:4]), int(month[5:7])
    start = datetime(year, mon, 1, tzinfo=timezone.utc)
    if mon == 12:
        end = datetime(year + 1, 1, 1, tzinfo=timezone.utc)
    else:
        end = datetime(year, mon + 1, 1, tzinfo=timezone.utc)
    return start, end


def _serialize_tx(doc: dict[str, Any]) -> dict[str, Any]:
    tx_id = str(doc.get("_id") or doc.get("id") or doc.get("transactionId") or "")
    occurred = doc.get("occurredAt")
    if isinstance(occurred, datetime):
        occurred_str = occurred.isoformat()
    else:
        occurred_str = str(occurred or "")
    ctx = doc.get("userContext") if isinstance(doc.get("userContext"), dict) else {}
    return {
        "id": tx_id,
        "direction": doc.get("direction", "debit"),
        "amount": round(float(doc.get("amount") or 0.0), 2),
        "merchant": doc.get("merchantNormalized") or doc.get("merchantRaw") or "Unknown",
        "category": doc.get("category") or "Uncategorized",
        "occurredAt": occurred_str,
        "note": ctx.get("note") or "",
        "tags": ctx.get("tags") or [],
    }


class LedgerToolRunner:
    """Strictly user-scoped, read-only tool executor for the insights agent."""

    def __init__(
        self,
        user_id: str,
        mongo_db: AsyncIOMotorDatabase | None = None,
        rag_store: Any | None = None,
        fallback_transactions: list[dict[str, Any]] | None = None,
        fallback_aggregates: dict[str, Any] | None = None,
    ) -> None:
        self.user_id = user_id
        self._mongo_db = mongo_db
        self._mongo_checked = mongo_db is not None
        self.rag_store = rag_store
        self.fallback_transactions = list(fallback_transactions or [])
        self.fallback_aggregates = dict(fallback_aggregates or {})
        self.queried_tx_ids: list[str] = []

    def _db(self) -> AsyncIOMotorDatabase | None:
        if not self._mongo_checked:
            self._mongo_db = _get_mongo_db()
            self._mongo_checked = True
        return self._mongo_db

    def _record_tx_ids(self, txs: list[dict[str, Any]]) -> None:
        for tx in txs:
            tx_id = str(tx.get("id") or tx.get("_id") or tx.get("transactionId") or "")
            if tx_id and tx_id not in self.queried_tx_ids:
                self.queried_tx_ids.append(tx_id)

    async def execute(self, name: str, arguments: dict[str, Any] | None = None) -> dict[str, Any]:
        args = arguments or {}
        if name == "get_monthly_summary":
            return await self.get_monthly_summary(str(args.get("month") or ""))
        if name == "query_transactions":
            return await self.query_transactions(
                month=args.get("month"),
                category=args.get("category"),
                merchant=args.get("merchant"),
                direction=args.get("direction"),
                limit=int(args.get("limit") or 10),
            )
        if name == "get_account_balances":
            return await self.get_account_balances()
        if name == "get_recurring_charges":
            return await self.get_recurring_charges()
        if name == "search_notes_and_tags":
            return await self.search_notes_and_tags(
                query=str(args.get("query") or ""),
                limit=int(args.get("limit") or 5),
            )
        return {"error": f"Unknown tool: {name}"}

    async def get_monthly_summary(self, month: str) -> dict[str, Any]:
        target_month = (month or str(self.fallback_aggregates.get("month") or "")).strip()
        if not target_month:
            target_month = datetime.now(timezone.utc).strftime("%Y-%m")

        txs: list[dict[str, Any]] = []
        db = self._db()
        bounds = _month_bounds(target_month)
        if db is not None and bounds is not None:
            try:
                start, end = bounds
                cursor = db["transactions"].find(
                    {
                        "userId": _user_id_filter(self.user_id),
                        "occurredAt": {"$gte": start, "$lt": end},
                    }
                ).sort("occurredAt", -1).limit(500)
                txs = await cursor.to_list(length=500)
            except Exception as exc:
                logger.warning("Mongo get_monthly_summary fallback: %r", exc)
                txs = []

        if not txs and self.fallback_transactions:
            txs = [
                tx
                for tx in self.fallback_transactions
                if str(tx.get("occurredAt") or "").startswith(target_month)
            ]

        if not txs and target_month == self.fallback_aggregates.get("month"):
            return dict(self.fallback_aggregates)

        total_spend = 0.0
        total_credit = 0.0
        debit_count = 0
        credit_count = 0
        cat_map: dict[str, dict[str, Any]] = defaultdict(lambda: {"amount": 0.0, "count": 0})
        merch_map: dict[str, dict[str, Any]] = defaultdict(lambda: {"amount": 0.0, "count": 0})
        income_map: dict[str, dict[str, Any]] = defaultdict(lambda: {"amount": 0.0, "count": 0})

        serialized_list: list[dict[str, Any]] = []
        for raw in txs:
            s = _serialize_tx(raw)
            serialized_list.append(s)
            amt = s["amount"]
            if s["direction"] == "credit":
                total_credit += amt
                credit_count += 1
                inc = income_map[s["merchant"]]
                inc["amount"] += amt
                inc["count"] += 1
            else:
                total_spend += amt
                debit_count += 1
                cat = cat_map[s["category"]]
                cat["amount"] += amt
                cat["count"] += 1
                merch = merch_map[s["merchant"]]
                merch["amount"] += amt
                merch["count"] += 1

        self._record_tx_ids(serialized_list[:8])

        category_breakdown = sorted(
            [
                {"category": k, "amount": round(v["amount"], 2), "count": v["count"]}
                for k, v in cat_map.items()
            ],
            key=lambda x: x["amount"],
            reverse=True,
        )
        top_merchants = sorted(
            [
                {"merchant": k, "amount": round(v["amount"], 2), "count": v["count"]}
                for k, v in merch_map.items()
            ],
            key=lambda x: x["amount"],
            reverse=True,
        )[:5]
        top_income = sorted(
            [
                {"merchant": k, "amount": round(v["amount"], 2), "count": v["count"]}
                for k, v in income_map.items()
            ],
            key=lambda x: x["amount"],
            reverse=True,
        )[:5]

        forecast = (
            forecast_monthly_expense(txs)
            if txs
            else self.fallback_aggregates.get("forecast", {})
        )
        if not forecast and bounds is not None:
            year, mon = int(target_month[:4]), int(target_month[5:7])
            days_in_month = monthrange(year, mon)[1]
            forecast = {
                "projectedSpend": round(total_spend, 2),
                "currentSpend": round(total_spend, 2),
                "daysInMonth": days_in_month,
            }

        return {
            "month": target_month,
            "totalSpend": round(total_spend, 2),
            "totalCredit": round(total_credit, 2),
            "debitTransactionCount": debit_count,
            "creditTransactionCount": credit_count,
            "categoryBreakdown": category_breakdown,
            "topMerchants": top_merchants,
            "topIncomeSources": top_income,
            "forecast": forecast,
        }

    async def query_transactions(
        self,
        month: str | None = None,
        category: str | None = None,
        merchant: str | None = None,
        direction: str | None = None,
        limit: int = 10,
    ) -> dict[str, Any]:
        capped_limit = max(1, min(limit, 25))
        docs: list[dict[str, Any]] = []
        db = self._db()

        if db is not None:
            try:
                query: dict[str, Any] = {"userId": _user_id_filter(self.user_id)}
                if month:
                    bounds = _month_bounds(month.strip())
                    if bounds:
                        query["occurredAt"] = {"$gte": bounds[0], "$lt": bounds[1]}
                if category:
                    query["category"] = {"$regex": f"^{re.escape(category.strip())}$", "$options": "i"}
                if merchant:
                    pat = re.escape(merchant.strip())
                    query["$or"] = [
                        {"merchantNormalized": {"$regex": pat, "$options": "i"}},
                        {"merchantRaw": {"$regex": pat, "$options": "i"}},
                    ]
                if direction in ("debit", "credit"):
                    query["direction"] = direction

                cursor = db["transactions"].find(query).sort("occurredAt", -1).limit(200)
                docs = await cursor.to_list(length=200)
            except Exception as exc:
                logger.warning("Mongo query_transactions fallback: %r", exc)
                docs = []

        if not docs and self.fallback_transactions:
            docs = list(self.fallback_transactions)
            if month:
                docs = [d for d in docs if str(d.get("occurredAt") or "").startswith(month.strip())]
            if category:
                cat_l = category.strip().lower()
                docs = [d for d in docs if str(d.get("category") or "").lower() == cat_l]
            if merchant:
                m_l = merchant.strip().lower()
                docs = [
                    d
                    for d in docs
                    if m_l in str(d.get("merchantNormalized") or "").lower()
                    or m_l in str(d.get("merchantRaw") or "").lower()
                ]
            if direction in ("debit", "credit"):
                docs = [d for d in docs if d.get("direction") == direction]

        serialized = [_serialize_tx(d) for d in docs]
        self._record_tx_ids(serialized[:capped_limit])
        total_amount = round(sum(tx["amount"] for tx in serialized), 2)
        return {
            "count": len(serialized),
            "totalAmount": total_amount,
            "transactions": serialized[:capped_limit],
        }

    async def get_account_balances(self) -> dict[str, Any]:
        db = self._db()
        if db is None:
            return {"accounts": [], "totalBalance": 0.0, "monthlyBudget": 0.0}
        try:
            acct_cursor = db["accounts"].find({"userId": _user_id_filter(self.user_id)})
            accts = await acct_cursor.to_list(length=50)
            user_doc = None
            if ObjectId.is_valid(self.user_id):
                user_doc = await db["users"].find_one({"_id": ObjectId(self.user_id)})

            accounts_out = [
                {
                    "bankName": a.get("bankName", ""),
                    "accountLast4": a.get("accountLast4", ""),
                    "balance": round(float(a.get("manualBalance") or 0.0), 2),
                }
                for a in accts
            ]
            total_balance = round(sum(a["balance"] for a in accounts_out), 2)
            monthly_budget = round(float((user_doc or {}).get("monthlyBudget") or 0.0), 2)
            return {
                "accounts": accounts_out,
                "totalBalance": total_balance,
                "monthlyBudget": monthly_budget,
            }
        except Exception as exc:
            logger.warning("Mongo get_account_balances failed: %r", exc)
            return {"accounts": [], "totalBalance": 0.0, "monthlyBudget": 0.0}

    async def get_recurring_charges(self) -> dict[str, Any]:
        docs: list[dict[str, Any]] = []
        db = self._db()
        if db is not None:
            try:
                cursor = (
                    db["transactions"]
                    .find({"userId": _user_id_filter(self.user_id)})
                    .sort("occurredAt", -1)
                    .limit(500)
                )
                docs = await cursor.to_list(length=500)
            except Exception as exc:
                logger.warning("Mongo get_recurring_charges fallback: %r", exc)
                docs = []
        if not docs:
            docs = list(self.fallback_transactions)

        subs = detect_subscriptions(docs)
        return {"count": len(subs), "subscriptions": subs}

    async def search_notes_and_tags(self, query: str, limit: int = 5) -> dict[str, Any]:
        if self.rag_store is None or not query.strip():
            return {"results": []}
        try:
            hits = self.rag_store.search(
                self.user_id, query.strip(), limit=max(1, min(limit, 10))
            )
            results = []
            for hit in hits:
                tx_id = str(hit.get("transactionId") or "")
                if tx_id and tx_id not in self.queried_tx_ids:
                    self.queried_tx_ids.append(tx_id)
                results.append(
                    {
                        "id": tx_id,
                        "summary": hit.get("textSummary") or "",
                        "amount": hit.get("amount"),
                        "merchant": hit.get("merchantNormalized"),
                        "category": hit.get("category"),
                    }
                )
            return {"results": results}
        except Exception as exc:
            logger.warning("search_notes_and_tags failed: %r", exc)
            return {"results": []}
