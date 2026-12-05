import json
from typing import Any

import httpx
import pytest

from app.agent import TOOL_DEFINITIONS, LedgerToolRunner
from app.api.internal import InsightsAskRequest, ask_insights
from app.config import Settings
from app.llm.adapter import LLMAdapter


@pytest.mark.asyncio
async def test_ledger_tool_runner_queries_and_summarizes_fallback_data() -> None:
    txs = [
        {
            "_id": "tx_1",
            "direction": "debit",
            "amount": 250.0,
            "merchantNormalized": "Swiggy",
            "category": "Food & Dining",
            "occurredAt": "2026-12-03T12:00:00Z",
        },
        {
            "_id": "tx_2",
            "direction": "debit",
            "amount": 150.0,
            "merchantNormalized": "Indian Rai",
            "category": "Transport",
            "occurredAt": "2026-11-28T09:00:00Z",
        },
        {
            "_id": "tx_3",
            "direction": "credit",
            "amount": 5000.0,
            "merchantNormalized": "Employer",
            "category": "Income",
            "occurredAt": "2026-12-01T10:00:00Z",
        },
    ]
    runner = LedgerToolRunner(
        user_id="user_1",
        mongo_db=None,
        fallback_transactions=txs,
        fallback_aggregates={"month": "2026-12"},
    )
    # Prevent fallback to real local/Atlas Mongo during unit test
    runner._mongo_checked = True

    dec_summary = await runner.execute("get_monthly_summary", {"month": "2026-12"})
    assert dec_summary["totalSpend"] == 250.0
    assert dec_summary["totalCredit"] == 5000.0
    assert dec_summary["debitTransactionCount"] == 1

    nov_txs = await runner.execute(
        "query_transactions", {"month": "2026-11", "merchant": "Indian"}
    )
    assert nov_txs["count"] == 1
    assert nov_txs["totalAmount"] == 150.0
    assert "tx_2" in runner.queried_tx_ids


@pytest.mark.asyncio
async def test_llm_adapter_tool_loop_executes_openai_compat_tool_calls(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    calls: list[dict[str, Any]] = []

    async def fake_post(self, url: str, headers=None, json=None, params=None):  # type: ignore[no-untyped-def]
        calls.append({"url": url, "json": json})
        if len(calls) == 1:
            return httpx.Response(
                200,
                json={
                    "choices": [
                        {
                            "message": {
                                "role": "assistant",
                                "content": None,
                                "tool_calls": [
                                    {
                                        "id": "call_1",
                                        "type": "function",
                                        "function": {
                                            "name": "query_transactions",
                                            "arguments": '{"merchant": "Swiggy"}',
                                        },
                                    }
                                ],
                            }
                        }
                    ]
                },
                request=httpx.Request("POST", url),
            )
        return httpx.Response(
            200,
            json={
                "choices": [
                    {
                        "message": {
                            "role": "assistant",
                            "content": "You spent INR 250.00 on Swiggy.",
                        }
                    }
                ]
            },
            request=httpx.Request("POST", url),
        )

    monkeypatch.setattr(httpx.AsyncClient, "post", fake_post)
    settings = Settings(
        LLM_PROVIDER="openai",
        OPENAI_API_KEY="sk-test",
        OPENAI_MODEL="gpt-4o-mini",
    )
    adapter = LLMAdapter(settings=settings)
    runner = LedgerToolRunner(
        user_id="user_1",
        fallback_transactions=[
            {
                "id": "tx_sw_1",
                "direction": "debit",
                "amount": 250.0,
                "merchantNormalized": "Swiggy",
                "category": "Food & Dining",
                "occurredAt": "2026-12-03T12:00:00Z",
            }
        ],
    )
    runner._mongo_checked = True

    answer = await adapter.generate_with_tools(
        system_prompt="Be accurate.",
        user_prompt="How much did I spend on Swiggy?",
        tools=TOOL_DEFINITIONS,
        tool_executor=runner.execute,
    )
    assert "250.00" in answer
    assert len(calls) == 2
    assert "tx_sw_1" in runner.queried_tx_ids


@pytest.mark.asyncio
async def test_ask_insights_uses_tool_calling_and_merges_citations() -> None:
    class _ToolCallingLLM:
        async def generate_with_tools(
            self, system_prompt, user_prompt, tools, tool_executor, max_steps=4
        ) -> str:
            res = await tool_executor("query_transactions", {"merchant": "Swiggy"})
            return f"Verified from DB: {res['count']} tx totaling INR {res['totalAmount']:.2f}."

    req = InsightsAskRequest(
        userId="u1",
        question="How much did I spend on Swiggy?",
        aggregates={"month": "2026-12", "totalSpend": 250.0, "totalCredit": 0.0},
        transactions=[
            {
                "id": "tx_sw_99",
                "direction": "debit",
                "amount": 250.0,
                "merchantNormalized": "Swiggy",
                "category": "Food & Dining",
                "occurredAt": "2026-12-03T12:00:00Z",
            }
        ],
    )
    res = await ask_insights(req, rag_store=None, llm_adapter=_ToolCallingLLM())  # type: ignore[arg-type]
    assert "250.00" in res.answer
    assert "tx_sw_99" in res.citedTransactionIds
