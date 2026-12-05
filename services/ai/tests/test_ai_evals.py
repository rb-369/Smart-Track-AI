import pytest

from app.api.internal import InsightsAskRequest, ask_insights
from evals.run_evals import (
    RAG_CASES,
    SAMPLE_AGGREGATES,
    SAMPLE_TRANSACTIONS,
    evaluate_answer,
    run_categorization_evals,
)


class _CapturingLLM:
    def __init__(self, canned_answers: dict[str, str] | None = None) -> None:
        self.calls: list[tuple[str, str]] = []
        self.canned_answers = canned_answers or {}

    async def generate(
        self, system_prompt: str, user_prompt: str, json_mode: bool = False
    ) -> str:
        self.calls.append((system_prompt, user_prompt))
        for key, val in self.canned_answers.items():
            if key.lower() in user_prompt.lower():
                return val
        return "Default grounded response."


class _EmptyRagStore:
    def search(self, user_id: str, query: str, limit: int = 8):
        return []


@pytest.mark.asyncio
async def test_categorization_eval_suite_passes() -> None:
    results = await run_categorization_evals()
    failures = [(name, detail) for name, ok, detail in results if not ok]
    assert not failures, f"Categorization eval failures: {failures}"


@pytest.mark.asyncio
async def test_ask_insights_enriches_forecast_and_counts_in_prompt() -> None:
    llm = _CapturingLLM()
    req = InsightsAskRequest(
        userId="u1",
        question="What is my projected spend this month?",
        aggregates={
            "month": "2026-12",
            "totalSpend": 1450.0,
            "totalCredit": 5000.0,
            "categoryBreakdown": [
                {"category": "Food & Dining", "amount": 1000.0, "count": 1},
            ],
        },
        transactions=SAMPLE_TRANSACTIONS,
    )
    res = await ask_insights(req, rag_store=_EmptyRagStore(), llm_adapter=llm)  # type: ignore[arg-type]
    assert res.modelName
    assert res.provider
    assert len(llm.calls) == 1
    sys_prompt, user_prompt = llm.calls[0]
    assert "projectedSpend" in sys_prompt
    assert "projectedTotal" in user_prompt
    assert "totalTransactionCount" in user_prompt


def test_rag_eval_assertions_catch_hallucinations() -> None:
    projected_case = next(c for c in RAG_CASES if c.name == "projected_spend")
    ok_good, _ = evaluate_answer(
        projected_case,
        "Your projected spend for December 2026 is INR 6200 based on current debit pacing.",
    )
    assert ok_good

    ok_bad, _ = evaluate_answer(
        projected_case,
        "Projected spend is 19.7 INR and includes both debit and credit transactions.",
    )
    assert not ok_bad

    zero_case = next(c for c in RAG_CASES if c.name == "zero_category_no_hallucination")
    ok_zero, _ = evaluate_answer(
        zero_case, "You spent INR 0.0 on Healthcare this month."
    )
    assert ok_zero
    ok_zero_bad, _ = evaluate_answer(
        zero_case, "You spent INR 1000.0 on Healthcare this month."
    )
    assert not ok_zero_bad
