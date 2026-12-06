import inspect
import json
import logging
from typing import Any

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field

logger = logging.getLogger(__name__)

from app.agent import TOOL_DEFINITIONS, LedgerToolRunner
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
    return LLMAdapter(scrub_ollama=False)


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


def _format_num_variants(val: float | int) -> list[str]:
    num = float(val)
    variants = [f"{num:.2f}", f"{num:,.2f}", f"{num:g}", f"{num:,.0f}"]
    if num.is_integer():
        variants.extend([str(int(num)), f"{int(num):,}"])
    return list(dict.fromkeys(variants))


def _resolve_ledger_fact_answer(
    question: str,
    aggregates: dict[str, Any],
    month_txs: list[dict[str, Any]],
) -> tuple[str | None, list[list[str]], list[str]]:
    """Compute a deterministic verified answer for factual ledger questions."""
    q = question.lower()
    month_label = str(aggregates.get("month") or "this month")
    total_spend = float(aggregates.get("totalSpend") or 0.0)
    total_credit = float(aggregates.get("totalCredit") or 0.0)
    breakdown = aggregates.get("categoryBreakdown") or []
    top_income = aggregates.get("topIncomeSources") or []
    top_merchants = aggregates.get("topMerchants") or []
    subscriptions = aggregates.get("subscriptions") or []
    forecast = aggregates.get("forecast") or {}
    projected_val = (
        forecast.get("projectedSpend")
        if isinstance(forecast, dict) and forecast.get("projectedSpend") is not None
        else forecast.get("projectedTotal")
        if isinstance(forecast, dict)
        else None
    )

    debit_txs = [tx for tx in month_txs if str(tx.get("direction") or "") == "debit"]
    credit_txs = [tx for tx in month_txs if str(tx.get("direction") or "") == "credit"]
    debit_count = aggregates.get("debitTransactionCount")
    if debit_count is None:
        debit_count = (
            sum(int(row.get("count") or 0) for row in breakdown if isinstance(row, dict))
            if breakdown
            else len(debit_txs)
        )
    debit_count = int(debit_count or 0)
    credit_count = len(credit_txs)

    # 1. Specific category query (e.g. "How much did I spend on Healthcare?")
    all_cat_spend: dict[str, float] = aggregates.get("allCategorySpend") or {}
    for cat, amt in all_cat_spend.items():
        if cat.lower() in q or any(
            part in q for part in cat.lower().split() if len(part) >= 4
        ):
            amt_f = float(amt or 0.0)
            req = [_format_num_variants(amt_f)]
            forbidden = (
                [
                    f"{total_spend:.2f} on {cat.lower()}",
                    f"{int(total_spend)} on {cat.lower()}",
                    f"{total_spend:g} on {cat.lower()}",
                ]
                if amt_f == 0.0 and total_spend > 0
                else []
            )
            return (
                f"You spent INR {amt_f:.2f} on {cat} in {month_label}.",
                req,
                forbidden,
            )

    # 2. Top or least spending category
    if "category" in q and any(
        k in q for k in ("top", "most", "highest", "biggest", "largest")
    ):
        if isinstance(breakdown, list) and breakdown and isinstance(breakdown[0], dict):
            top_cat = str(breakdown[0].get("category") or "Uncategorized")
            top_amt = float(breakdown[0].get("amount") or 0.0)
            top_cnt = int(breakdown[0].get("count") or 0)
            return (
                f"Your top spending category in {month_label} is {top_cat} with INR {top_amt:.2f} across {top_cnt} debit transaction(s).",
                [[top_cat], _format_num_variants(top_amt)],
                [],
            )
        return (
            f"You have no debit spending recorded in {month_label} yet (INR 0.00).",
            [_format_num_variants(0.0)],
            [],
        )

    if "category" in q and any(
        k in q for k in ("least", "lowest", "smallest", "minimum")
    ):
        if isinstance(breakdown, list) and breakdown and isinstance(breakdown[-1], dict):
            low_cat = str(breakdown[-1].get("category") or "Uncategorized")
            low_amt = float(breakdown[-1].get("amount") or 0.0)
            low_cnt = int(breakdown[-1].get("count") or 0)
            return (
                f"Among active spending categories in {month_label}, the lowest spend is {low_cat} with INR {low_amt:.2f} across {low_cnt} debit transaction(s).",
                [[low_cat], _format_num_variants(low_amt)],
                [],
            )
        return (
            f"You have no debit spending recorded in {month_label} yet (INR 0.00).",
            [_format_num_variants(0.0)],
            [],
        )

    # 2b. Account balances & monthly budget
    account_balances = aggregates.get("accountBalances") or {}
    if any(k in q for k in ("balance", "bank account", "accounts", "how much money do i have", "budget")):
        accts = account_balances.get("accounts") or []
        total_bal = float(account_balances.get("totalBalance") or 0.0)
        budget = float(account_balances.get("monthlyBudget") or 0.0)
        if "budget" in q:
            if budget > 0:
                pct = (total_spend / budget) * 100
                return (
                    f"Your monthly budget is INR {budget:.2f}, and you have spent INR {total_spend:.2f} ({pct:.1f}%) in {month_label}.",
                    [_format_num_variants(budget), _format_num_variants(total_spend)],
                    [],
                )
            return (
                f"You haven't set a monthly budget yet. Current spend in {month_label} is INR {total_spend:.2f}.",
                [_format_num_variants(total_spend)],
                [],
            )
        if accts:
            parts = [
                f"{a.get('bankName')} •{a.get('accountLast4')} (INR {float(a.get('balance') or 0.0):.2f})"
                for a in accts
                if isinstance(a, dict)
            ]
            return (
                f"Your total balance across {len(accts)} account(s) is INR {total_bal:.2f}: {', '.join(parts)}.",
                [_format_num_variants(total_bal)],
                [],
            )

    # 3. Projected spend / forecast
    if any(k in q for k in ("projected", "forecast", "estimate", "estimated", "run rate")):
        if projected_val is not None:
            proj_f = float(projected_val)
            cur_f = float(forecast.get("currentSpend") or total_spend)
            days_el = forecast.get("daysElapsed")
            days_mo = forecast.get("daysInMonth")
            pace = (
                f" based on INR {cur_f:.2f} spent over {days_el} of {days_mo} days"
                if days_el and days_mo
                else f" based on current debit spend of INR {cur_f:.2f}"
            )
            return (
                f"Your projected spend for {month_label} is INR {proj_f:.2f},{pace} (credits/income excluded).",
                [_format_num_variants(proj_f)],
                ["includes both debit and credit", "both debit and credit"],
            )

    # 4. Who sent me money / income / credits
    if any(k in q for k in ("who sent", "sent me", "income", "credit", "received", "sender", "payer")):
        if total_credit > 0:
            if isinstance(top_income, list) and top_income and isinstance(top_income[0], dict):
                parts = [
                    f"{row.get('merchant')} (INR {float(row.get('amount') or 0.0):.2f})"
                    for row in top_income[:5]
                    if isinstance(row, dict)
                ]
                return (
                    f"In {month_label}, you received INR {total_credit:.2f} in total credits from: {', '.join(parts)}.",
                    [_format_num_variants(total_credit), [str(top_income[0].get("merchant") or "")]],
                    [],
                )
            return (
                f"In {month_label}, you received INR {total_credit:.2f} in total credits.",
                [_format_num_variants(total_credit)],
                [],
            )
        return (
            f"No incoming credits or money transfers were recorded in {month_label} (total income: INR 0.00).",
            [_format_num_variants(0.0)],
            [],
        )

    # 5. Recurring charges / subscriptions
    if any(k in q for k in ("recurring", "subscription", "subscriptions", "autopay", "repeat")):
        if isinstance(subscriptions, list) and subscriptions:
            parts = [
                f"{sub.get('merchant')} (~INR {float(sub.get('typicalAmount') or 0.0):.2f}, {sub.get('cadence', 'monthly')})"
                for sub in subscriptions[:5]
                if isinstance(sub, dict)
            ]
            return (
                f"Detected {len(subscriptions)} recurring charge(s): {', '.join(parts)}.",
                [[str(subscriptions[0].get("merchant") or "")]],
                [],
            )
        return (
            "No recurring charges or subscriptions have been detected in your transaction history yet.",
            [["no recurring", "0", "none"]],
            [],
        )

    # 6. Transaction count
    if "how many" in q and "transaction" in q:
        return (
            f"In {month_label}, you had {debit_count} debit transaction(s) totaling INR {total_spend:.2f} and {credit_count} credit transaction(s) totaling INR {total_credit:.2f}.",
            [[str(debit_count)]],
            [],
        )

    # 6b. Most expensive / largest / highest single purchase
    if any(k in q for k in ("most expensive", "largest", "biggest", "highest")) and any(
        k in q for k in ("purchase", "expense", "transaction", "spend", "spent", "payment", "tx")
    ):
        from datetime import datetime, timedelta, timezone

        pool = list(month_txs)
        period_label = f"in {month_label}"
        if "week" in q and pool:
            cutoff = datetime.now(timezone.utc) - timedelta(days=7)
            weekly_pool = []
            for tx in pool:
                raw_dt = str(tx.get("occurredAt") or "")
                try:
                    dt = datetime.fromisoformat(raw_dt.replace("Z", "+00:00"))
                    if dt >= cutoff:
                        weekly_pool.append(tx)
                except ValueError:
                    pass
            if weekly_pool:
                pool = weekly_pool
            period_label = "this week"

        debits = [tx for tx in pool if str(tx.get("direction") or "debit") == "debit"]
        if debits:
            top_tx = max(debits, key=lambda tx: float(tx.get("amount") or 0.0))
            amt = float(top_tx.get("amount") or 0.0)
            merch = str(
                top_tx.get("merchantNormalized") or top_tx.get("merchantRaw") or "Unknown"
            )
            cat = str(top_tx.get("category") or "Uncategorized")
            date_str = str(top_tx.get("occurredAt") or "")[:10]
            return (
                f"Your most expensive purchase {period_label} is INR {amt:.2f} at {merch} ({cat}) on {date_str}.",
                [_format_num_variants(amt), [merch]],
                [],
            )
        return (
            f"No debit purchases were recorded {period_label}.",
            [_format_num_variants(0.0)],
            [],
        )

    # 7. Spending jump / comparison / total spend (only when asking about overall/monthly total, not a specific merchant)
    if any(
        k in q
        for k in (
            "jump",
            "compare",
            "previous month",
            "total spend",
            "how much did i spend this month",
            "how much did i spend in total",
            "how much did i spend overall",
        )
    ):
        prev = aggregates.get("previousMonth") or {}
        prev_spend = float(prev.get("totalSpend") or 0.0) if isinstance(prev, dict) else 0.0
        prev_month = prev.get("month") if isinstance(prev, dict) else None
        top_m = (
            f" Top merchant: {top_merchants[0].get('merchant')} (INR {float(top_merchants[0].get('amount') or 0.0):.2f})."
            if isinstance(top_merchants, list) and top_merchants and isinstance(top_merchants[0], dict)
            else ""
        )
        comp = (
            f" compared to INR {prev_spend:.2f} in {prev_month}"
            if prev_month
            else ""
        )
        return (
            f"Your total debit spend in {month_label} is INR {total_spend:.2f}{comp}.{top_m}",
            [_format_num_variants(total_spend)],
            [],
        )

    return None, [], []


def _llm_matches_facts(
    answer: str,
    required_groups: list[list[str]],
    forbidden_tokens: list[str],
) -> bool:
    lower = answer.lower()
    for group in required_groups:
        non_empty = [tok.lower() for tok in group if tok]
        if non_empty and not any(tok in lower for tok in non_empty):
            return False
    for forbidden in forbidden_tokens:
        if forbidden and forbidden.lower() in lower:
            return False
    return True


@router.post("/insights/ask", response_model=InsightsAskResponse)
async def ask_insights(
    payload: InsightsAskRequest,
    rag_store: QdrantRAGStore = Depends(get_rag_store),
    llm_adapter: LLMAdapter = Depends(get_llm_adapter),
) -> InsightsAskResponse:
    target_month = str(payload.aggregates.get("month") or "").strip()
    q_lower = payload.question.lower()
    wants_all_time = any(
        k in q_lower for k in ("all time", "overall", "last month", "previous month")
    )

    month_txs: list[dict[str, Any]] = []
    if payload.transactions:
        month_txs = (
            [
                tx
                for tx in payload.transactions
                if str(tx.get("occurredAt") or "").startswith(target_month)
            ]
            if target_month
            else list(payload.transactions)
        )

    retrieved: list[dict[str, Any]] = []
    try:
        retrieved = rag_store.search(payload.userId, payload.question, limit=8)
    except Exception:
        retrieved = []

    if retrieved and target_month and payload.transactions and not wants_all_time:
        month_ids = {
            str(tx.get("transactionId") or tx.get("_id") or tx.get("id") or "")
            for tx in month_txs
        }
        month_ids.discard("")
        retrieved = [
            item
            for item in retrieved
            if str(item.get("transactionId") or "") in month_ids
        ]

    if not retrieved and payload.transactions:
        candidates = month_txs if (month_txs and not wants_all_time) else payload.transactions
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
    if "subscriptions" not in enriched_aggregates and payload.transactions:
        enriched_aggregates["subscriptions"] = detect_subscriptions(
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

    tool_runner = LedgerToolRunner(
        user_id=payload.userId,
        rag_store=rag_store,
        fallback_transactions=payload.transactions,
        fallback_aggregates=enriched_aggregates,
    )
    account_balances = await tool_runner.get_account_balances()
    if account_balances.get("accounts") or account_balances.get("monthlyBudget"):
        enriched_aggregates["accountBalances"] = account_balances

    verified_answer, required_groups, forbidden_tokens = _resolve_ledger_fact_answer(
        payload.question,
        enriched_aggregates,
        month_txs,
    )

    system_prompt = (
        "You are the Smart-Track-AI Personal Finance Assistant.\n"
        "Rules:\n"
        "1. Always trust Verified Ledger Fact, Explicit Facts, and Requested Category Fact first.\n"
        "2. Use Exact Aggregates (JSON) and Account Balances for monthly totals, allCategorySpend (which lists INR 0.0 for categories with no spend), debitTransactionCount, and forecast.projectedSpend / forecast.projectedTotal.\n"
        "3. Debit transactions are spending; credit transactions are income/refunds and are NOT included in projectedSpend or totalSpend.\n"
        "4. Never invent numbers or attribute totalSpend to a category whose spendINR is 0.0.\n"
        "5. Be concise (2-4 sentences) and cite exact INR amounts and transaction IDs."
    )
    fact_prefix = (
        f"Requested Category Fact (JSON): {json.dumps(matched_category_fact)}\n\n"
        if matched_category_fact is not None
        else ""
    )
    verified_prefix = (
        f"Verified Ledger Fact (MUST match these exact numbers and facts): {verified_answer}\n\n"
        if verified_answer
        else ""
    )
    prompt_aggregates = {
        k: v
        for k, v in enriched_aggregates.items()
        if k not in ("dailySeries", "allCategorySpend")
    }
    user_prompt = (
        f"Question: {payload.question}\n\n"
        f"{verified_prefix}"
        f"{fact_prefix}"
        f"Explicit Facts (JSON): {json.dumps(explicit_facts, default=str)}\n\n"
        f"Exact Aggregates (JSON):\n{json.dumps(prompt_aggregates, default=str)}\n\n"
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

    can_use_tools = inspect.iscoroutinefunction(
        getattr(llm_adapter, "generate_with_tools", None)
    )
    has_plain_generate = inspect.iscoroutinefunction(
        getattr(llm_adapter, "generate", None)
    )

    try:
        if can_use_tools and (
            provider not in ("ollama", "local") or not has_plain_generate
        ):
            answer = await llm_adapter.generate_with_tools(
                system_prompt=system_prompt,
                user_prompt=user_prompt,
                tools=TOOL_DEFINITIONS,
                tool_executor=tool_runner.execute,
                max_steps=4,
            )
        else:
            answer = await llm_adapter.generate(
                system_prompt=system_prompt,
                user_prompt=user_prompt,
                json_mode=False,
            )
        for qid in tool_runner.queried_tx_ids:
            if qid and qid not in cited_ids:
                cited_ids.append(qid)
        if verified_answer and not _llm_matches_facts(
            answer, required_groups, forbidden_tokens
        ):
            logger.info(
                "LLM answer contradicted verified ledger facts; substituting verified answer."
            )
            answer = verified_answer
    except Exception as exc:
        logger.warning("LLM generation failed in /internal/insights/ask: %r", exc)
        if verified_answer:
            answer = verified_answer
        else:
            provider = "fallback"
            model_name = "aggregates-fallback"
            answer = (
                f"For {target_month or 'this month'}, total spend is INR {float(payload.aggregates.get('totalSpend') or 0):.2f} "
                f"and total income is INR {float(payload.aggregates.get('totalCredit') or 0):.2f}. "
                f"Top category: {top_cat}; top merchant: {top_merchant}."
            )

    return InsightsAskResponse(
        answer=answer,
        citedTransactionIds=cited_ids,
        modelName=model_name,
        provider=provider,
    )
