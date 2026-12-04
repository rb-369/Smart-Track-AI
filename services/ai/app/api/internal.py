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

    if not retrieved and payload.transactions:
        for tx in payload.transactions[:8]:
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
    for item in retrieved:
        tx_id = str(item.get("transactionId") or "")
        if tx_id and tx_id not in cited_ids:
            cited_ids.append(tx_id)

    system_prompt = (
        "You are a personal finance assistant for Smart-Track-AI. "
        "Answer the user's question using ONLY the provided exact aggregates and "
        "retrieved transaction records. Cite only observed amounts, merchants, and "
        "transaction IDs. Never invent or extrapolate figures."
    )
    user_prompt = (
        f"Question: {payload.question}\n\n"
        f"Exact Aggregates (JSON):\n{json.dumps(payload.aggregates, default=str)}\n\n"
        f"Retrieved Transactions (JSON):\n{json.dumps(retrieved, default=str)}"
    )

    try:
        answer = await llm_adapter.generate(
            system_prompt=system_prompt,
            user_prompt=user_prompt,
            json_mode=False,
        )
    except Exception as exc:
        logger.warning("LLM generation failed in /internal/insights/ask: %r", exc)
        answer = (
            "Unable to generate an AI narrative right now. "
            f"Summary aggregates: {json.dumps(payload.aggregates, default=str)}"
        )

    return InsightsAskResponse(answer=answer, citedTransactionIds=cited_ids)
