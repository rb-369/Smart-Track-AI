import json
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock

from fastapi.testclient import TestClient
import pytest

from app.api.internal import get_categorizer, get_llm_adapter, get_rag_store
from app.config import Settings
from app.main import app
from app.ml.analytics import (
    detect_anomalies,
    detect_subscriptions,
    forecast_monthly_expense,
)
from app.ml.categorizer import HybridCategorizer


def _build_55_labeled_transactions() -> list[dict]:
    """Create 55 synthetic labeled transactions across 3 non-rule-matching merchants."""
    txs: list[dict] = []
    # 20 coffee shop transactions -> Food & Dining
    for i in range(20):
        txs.append(
            {
                "_id": f"tx-food-{i}",
                "merchantRaw": f"THIRDWAVECOFFEE{i}@icici",
                "merchantNormalized": "Third Wave Coffee",
                "amount": 250 + (i % 5) * 10,
                "direction": "debit",
                "category": "Food & Dining",
            }
        )
    # 20 cinema transactions -> Entertainment
    for i in range(20):
        txs.append(
            {
                "_id": f"tx-ent-{i}",
                "merchantRaw": f"PVRINOXCINEMA{i}@hdfc",
                "merchantNormalized": "PVR Cinemas",
                "amount": 450 + (i % 4) * 50,
                "direction": "debit",
                "category": "Entertainment",
            }
        )
    # 15 book/stationery transactions -> Shopping
    for i in range(15):
        txs.append(
            {
                "_id": f"tx-shop-{i}",
                "merchantRaw": f"CROSSWORDBOOKS{i}@sbi",
                "merchantNormalized": "Crossword Bookstore",
                "amount": 600 + (i % 3) * 100,
                "direction": "debit",
                "category": "Shopping",
            }
        )
    return txs


@pytest.mark.parametrize(
    ("merchant_norm", "merchant_raw", "expected"),
    [
        ("Swiggy", "SWIGGY@icici", "Food & Dining"),
        ("Zomato", "zomato.order@okaxis", "Food & Dining"),
        ("Uber India", "UBER*TRIP", "Transport"),
        ("BESCOM", "BESCOM ELECTRICITY", "Utilities"),
        ("Vi", "vi@upi", "Utilities"),
        ("Amazon Pay", "AMAZON.IN", "Shopping"),
        ("Netflix", "NETFLIX.COM", "Subscriptions"),
        ("Apollo Pharmacy", "APOLLO HOSPITALS", "Healthcare"),
        ("ACME Corp", "SALARY CREDIT", "Income"),
    ],
)
async def test_categorizer_stage1_rules(
    tmp_path: Path, merchant_norm: str, merchant_raw: str, expected: str
) -> None:
    categorizer = HybridCategorizer(models_dir=tmp_path)
    result = await categorizer.categorize(
        user_id="user-1",
        merchant_raw=merchant_raw,
        merchant_normalized=merchant_norm,
        amount=350.0,
        direction="debit",
    )
    assert result["category"] == expected
    assert result["categorySource"] == "rule"
    assert result["categoryConfidence"] >= 0.9


async def test_categorizer_stage2_personal_ml(tmp_path: Path) -> None:
    categorizer = HybridCategorizer(models_dir=tmp_path)
    labeled = _build_55_labeled_transactions()

    retrain_res = categorizer.retrain("user-ml", labeled)
    assert retrain_res["trained"] is True
    assert retrain_res["modelVersion"] == 1
    assert retrain_res["labeledCount"] == 55
    assert retrain_res["accuracy"] >= 0.8
    assert (tmp_path / "user-ml_cat.joblib").exists()

    # Predict on unseen Third Wave Coffee transaction (not in Stage 1 rules)
    pred = await categorizer.categorize(
        user_id="user-ml",
        merchant_raw="THIRDWAVECOFFEE99@icici",
        merchant_normalized="Third Wave Coffee",
        amount=280.0,
        direction="debit",
    )
    assert pred["category"] == "Food & Dining"
    assert pred["categorySource"] == "ml"
    assert pred["categoryConfidence"] >= 0.65


async def test_categorizer_retrain_skips_under_50_or_single_class(tmp_path: Path) -> None:
    categorizer = HybridCategorizer(models_dir=tmp_path)
    under_50 = _build_55_labeled_transactions()[:40]
    res_under = categorizer.retrain("user-small", under_50)
    assert res_under["trained"] is False
    assert res_under["labeledCount"] == 40

    single_class = [
        {
            "merchantRaw": f"SHOP{i}",
            "merchantNormalized": "Local Shop",
            "direction": "debit",
            "category": "Shopping",
        }
        for i in range(55)
    ]
    res_single = categorizer.retrain("user-single", single_class)
    assert res_single["trained"] is False


async def test_categorizer_stage3_llm_fallback_and_graceful_no_key(tmp_path: Path) -> None:
    mock_llm = MagicMock()
    mock_llm.generate = AsyncMock(
        return_value=json.dumps({"category": "Entertainment", "confidence": 0.88})
    )
    settings_with_key = Settings(LLM_PROVIDER="gemini", GEMINI_API_KEY="test-key")
    categorizer = HybridCategorizer(
        models_dir=tmp_path,
        llm_adapter=mock_llm,
        settings=settings_with_key,
    )

    result = await categorizer.categorize(
        user_id="cold-user",
        merchant_raw="LOCALBOWLING99@upi",
        merchant_normalized="Strike Bowling Alley",
        amount=1200.0,
        direction="debit",
    )
    assert result["category"] == "Entertainment"
    assert result["categorySource"] == "llm"
    assert result["categoryConfidence"] == 0.88
    mock_llm.generate.assert_awaited_once()

    # Local provider works without an API key
    mock_local_llm = MagicMock()
    mock_local_llm.generate = AsyncMock(
        return_value=json.dumps({"category": "Shopping", "confidence": 0.79})
    )
    settings_local = Settings(LLM_PROVIDER="local")
    categorizer_local = HybridCategorizer(
        models_dir=tmp_path,
        llm_adapter=mock_local_llm,
        settings=settings_local,
    )
    local_res = await categorizer_local.categorize(
        user_id="cold-user",
        merchant_raw="LOCALBOOK99@upi",
        merchant_normalized="Local Bookstore",
        amount=450.0,
        direction="debit",
    )
    assert local_res["category"] == "Shopping"
    assert local_res["categorySource"] == "llm"
    assert local_res["categoryConfidence"] == 0.79
    mock_local_llm.generate.assert_awaited_once()

    # Graceful fallback to Uncategorized when external provider API key is empty
    settings_no_key = Settings(LLM_PROVIDER="gemini", GEMINI_API_KEY="")
    categorizer_no_key = HybridCategorizer(
        models_dir=tmp_path,
        settings=settings_no_key,
    )
    fallback_res = await categorizer_no_key.categorize(
        user_id="cold-user",
        merchant_raw="UNKNOWN123@upi",
        merchant_normalized="Mystery Merchant",
        amount=500.0,
        direction="debit",
    )
    assert fallback_res["category"] == "Uncategorized"
    assert fallback_res["categorySource"] == "llm"
    assert fallback_res["categoryConfidence"] == 0.0


def test_detect_anomalies_requires_20_and_flags_outlier() -> None:
    short_history = [
        {
            "_id": f"tx-{i}",
            "amount": 300.0,
            "category": "Food & Dining",
            "occurredAt": f"2026-05-{(i % 28) + 1:02d}T13:00:00Z",
        }
        for i in range(19)
    ]
    assert detect_anomalies(short_history) == []

    history = [
        {
            "_id": f"tx-{i}",
            "amount": 280.0 + (i % 5) * 15.0,
            "category": "Food & Dining",
            "occurredAt": f"2026-05-{(i % 28) + 1:02d}T13:00:00Z",
        }
        for i in range(21)
    ]
    history.append(
        {
            "_id": "tx-outlier",
            "amount": 15000.0,
            "category": "Food & Dining",
            "occurredAt": "2026-05-25T03:00:00Z",
        }
    )

    results = detect_anomalies(history)
    assert len(results) == 22
    outlier = next(item for item in results if item["transactionId"] == "tx-outlier")
    assert outlier["isAnomaly"] is True
    assert outlier["anomalyReason"] is not None
    assert "Food & Dining" in outlier["anomalyReason"]


def test_forecast_monthly_expense_run_rate_and_weighted() -> None:
    # Month 1 only -> daily_run_rate
    month1_txs = [
        {"direction": "debit", "amount": 5000.0, "occurredAt": "2026-05-05T10:00:00Z"},
        {"direction": "debit", "amount": 5000.0, "occurredAt": "2026-05-10T10:00:00Z"},
        {"direction": "credit", "amount": 80000.0, "occurredAt": "2026-05-01T10:00:00Z"},
    ]
    forecast_m1 = forecast_monthly_expense(month1_txs, reference_date="2026-05-10T12:00:00Z")
    assert forecast_m1["method"] == "daily_run_rate"
    assert forecast_m1["currentSpend"] == 10000.0
    assert forecast_m1["daysElapsed"] == 10
    assert forecast_m1["daysInMonth"] == 31
    assert forecast_m1["projectedTotal"] == 31000.0

    # >= 2 past months -> weighted_moving_average
    multi_month_txs = [
        {"direction": "debit", "amount": 20000.0, "occurredAt": "2026-03-15T10:00:00Z"},
        {"direction": "debit", "amount": 26000.0, "occurredAt": "2026-04-15T10:00:00Z"},
        {"direction": "debit", "amount": 15000.0, "occurredAt": "2026-05-15T10:00:00Z"},
    ]
    forecast_m3 = forecast_monthly_expense(
        multi_month_txs, reference_date="2026-05-15T12:00:00Z"
    )
    assert forecast_m3["method"] == "weighted_moving_average"
    assert forecast_m3["currentSpend"] == 15000.0
    assert forecast_m3["daysElapsed"] == 15
    assert forecast_m3["daysInMonth"] == 31
    assert forecast_m3["projectedTotal"] > 20000.0


def test_detect_subscriptions_monthly_series() -> None:
    txs = [
        {
            "_id": "nf-1",
            "direction": "debit",
            "merchantNormalized": "Netflix",
            "amount": 649.0,
            "occurredAt": "2026-03-05T09:00:00Z",
        },
        {
            "_id": "nf-2",
            "direction": "debit",
            "merchantNormalized": "Netflix",
            "amount": 649.0,
            "occurredAt": "2026-04-04T09:00:00Z",
        },
        {
            "_id": "nf-3",
            "direction": "debit",
            "merchantNormalized": "Netflix",
            "amount": 649.0,
            "occurredAt": "2026-05-04T09:00:00Z",
        },
        {
            "_id": "sp-1",
            "direction": "debit",
            "merchantNormalized": "Spotify",
            "amount": 119.0,
            "occurredAt": "2026-04-10T08:00:00Z",
        },
        {
            "_id": "sp-2",
            "direction": "debit",
            "merchantNormalized": "Spotify",
            "amount": 119.0,
            "occurredAt": "2026-05-10T08:00:00Z",
        },
        # Non-recurring single purchase
        {
            "_id": "amz-1",
            "direction": "debit",
            "merchantNormalized": "Amazon",
            "amount": 2499.0,
            "occurredAt": "2026-05-12T14:00:00Z",
        },
    ]

    subs = detect_subscriptions(txs)
    merchants = {s["merchantNormalized"]: s for s in subs}
    assert "Netflix" in merchants
    assert "Spotify" in merchants
    assert "Amazon" not in merchants

    nf = merchants["Netflix"]
    assert nf["averageAmount"] == 649.0
    assert 29 <= nf["cadenceDays"] <= 31
    assert nf["transactionIds"] == ["nf-1", "nf-2", "nf-3"]
    assert nf["confidence"] >= 0.8


def test_internal_endpoints_auth_and_flows(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    monkeypatch.setenv("INTERNAL_API_SECRET", "super-secret-token")

    categorizer = HybridCategorizer(models_dir=tmp_path)
    mock_rag = MagicMock()
    mock_rag.upsert_transaction.return_value = "point-uuid-123"
    mock_rag.search.return_value = [
        {
            "transactionId": "tx-rag-1",
            "amount": 420.0,
            "merchantNormalized": "Swiggy",
            "category": "Food & Dining",
            "textSummary": "debit of INR 420 at Swiggy on 2026-05-10 in category Food & Dining.",
        }
    ]
    mock_llm = MagicMock()
    mock_llm.generate = AsyncMock(
        return_value="You spent INR 420 at Swiggy (tx-rag-1). Total Food & Dining spend is INR 4200."
    )

    app.dependency_overrides[get_categorizer] = lambda: categorizer
    app.dependency_overrides[get_rag_store] = lambda: mock_rag
    app.dependency_overrides[get_llm_adapter] = lambda: mock_llm

    try:
        client = TestClient(app)
        headers = {"X-Internal-Secret": "super-secret-token"}

        # Missing secret -> 401
        unauth = client.post(
            "/internal/categorize",
            json={
                "userId": "u1",
                "merchantRaw": "SWIGGY",
                "merchantNormalized": "Swiggy",
                "amount": 300,
                "direction": "debit",
            },
        )
        assert unauth.status_code == 401

        # 1. /internal/categorize
        cat_resp = client.post(
            "/internal/categorize",
            headers=headers,
            json={
                "userId": "u1",
                "merchantRaw": "SWIGGY@icici",
                "merchantNormalized": "Swiggy",
                "amount": 300,
                "direction": "debit",
            },
        )
        assert cat_resp.status_code == 200
        assert cat_resp.json()["category"] == "Food & Dining"
        assert cat_resp.json()["categorySource"] == "rule"

        # 2. /internal/ml/retrain
        retrain_resp = client.post(
            "/internal/ml/retrain",
            headers=headers,
            json={
                "userId": "u1",
                "labeledTransactions": _build_55_labeled_transactions(),
            },
        )
        assert retrain_resp.status_code == 200
        assert retrain_resp.json()["trained"] is True
        assert retrain_resp.json()["labeledCount"] == 55

        # 3. /internal/rag/upsert
        upsert_resp = client.post(
            "/internal/rag/upsert",
            headers=headers,
            json={
                "userId": "u1",
                "transaction": {
                    "_id": "tx-rag-1",
                    "direction": "debit",
                    "amount": 420,
                    "merchantNormalized": "Swiggy",
                    "category": "Food & Dining",
                },
            },
        )
        assert upsert_resp.status_code == 200
        assert upsert_resp.json() == {"status": "ok", "pointId": "point-uuid-123"}
        mock_rag.upsert_transaction.assert_called_once()

        # 4. /internal/analytics/run
        analytics_resp = client.post(
            "/internal/analytics/run",
            headers=headers,
            json={
                "userId": "u1",
                "referenceDate": "2026-05-15T12:00:00Z",
                "transactions": [
                    {
                        "_id": "nf-1",
                        "direction": "debit",
                        "merchantNormalized": "Netflix",
                        "amount": 649,
                        "category": "Subscriptions",
                        "occurredAt": "2026-04-15T10:00:00Z",
                    },
                    {
                        "_id": "nf-2",
                        "direction": "debit",
                        "merchantNormalized": "Netflix",
                        "amount": 649,
                        "category": "Subscriptions",
                        "occurredAt": "2026-05-15T10:00:00Z",
                    },
                ],
            },
        )
        assert analytics_resp.status_code == 200
        body = analytics_resp.json()
        assert body["anomalies"] == []
        assert body["forecast"]["currentSpend"] == 649.0
        assert len(body["subscriptions"]) == 1
        assert body["subscriptions"][0]["merchantNormalized"] == "Netflix"

        # 5. /internal/insights/ask
        ask_resp = client.post(
            "/internal/insights/ask",
            headers=headers,
            json={
                "userId": "u1",
                "question": "How much did I spend on Swiggy?",
                "aggregates": {"Food & Dining": 4200, "totalSpend": 9500},
            },
        )
        assert ask_resp.status_code == 200
        ask_body = ask_resp.json()
        assert "Swiggy" in ask_body["answer"]
        assert ask_body["citedTransactionIds"] == ["tx-rag-1"]
        mock_rag.search.assert_called_once_with("u1", "How much did I spend on Swiggy?", limit=8)
        mock_llm.generate.assert_awaited_once()
    finally:
        app.dependency_overrides.clear()
