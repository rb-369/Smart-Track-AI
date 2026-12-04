import json
import uuid
from types import SimpleNamespace
from unittest.mock import AsyncMock, MagicMock

from fastapi import Depends, FastAPI
from fastapi.testclient import TestClient
import httpx
import pytest
from qdrant_client.models import Distance, FieldCondition, Filter, MatchValue

from app.config import Settings
from app.llm.adapter import LLMAdapter
from app.llm.scrubber import scrub_pii
from app.rag.store import QdrantRAGStore
from app.security import verify_internal_secret


# ---------------------------------------------------------------------------
# 1. PII Scrubber Tests
# ---------------------------------------------------------------------------


def test_scrub_pii_iob_sms_example() -> None:
    raw = (
        "Your a/c XXXXX52 is debited by Rs. 450.00 on 2026-05-01 "
        "to 865xxxxx!ptyes (ref 6512345678). Avl Bal: Rs. 12340.50"
    )
    scrubbed = scrub_pii(raw)

    assert "XXXXX52" not in scrubbed
    assert "865xxxxx!ptyes" not in scrubbed
    assert "6512345678" not in scrubbed
    assert "[ACCOUNT]" in scrubbed
    assert "[PHONE]" in scrubbed
    assert "ref [REF]" in scrubbed
    assert "Rs. 450.00" in scrubbed


def test_scrub_pii_accounts_phones_cards_and_refs() -> None:
    raw = (
        "Debited from A/C 1234567890 and acct 99887766, "
        "card ending 4321, phone +91 9876543210 or 9812345678, "
        "UTR 987654321012."
    )
    scrubbed = scrub_pii(raw)

    assert "1234567890" not in scrubbed
    assert "99887766" not in scrubbed
    assert "4321" not in scrubbed
    assert "9876543210" not in scrubbed
    assert "9812345678" not in scrubbed
    assert "987654321012" not in scrubbed
    assert "[ACCOUNT]" in scrubbed
    assert "[CARD]" in scrubbed
    assert "[PHONE]" in scrubbed
    assert "[REF]" in scrubbed


# ---------------------------------------------------------------------------
# 2. LLM Adapter Tests (Provider Routing & Pre-Call PII Scrubbing)
# ---------------------------------------------------------------------------


def _mock_httpx_client(monkeypatch: pytest.MonkeyPatch, response_json: dict) -> list[dict]:
    captured_calls: list[dict] = []

    class MockAsyncClient:
        def __init__(self, *args, **kwargs) -> None:
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, exc_type, exc, tb) -> None:
            return None

        async def post(self, url: str, **kwargs):
            captured_calls.append({"url": url, **kwargs})
            request = httpx.Request("POST", url)
            return httpx.Response(200, json=response_json, request=request)

    monkeypatch.setattr(httpx, "AsyncClient", MockAsyncClient)
    return captured_calls


@pytest.mark.asyncio
async def test_llm_adapter_gemini_scrubs_pii_and_routes(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    calls = _mock_httpx_client(
        monkeypatch,
        {"candidates": [{"content": {"parts": [{"text": '{"category": "Food"}'}]}}]},
    )
    cfg = Settings(
        LLM_PROVIDER="gemini",
        GEMINI_MODEL="gemini-2.5-flash",
        GEMINI_API_KEY="gem-secret",
    )
    adapter = LLMAdapter(settings=cfg)

    result = await adapter.generate(
        system_prompt="Classify transaction.",
        user_prompt="Paid Rs. 320 from a/c XXXXX52 to 9876543210 ref 6512345678",
        json_mode=True,
    )

    assert result == '{"category": "Food"}'
    assert len(calls) == 1
    call = calls[0]
    assert (
        call["url"]
        == "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent"
    )
    assert call["params"] == {"key": "gem-secret"}
    assert call["json"]["generationConfig"] == {"responseMimeType": "application/json"}

    sent_user_text = call["json"]["contents"][0]["parts"][0]["text"]
    assert "XXXXX52" not in sent_user_text
    assert "9876543210" not in sent_user_text
    assert "6512345678" not in sent_user_text
    assert "[ACCOUNT]" in sent_user_text
    assert "[PHONE]" in sent_user_text
    assert "[REF]" in sent_user_text


@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("provider", "key_field", "model_field", "expected_model", "expected_base"),
    [
        (
            "openai",
            "OPENAI_API_KEY",
            "OPENAI_MODEL",
            "gpt-4o-mini",
            "https://api.openai.com/v1",
        ),
        (
            "openrouter",
            "OPENROUTER_API_KEY",
            "OPENROUTER_MODEL",
            "qwen/qwen-2.5-72b-instruct",
            "https://openrouter.ai/api/v1",
        ),
        (
            "nvidia",
            "NVIDIA_API_KEY",
            "NVIDIA_MODEL",
            "meta/llama-3.1-70b-instruct",
            "https://integrate.api.nvidia.com/v1",
        ),
    ],
)
async def test_llm_adapter_openai_compatible_providers(
    monkeypatch: pytest.MonkeyPatch,
    provider: str,
    key_field: str,
    model_field: str,
    expected_model: str,
    expected_base: str,
) -> None:
    calls = _mock_httpx_client(
        monkeypatch,
        {"choices": [{"message": {"content": "ok-compat"}}]},
    )
    cfg = Settings(
        LLM_PROVIDER=provider,  # type: ignore[arg-type]
        **{key_field: "compat-key"},
    )
    assert cfg.get_llm_credentials() == (provider, expected_model, "compat-key", expected_base)
    adapter = LLMAdapter(settings=cfg)

    result = await adapter.generate(
        system_prompt="System",
        user_prompt="Transfer from A/C 1234567890",
        json_mode=True,
    )

    assert result == "ok-compat"
    assert len(calls) == 1
    call = calls[0]
    assert call["url"] == f"{expected_base}/chat/completions"
    assert call["headers"]["Authorization"] == "Bearer compat-key"
    assert call["json"]["model"] == expected_model
    assert call["json"]["response_format"] == {"type": "json_object"}
    sent_payload_str = json.dumps(call["json"])
    assert "1234567890" not in sent_payload_str
    assert "[ACCOUNT]" in sent_payload_str


@pytest.mark.asyncio
async def test_llm_adapter_ollama_routing_and_custom_base_url(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    calls = _mock_httpx_client(
        monkeypatch,
        {"message": {"content": "ok-ollama"}},
    )
    cfg = Settings(
        LLM_PROVIDER="ollama",
        LOCAL_LLM_MODEL="llama3.2",
        LOCAL_LLM_BASE_URL="http://127.0.0.1:11434/",
    )
    adapter = LLMAdapter(settings=cfg)

    result = await adapter.generate(
        system_prompt="System",
        user_prompt="Paid via 865xxxxx!ptyes",
        json_mode=True,
    )

    assert result == "ok-ollama"
    assert len(calls) == 1
    call = calls[0]
    assert call["url"] == "http://127.0.0.1:11434/api/chat"
    assert call["json"]["model"] == "llama3.2"
    assert call["json"]["stream"] is False
    assert call["json"]["format"] == "json"
    assert "865xxxxx!ptyes" not in call["json"]["messages"][1]["content"]


@pytest.mark.asyncio
async def test_llm_adapter_default_local_routing(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    calls = _mock_httpx_client(
        monkeypatch,
        {"message": {"content": "ok-local"}},
    )
    cfg = Settings(_env_file=None)
    assert cfg.LLM_PROVIDER == "local"
    assert cfg.get_llm_credentials() == (
        "ollama",
        "smart-track-qwen",
        "",
        "http://localhost:11434",
    )

    adapter = LLMAdapter(settings=cfg)
    result = await adapter.generate(
        system_prompt="System",
        user_prompt="Paid Rs. 250 at cafe",
        json_mode=False,
    )

    assert result == "ok-local"
    assert len(calls) == 1
    call = calls[0]
    assert call["url"] == "http://localhost:11434/api/chat"
    assert call["json"]["model"] == "smart-track-qwen"


# ---------------------------------------------------------------------------
# 3. Qdrant RAG Store Tests (Mocked QdrantClient & Embedder)
# ---------------------------------------------------------------------------


def test_qdrant_rag_store_ensure_collection_and_upsert() -> None:
    mock_client = MagicMock()
    mock_client.collection_exists.return_value = False
    mock_embedder = MagicMock()
    mock_embedder.encode.return_value = [0.1] * 384

    store = QdrantRAGStore(client=mock_client, embedder=mock_embedder)
    store.ensure_collection()

    mock_client.create_collection.assert_called_once()
    create_kwargs = mock_client.create_collection.call_args.kwargs
    assert create_kwargs["collection_name"] == "transactions_rag"
    assert create_kwargs["vectors_config"].size == 384
    assert create_kwargs["vectors_config"].distance == Distance.COSINE

    tx = {
        "_id": "tx_001",
        "direction": "debit",
        "amount": 540,
        "merchantNormalized": "Swiggy",
        "occurredAt": "2026-05-01T13:15:00Z",
        "category": "Food & Dining",
        "status": "completed",
        "userContext": {"note": "Team lunch", "tags": ["lunch", "office"]},
    }
    point_id = store.upsert_transaction("user_42", tx)

    expected_id = str(uuid.uuid5(uuid.NAMESPACE_DNS, "tx_001"))
    assert point_id == expected_id
    expected_summary = (
        "debit of INR 540 at Swiggy on 2026-05-01T13:15:00Z "
        "in category Food & Dining. Context: Team lunch Tags: lunch, office"
    )
    mock_embedder.encode.assert_called_once_with(expected_summary)

    mock_client.upsert.assert_called_once()
    upsert_kwargs = mock_client.upsert.call_args.kwargs
    assert upsert_kwargs["collection_name"] == "transactions_rag"
    point = upsert_kwargs["points"][0]
    assert point.id == expected_id
    assert point.payload["userId"] == "user_42"
    assert point.payload["transactionId"] == "tx_001"
    assert point.payload["direction"] == "debit"
    assert point.payload["amount"] == 540.0
    assert point.payload["category"] == "Food & Dining"
    assert point.payload["merchantNormalized"] == "Swiggy"
    assert point.payload["status"] == "completed"
    assert point.payload["textSummary"] == expected_summary
    assert isinstance(point.payload["occurredAtTs"], int) and point.payload["occurredAtTs"] > 0


def test_qdrant_rag_store_search_enforces_user_id_filter() -> None:
    mock_client = MagicMock()
    mock_client.query_points.return_value = SimpleNamespace(
        points=[
            SimpleNamespace(
                id="pt-1",
                score=0.92,
                payload={
                    "userId": "user_42",
                    "transactionId": "tx_001",
                    "textSummary": "debit of INR 540 at Swiggy",
                },
            )
        ]
    )
    mock_embedder = MagicMock()
    mock_embedder.encode.return_value = [0.2] * 384

    store = QdrantRAGStore(client=mock_client, embedder=mock_embedder)
    results = store.search("user_42", "food delivery spend", limit=5)

    assert len(results) == 1
    assert results[0]["transactionId"] == "tx_001"
    assert results[0]["score"] == 0.92

    mock_client.query_points.assert_called_once()
    call_kwargs = mock_client.query_points.call_args.kwargs
    assert call_kwargs["collection_name"] == "transactions_rag"
    assert call_kwargs["limit"] == 5

    query_filter = call_kwargs["query_filter"]
    assert isinstance(query_filter, Filter)
    assert query_filter.must == [
        FieldCondition(key="userId", match=MatchValue(value="user_42"))
    ]


def test_qdrant_rag_store_search_rejects_empty_user_id() -> None:
    store = QdrantRAGStore(client=MagicMock(), embedder=MagicMock())
    with pytest.raises(ValueError, match="user_id"):
        store.search("", "lunch")


# ---------------------------------------------------------------------------
# 4. Internal Auth Middleware Tests
# ---------------------------------------------------------------------------


def test_verify_internal_secret_rejects_missing_and_invalid(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("INTERNAL_API_SECRET", "super-secret-token")

    test_app = FastAPI()

    @test_app.get("/internal/ping", dependencies=[Depends(verify_internal_secret)])
    async def ping() -> dict[str, str]:
        return {"ok": "yes"}

    client = TestClient(test_app)

    missing_res = client.get("/internal/ping")
    assert missing_res.status_code == 401

    invalid_res = client.get(
        "/internal/ping",
        headers={"X-Internal-Secret": "wrong-secret"},
    )
    assert invalid_res.status_code == 403

    valid_res = client.get(
        "/internal/ping",
        headers={"X-Internal-Secret": "super-secret-token"},
    )
    assert valid_res.status_code == 200
    assert valid_res.json() == {"ok": "yes"}
