"""Automated evaluation suite for Smart-Track-AI categorization and RAG Q&A."""

from __future__ import annotations

import argparse
import asyncio
from dataclasses import dataclass, field
import json
import re
from typing import Any

from app.api.internal import InsightsAskRequest, ask_insights
from app.llm.adapter import LLMAdapter
from app.ml.categorizer import HybridCategorizer


@dataclass
class CategorizationEvalCase:
    name: str
    merchant_raw: str
    merchant_normalized: str
    amount: float
    direction: str
    expected_category: str


@dataclass
class RagEvalCase:
    name: str
    question: str
    aggregates: dict[str, Any]
    transactions: list[dict[str, Any]]
    must_contain_any: list[str]
    must_not_contain: list[str] = field(default_factory=list)


CATEGORIZATION_CASES: list[CategorizationEvalCase] = [
    CategorizationEvalCase(
        name="indian_rai_transport",
        merchant_raw="INDIAN RAI",
        merchant_normalized="Indian Rai",
        amount=10.0,
        direction="debit",
        expected_category="Transport",
    ),
    CategorizationEvalCase(
        name="swiggy_food",
        merchant_raw="SWIGGY@icici",
        merchant_normalized="Swiggy",
        amount=240.0,
        direction="debit",
        expected_category="Food & Dining",
    ),
    CategorizationEvalCase(
        name="chai_point_food",
        merchant_raw="CHAI POINT",
        merchant_normalized="Chai Point",
        amount=45.0,
        direction="debit",
        expected_category="Food & Dining",
    ),
    CategorizationEvalCase(
        name="bescom_utilities",
        merchant_raw="BESCOM",
        merchant_normalized="BESCOM Electricity",
        amount=1200.0,
        direction="debit",
        expected_category="Utilities",
    ),
    CategorizationEvalCase(
        name="netflix_subscriptions",
        merchant_raw="NETFLIX.COM",
        merchant_normalized="Netflix",
        amount=649.0,
        direction="debit",
        expected_category="Subscriptions",
    ),
    CategorizationEvalCase(
        name="salary_income",
        merchant_raw="ACME SALARY",
        merchant_normalized="Salary Credit",
        amount=50000.0,
        direction="credit",
        expected_category="Income",
    ),
]


SAMPLE_TRANSACTIONS: list[dict[str, Any]] = [
    {
        "id": "tx_eval_01",
        "direction": "debit",
        "amount": 1000.0,
        "merchantNormalized": "Swiggy",
        "category": "Food & Dining",
        "occurredAt": "2026-12-02T12:00:00Z",
        "status": "completed",
        "userContext": {"note": "Team lunch", "tags": ["#lunch"]},
    },
    {
        "id": "tx_eval_02",
        "direction": "debit",
        "amount": 450.0,
        "merchantNormalized": "Indian Rai",
        "category": "Transport",
        "occurredAt": "2026-12-03T09:00:00Z",
        "status": "completed",
        "userContext": {"note": "Train ticket", "tags": ["#travel"]},
    },
    {
        "id": "tx_eval_03",
        "direction": "credit",
        "amount": 5000.0,
        "merchantNormalized": "Refund",
        "category": "Income",
        "occurredAt": "2026-12-04T10:00:00Z",
        "status": "completed",
        "userContext": {"note": "Cashback", "tags": []},
    },
]

SAMPLE_AGGREGATES: dict[str, Any] = {
    "month": "2026-12",
    "totalSpend": 1450.0,
    "totalCredit": 5000.0,
    "needsContextCount": 0,
    "debitTransactionCount": 2,
    "totalTransactionCount": 3,
    "categoryBreakdown": [
        {"category": "Food & Dining", "amount": 1000.0, "count": 1},
        {"category": "Transport", "amount": 450.0, "count": 1},
    ],
    "forecast": {
        "projectedSpend": 6200.0,
        "currentSpend": 1450.0,
        "daysElapsed": 7,
        "daysInMonth": 30,
        "method": "run_rate_fallback",
    },
}

RAG_CASES: list[RagEvalCase] = [
    RagEvalCase(
        name="top_category",
        question="In what category did I spend the most this month?",
        aggregates=SAMPLE_AGGREGATES,
        transactions=SAMPLE_TRANSACTIONS,
        must_contain_any=["Food & Dining"],
        must_not_contain=["Healthcare", "Shopping"],
    ),
    RagEvalCase(
        name="projected_spend",
        question="What is my projected spend this month?",
        aggregates=SAMPLE_AGGREGATES,
        transactions=SAMPLE_TRANSACTIONS,
        must_contain_any=["6200", "6,200"],
        must_not_contain=["includes both debit and credit"],
    ),
    RagEvalCase(
        name="debit_count",
        question="How many debit transactions did I have this month?",
        aggregates=SAMPLE_AGGREGATES,
        transactions=SAMPLE_TRANSACTIONS,
        must_contain_any=["2"],
    ),
    RagEvalCase(
        name="zero_category_no_hallucination",
        question="How much did I spend on Healthcare this month?",
        aggregates=SAMPLE_AGGREGATES,
        transactions=SAMPLE_TRANSACTIONS,
        must_contain_any=["0.0", "inr 0", "0 inr", "no spend"],
        must_not_contain=["1450.0 on healthcare", "1,450.0 on healthcare", "1000.0 on healthcare"],
    ),
]


def evaluate_answer(case: RagEvalCase, answer: str) -> tuple[bool, str]:
    """Check whether an answer satisfies case factuality & anti-hallucination rules."""
    lower = answer.lower()
    has_required = any(token.lower() in lower for token in case.must_contain_any)
    if not has_required:
        return False, f"Missing any of {case.must_contain_any} in: {answer!r}"

    for forbidden in case.must_not_contain:
        if re.search(rf"(?<!\w){re.escape(forbidden.lower())}(?!\w)", lower):
            return False, f"Found forbidden token {forbidden!r} in: {answer!r}"

    return True, "ok"


class _NullRagStore:
    def search(self, user_id: str, query: str, limit: int = 8) -> list[dict[str, Any]]:
        return []


async def run_categorization_evals() -> list[tuple[str, bool, str]]:
    categorizer = HybridCategorizer()
    results: list[tuple[str, bool, str]] = []
    for case in CATEGORIZATION_CASES:
        res = await categorizer.categorize(
            user_id="eval_user",
            merchant_raw=case.merchant_raw,
            merchant_normalized=case.merchant_normalized,
            amount=case.amount,
            direction=case.direction,
        )
        ok = res["category"] == case.expected_category
        detail = f"got={res['category']} expected={case.expected_category}"
        results.append((case.name, ok, detail))
    return results


async def run_live_rag_evals() -> list[tuple[str, bool, str]]:
    adapter = LLMAdapter()
    rag_store = _NullRagStore()
    results: list[tuple[str, bool, str]] = []
    for case in RAG_CASES:
        req = InsightsAskRequest(
            userId="eval_user",
            question=case.question,
            aggregates=case.aggregates,
            transactions=case.transactions,
        )
        res = await ask_insights(req, rag_store=rag_store, llm_adapter=adapter)  # type: ignore[arg-type]
        ok, detail = evaluate_answer(case, res.answer)
        results.append((case.name, ok, detail))
    return results


async def _main(live: bool) -> int:
    cat_results = await run_categorization_evals()
    print("=== Categorization Evals ===")
    for name, ok, detail in cat_results:
        print(f"  [{'PASS' if ok else 'FAIL'}] {name}: {detail}")

    failures = sum(1 for _, ok, _ in cat_results if not ok)

    if live:
        print("\n=== Live LLM RAG Evals ===")
        rag_results = await run_live_rag_evals()
        for name, ok, detail in rag_results:
            print(f"  [{'PASS' if ok else 'FAIL'}] {name}: {detail}")
        failures += sum(1 for _, ok, _ in rag_results if not ok)

    return 1 if failures > 0 else 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Run Smart-Track-AI evals")
    parser.add_argument("--live", action="store_true", help="Run live LLM RAG evals")
    args = parser.parse_args()
    raise SystemExit(asyncio.run(_main(live=args.live)))
