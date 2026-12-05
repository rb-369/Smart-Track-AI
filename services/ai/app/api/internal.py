import json
import logging
from typing import Any

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field

logger = logging.getLogger(__name__)

from app.llm.adapter import LLMAdapter
from app.ml.analytics import (
    detect_anomalies,
    detect_subscriptions,
    forecast_monthly_expense,
)
from app.ml.categorizer import HybridCategorizer
from app.rag.store import QdrantRAGStore
from app.security import verify_internal_secret

router = APIRouter(
    prefix="/internal",
    tags=["internal"],
    dependencies=[Depends(verify_internal_secret)],
)


def get_categorizer() -> HybridCategorizer:
    return HybridCategorizer()


def get_rag_store() -> QdrantRAGStore:
    return QdrantRAGStore()


def get_llm_adapter() -> LLMAdapter:
    return LLMAdapter()


class CategorizeRequest(BaseModel):
    userId: str
    merchantRaw: str = ""
    merchantNormalized: str = ""
    amount: float
    direction: str = "debit"
    labeledHistory: list[dict[str, Any]] | None = None
    mlModelMeta: dict[str, Any] | None = None


class CategorizeResponse(BaseModel):
    category: str
    categorySource: str
    categoryConfidence: float


class RetrainRequest(BaseModel):
    userId: str
    labeledTransactions: list[dict[str, Any]] = Field(default_factory=list)
    currentVersion: int = 0


class RetrainResponse(BaseModel):
    trained: bool
    modelVersion: int
    accuracy: float
    labeledCount: int


class RagUpsertRequest(BaseModel):
    userId: str
    transaction: dict[str, Any]


class RagUpsertResponse(BaseModel):
    status: str
    pointId: str


class AnalyticsRunRequest(BaseModel):
    userId: str
    transactions: list[dict[str, Any]] = Field(default_factory=list)
    referenceDate: str | None = None


class AnalyticsRunResponse(BaseModel):
    anomalies: list[dict[str, Any]]
    forecast: dict[str, Any]
    subscriptions: list[dict[str, Any]]


class InsightsAskRequest(BaseModel):
    userId: str
    question: str
    aggregates: dict[str, Any] = Field(default_factory=dict)
    transactions: list[dict[str, Any]] | None = None


class InsightsAskResponse(BaseModel):
    answer: str
    citedTransactionIds: list[str]
    modelName: str = ""
    provider: str = ""


@router.post("/categorize", response_model=CategorizeResponse)
async def categorize_transaction(
    payload: CategorizeRequest,
    categorizer: HybridCategorizer = Depends(get_categorizer),
) -> CategorizeResponse:
    result = await categorizer.categorize(
        user_id=payload.userId,
        merchant_raw=payload.merchantRaw,
        merchant_normalized=payload.merchantNormalized,
        amount=payload.amount,
        direction=payload.direction,
        labeled_history=payload.labeledHistory,
        ml_model_meta=payload.mlModelMeta,
    )
    return CategorizeResponse(**result)


@router.post("/ml/retrain", response_model=RetrainResponse)
async def retrain_user_model(
    payload: RetrainRequest,
    categorizer: HybridCategorizer = Depends(get_categorizer),
) -> RetrainResponse:
    result = categorizer.retrain(
        user_id=payload.userId,
        labeled_transactions=payload.labeledTransactions,
        current_version=payload.currentVersion,
    )
    return RetrainResponse(**result)


@router.post("/rag/upsert", response_model=RagUpsertResponse)
async def rag_upsert_transaction(
    payload: RagUpsertRequest,
    rag_store: QdrantRAGStore = Depends(get_rag_store),
) -> RagUpsertResponse:
    point_id = rag_store.upsert_transaction(
        user_id=payload.userId,
        transaction_dict=payload.transaction,
    )
    return RagUpsertResponse(status="ok", pointId=point_id)


@router.post("/analytics/run", response_model=AnalyticsRunResponse)
async def run_analytics(payload: AnalyticsRunRequest) -> AnalyticsRunResponse:
    anomalies = detect_anomalies(payload.transactions)
    forecast = forecast_monthly_expense(
        payload.transactions,
        reference_date=payload.referenceDate,
    )
    subscriptions = detect_subscriptions(payload.transactions)
    return AnalyticsRunResponse(
        anomalies=anomalies,
        forecast=forecast,
        subscriptions=subscriptions,
    )


@router.post("/insights/ask", response_model=InsightsAskResponse)
async def ask_insights(
    payload: InsightsAskRequest,
    rag_store: QdrantRAGStore = Depends(get_rag_store),
    llm_adapter: LLMAdapter = Depends(get_llm_adapter),
) -> InsightsAskResponse:
    retrieved: list[dict[str, Any]] = []
    try:
        retrieved = rag_store.search(payload.userId, payload.question, limit=8)
    except Exception:
        retrieved = []

    target_month = str(payload.aggregates.get("month") or "").strip()
    if not retrieved and payload.transactions:
        month_txs = (
            [
                tx
                for tx in payload.transactions
                if str(tx.get("occurredAt") or "").startswith(target_month)
            ]
            if target_month
            else []
        )
        candidates = month_txs if month_txs else payload.transactions
        for tx in candidates[:8]:
            tx_id = str(
                tx.get("transactionId") or tx.get("_id") or tx.get("id") or ""
            )
            summary, _ = QdrantRAGStore.build_text_summary(tx)
            retrieved.append(
                {
                    "transactionId": tx_id,
                    "textSummary": summary,
                    "amount": tx.get("amount"),
                    "merchantNormalized": tx.get("merchantNormalized"),
                    "category": tx.get("category"),
                }
            )

    cited_ids: list[str] = []
    compact_retrieved: list[dict[str, Any]] = []
    for item in retrieved:
        tx_id = str(item.get("transactionId") or "")
        if tx_id and tx_id not in cited_ids:
            cited_ids.append(tx_id)
        compact_retrieved.append(
            {
                "id": tx_id,
                "summary": item.get("textSummary") or "",
                "amount": item.get("amount"),
                "merchant": item.get("merchantNormalized"),
                "category": item.get("category"),
            }
        )

    enriched_aggregates = dict(payload.aggregates)
    if "forecast" not in enriched_aggregates and payload.transactions:
        enriched_aggregates["forecast"] = forecast_monthly_expense(
            payload.transactions
        )
    if "totalTransactionCount" not in enriched_aggregates and payload.transactions:
        enriched_aggregates["totalTransactionCount"] = len(payload.transactions)

    from app.ml.categorizer import STANDARD_CATEGORIES

    category_totals: dict[str, float] = {cat: 0.0 for cat in STANDARD_CATEGORIES}
    for row in enriched_aggregates.get("categoryBreakdown") or []:
        if isinstance(row, dict) and row.get("category"):
            category_totals[str(row["category"])] = float(row.get("amount") or 0.0)
    enriched_aggregates["allCategorySpend"] = category_totals

    q_lower = payload.question.lower()
    matched_category_fact: dict[str, Any] | None = None
    for cat, amt in category_totals.items():
        if cat.lower() in q_lower or any(
            part in q_lower for part in cat.lower().split() if len(part) >= 4
        ):
            matched_category_fact = {"category": cat, "spendINR": amt}
            break

    breakdown = enriched_aggregates.get("categoryBreakdown") or []
    top_cat = (
        f"{breakdown[0].get('category')} (INR {breakdown[0].get('amount')})"
        if isinstance(breakdown, list) and breakdown and isinstance(breakdown[0], dict)
        else "None"
    )
    top_merchants = enriched_aggregates.get("topMerchants") or []
    top_merchant = (
        f"{top_merchants[0].get('merchant')} (INR {top_merchants[0].get('amount')})"
        if isinstance(top_merchants, list) and top_merchants and isinstance(top_merchants[0], dict)
        else "None"
    )
    top_income = enriched_aggregates.get("topIncomeSources") or []
    top_sender = (
        f"{top_income[0].get('merchant')} (INR {top_income[0].get('amount')})"
        if isinstance(top_income, list) and top_income and isinstance(top_income[0], dict)
        else "None"
    )
    forecast_obj = enriched_aggregates.get("forecast") or {}
    projected_val = (
        forecast_obj.get("projectedSpend")
        if isinstance(forecast_obj, dict) and forecast_obj.get("projectedSpend") is not None
        else forecast_obj.get("projectedTotal")
        if isinstance(forecast_obj, dict)
        else None
    )

    explicit_facts = {
        "month": target_month or enriched_aggregates.get("month"),
        "topCategory": top_cat,
        "topSpendingMerchant": top_merchant,
        "topIncomeSender": top_sender,
        "projectedSpendINR": projected_val,
        "totalSpendINR": enriched_aggregates.get("totalSpend"),
        "totalIncomeINR": enriched_aggregates.get("totalCredit"),
    }

    system_prompt = (
        "You are the Smart-Track-AI Personal Finance Assistant.\n"
        "Rules:\n"
        "1. Always trust Explicit Facts and Requested Category Fact first.\n"
        "2. Use Exact Aggregates (JSON) for monthly totals, allCategorySpend (which lists INR 0.0 for categories with no spend), debitTransactionCount, creditTransactionCount, and forecast.projectedSpend / forecast.projectedTotal.\n"
        "3. Debit transactions are spending; credit transactions are income/refunds and are NOT included in projectedSpend or totalSpend.\n"
        "4. Never invent numbers or attribute totalSpend to a category whose spendINR is 0.0.\n"
        "5. Be concise (2-4 sentences) and cite exact INR amounts and transaction IDs."
    )
    fact_prefix = (
        f"Requested Category Fact (JSON): {json.dumps(matched_category_fact)}\n\n"
        if matched_category_fact is not None
        else ""
    )
    user_prompt = (
        f"Question: {payload.question}\n\n"
        f"{fact_prefix}"
        f"Explicit Facts (JSON): {json.dumps(explicit_facts, default=str)}\n\n"
        f"Exact Aggregates (JSON):\n{json.dumps(enriched_aggregates, default=str)}\n\n"
        f"Retrieved Transactions (JSON):\n{json.dumps(compact_retrieved, default=str)}"
    )

    provider, model_name = "local", "smart-track-qwen"
    settings_obj = getattr(llm_adapter, "settings", None)
    if settings_obj is not None and hasattr(settings_obj, "get_llm_credentials"):
        try:
            creds = settings_obj.get_llm_credentials()
            if isinstance(creds, tuple) and len(creds) == 4:
                provider, model_name = str(creds[0]), str(creds[1])
        except Exception:
            pass

    try:
        answer = await llm_adapter.generate(
            system_prompt=system_prompt,
            user_prompt=user_prompt,
            json_mode=False,
        )
    except Exception as exc:
        logger.warning("LLM generation failed in /internal/insights/ask: %r", exc)
        provider = "fallback"
        model_name = "aggregates-fallback"
        answer = (
            "Unable to generate an AI narrative right now. "
            f"Summary aggregates: {json.dumps(payload.aggregates, default=str)}"
        )

    return InsightsAskResponse(
        answer=answer,
        citedTransactionIds=cited_ids,
        modelName=model_name,
        provider=provider,
    )
